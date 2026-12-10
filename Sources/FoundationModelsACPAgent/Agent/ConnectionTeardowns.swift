import FoundationModelsACP
import Synchronization

/// The teardown of each connection that ``RoutedACPAgent/bind(connection:)`` bound: the
/// connection while its teardown runs, and the end of that teardown (ACPA-5d).
///
/// Each wait here ends at the end of the teardowns that it waits for, or at once when the task
/// that waits is cancelled (card ^b4zf9hh). The wait on the value of a teardown task did not end
/// on a cancel. A host whose shutdown was cancelled then waited for ever, for example when the
/// host did not close its connection, or when an inbound handler of the connection did not end.
///
/// The state is under a lock and not in an actor: the cancel handler of a wait runs synchronously
/// in `cancel()`, and it must resume the wait there, with no hop to an actor.
final class ConnectionTeardowns: Sendable {
  /// One bound connection.
  private struct Entry {
    /// The connection. The teardown task of the bind keeps it until the connection closed, so
    /// this reference does not keep it longer.
    weak var connection: AgentSideConnection?

    /// `true` after the teardown of the connection ended.
    var isEnded = false
  }

  /// One task that waits for the end of the teardown of one connection.
  private struct Waiter {
    /// The connection whose teardown the task waits for.
    let id: ConnectionId

    /// The continuation of the task.
    let continuation: CheckedContinuation<Void, Never>
  }

  /// The entries and the waits.
  private struct State {
    /// Each bound connection, by its id.
    var entries: [ConnectionId: Entry] = [:]

    /// Each wait, by its ticket.
    var waiters: [UInt64: Waiter] = [:]

    /// The ticket of the next wait.
    var nextTicket: UInt64 = 0
  }

  /// The state, under one lock.
  private let state = Mutex(State())

  /// Records a bound connection whose teardown did not end.
  ///
  /// - Parameters:
  ///   - connection: The connection.
  ///   - id: The id of the connection.
  func add(_ connection: AgentSideConnection, id: ConnectionId) {
    state.withLock { $0.entries[id] = Entry(connection: connection) }
  }

  /// Records the end of the teardown of one connection, and ends each wait for it.
  ///
  /// - Parameter id: The id of the connection.
  func markEnded(_ id: ConnectionId) {
    let waiters = state.withLock { state -> [Waiter] in
      state.entries[id]?.isEnded = true
      let ended = state.waiters.filter { $0.value.id == id }
      for ticket in ended.keys {
        state.waiters.removeValue(forKey: ticket)
      }
      return Array(ended.values)
    }
    for waiter in waiters {
      waiter.continuation.resume()
    }
  }

  /// The connections whose teardown did not end, and that still exist.
  ///
  /// - Returns: The connections, in no fixed order.
  func openConnections() -> [AgentSideConnection] {
    state.withLock { state in
      state.entries.values.filter { !$0.isEnded }.compactMap(\.connection)
    }
  }

  /// Waits until the teardown of each connection that was bound at the call ended, or until the
  /// task is cancelled.
  func waitForAll() async {
    let ids = state.withLock { Array($0.entries.keys) }
    for id in ids {
      await waitForEnd(of: id)
    }
  }

  /// Waits until the teardown of one connection ended, or until the task is cancelled. It
  /// returns at once for a connection whose teardown ended, and for an id that no bind gave.
  ///
  /// - Parameter id: The id of the connection.
  func waitForEnd(of id: ConnectionId) async {
    let ticket = state.withLock { state in
      defer { state.nextTicket += 1 }
      return state.nextTicket
    }
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        if !admit(Waiter(id: id, continuation: continuation), ticket: ticket) {
          continuation.resume()
        }
      }
    } onCancel: {
      state.withLock { $0.waiters.removeValue(forKey: ticket) }?.continuation.resume()
    }
  }

  /// Keeps a wait, unless it is over already. The check and the record are one locked step, so
  /// an end or a cancel between them is not lost.
  ///
  /// - Parameters:
  ///   - waiter: The wait.
  ///   - ticket: The ticket of the wait.
  /// - Returns: `true` when the wait is kept. `false` when the task is cancelled, the teardown
  ///   ended, or no bind gave the id.
  private func admit(_ waiter: Waiter, ticket: UInt64) -> Bool {
    state.withLock { state in
      guard !Task.isCancelled, let entry = state.entries[waiter.id], !entry.isEnded else {
        return false
      }
      state.waiters[ticket] = waiter
      return true
    }
  }
}
