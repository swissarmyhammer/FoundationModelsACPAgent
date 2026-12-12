import FoundationModelsACP
import Synchronization

/// The teardown of each connection that ``RoutedACPAgent/bind(connection:)`` bound: the
/// connection while its teardown runs, and the waits for the end of that teardown (ACPA-5d).
///
/// Each wait here ends at the end of the teardowns that it waits for, or at once when the task
/// that waits is cancelled (card ^b4zf9hh). The wait on the value of a teardown task did not end
/// on a cancel. A host whose shutdown was cancelled then waited for ever, for example when the
/// host did not close its connection, or when an inbound handler of the connection did not end.
///
/// The table keeps a connection only until its teardown ended. So a host that binds one
/// connection for each window keeps no entry of a closed window.
final class ConnectionTeardowns: Sendable {
  /// One bound connection whose teardown did not end.
  private struct Entry {
    /// The connection. The teardown task of the bind keeps it until the connection closed, so
    /// this reference does not keep it longer.
    weak var connection: AgentSideConnection?
  }

  /// The open connections and the waits.
  private struct State {
    /// Each bound connection whose teardown did not end, by its id.
    var open: [ConnectionId: Entry] = [:]

    /// The tasks that wait for the end of a teardown, by the id of the connection.
    var waiters = KeyedWaiters<ConnectionId>()
  }

  /// The state, under one lock (``KeyedWaiters``).
  private let state = Mutex(State())

  /// Records a bound connection whose teardown did not end.
  ///
  /// - Parameters:
  ///   - connection: The connection.
  ///   - id: The id of the connection.
  func add(_ connection: AgentSideConnection, id: ConnectionId) {
    state.withLock { $0.open[id] = Entry(connection: connection) }
  }

  /// Records the end of the teardown of one connection: the entry goes, and each wait for it
  /// ends.
  ///
  /// - Parameter id: The id of the connection.
  func markEnded(_ id: ConnectionId) {
    let waiters = state.withLock { state in
      state.open.removeValue(forKey: id)
      return state.waiters.removeAll(for: id)
    }
    for waiter in waiters {
      waiter.resume()
    }
  }

  /// The number of connections that the table keeps: each one whose teardown did not end.
  var count: Int {
    state.withLock { $0.open.count }
  }

  /// The connections whose teardown did not end, and that still exist.
  ///
  /// - Returns: The connections, in no fixed order.
  func openConnections() -> [AgentSideConnection] {
    state.withLock { state in
      state.open.values.compactMap(\.connection)
    }
  }

  /// Waits until the teardown of each connection that was open at the call ended, or until the
  /// task is cancelled.
  func waitForAll() async {
    let ids = state.withLock { Array($0.open.keys) }
    for id in ids {
      await waitForEnd(of: id)
    }
  }

  /// Waits until the teardown of one connection ended, or until the task is cancelled. It
  /// returns at once for an id that is not open: a connection whose teardown ended left the
  /// table, and an id that no bind gave was never in it.
  ///
  /// - Parameter id: The id of the connection.
  func waitForEnd(of id: ConnectionId) async {
    let ticket = state.withLock { $0.waiters.makeTicket() }
    await KeyedWaiters<ConnectionId>.wait(
      admit: { continuation in
        state.withLock { state in
          guard state.open[id] != nil else {
            return false
          }
          state.waiters.add(continuation, for: id, ticket: ticket)
          return true
        }
      },
      withdraw: { state.withLock { $0.waiters.remove(ticket: ticket) } })
  }
}
