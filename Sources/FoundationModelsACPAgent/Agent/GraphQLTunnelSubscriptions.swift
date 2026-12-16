import FoundationModelsACP
import Synchronization

/// The open `_sah/graphql/subscribe` subscriptions of the agent (ACPA-13):
/// each one that opens or runs, grouped by its connection and keyed by its
/// id. A subscription id is unique for each connection (ACP-5), so two
/// connections can use the same id.
///
/// A subscription has two steps, and one task for each: ``open(_:of:events:)``
/// subscribes on the endpoint, and ``run(_:of:generation:work:)`` sends the
/// notifications of its stream. `_sah/graphql/unsubscribe` cancels the task of
/// the step that runs now, and so does the close of its connection
/// (``cancelAll(of:)``). A `Mutex` holds the table,
/// because the unsubscribe notification is served in the read loop of the
/// connection and must return at once.
final class GraphQLTunnelSubscriptions: Sendable {
  /// The stream of the responses of one subscription.
  typealias Events = AsyncThrowingStream<String, any Error>

  /// The first step of one subscription.
  struct Opening {
    /// The number of the subscription, for the next step and for its end.
    let generation: Int

    /// The task that subscribes on the endpoint. It gives the stream of the
    /// live subscription.
    let events: Task<Events, any Error>
  }

  /// One open subscription.
  private struct Entry {
    /// The number of the open that made this entry. A step and an end touch
    /// only their own entry, not a later one with the same id.
    let generation: Int

    /// Cancels the task of the step that runs now.
    var cancel: @Sendable () -> Void
  }

  /// The open subscriptions and the number of the next open.
  private struct State {
    /// The open subscriptions of each connection, by subscription id.
    var entries: [ConnectionId: [SAH.GraphQL.SubscriptionId: Entry]] = [:]

    /// The number of the next open.
    var nextGeneration = 0

    /// Removes one entry, and the group of its connection when that
    /// group is empty after it.
    ///
    /// - Parameter id: The id of the subscription.
    /// - Parameter connection: The connection that opened the subscription.
    /// - Returns: The removed entry, or `nil` when there is none.
    mutating func remove(_ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId) -> Entry? {
      let removed = entries[connection]?.removeValue(forKey: id)
      if entries[connection]?.isEmpty == true {
        entries.removeValue(forKey: connection)
      }
      return removed
    }
  }

  /// The table, under its lock.
  private let state = Mutex(State())

  /// Opens one subscription, unless its connection has one with the same id.
  ///
  /// The task starts under the lock, so it cannot end before the entry is in
  /// the table.
  ///
  /// - Parameter id: The id that the client gave the subscription.
  /// - Parameter connection: The connection that opens the subscription.
  /// - Parameter events: Subscribes on the endpoint, and gives the stream of
  ///   the live subscription.
  /// - Returns: The opening, or `nil` when a subscription of `connection`
  ///   already has `id`; then nothing starts.
  func open(
    _ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId,
    events: @escaping @Sendable () async throws -> Events
  ) -> Opening? {
    state.withLock { state in
      guard state.entries[connection]?[id] == nil else {
        return nil
      }
      let generation = state.nextGeneration
      state.nextGeneration += 1
      let opening = Opening(generation: generation, events: Task { try await events() })
      state.entries[connection, default: [:]][id] = Entry(
        generation: generation, cancel: { opening.events.cancel() })
      return opening
    }
  }

  /// Starts the task that sends the notifications of a subscription that is
  /// live, unless the subscription was cancelled during its open.
  ///
  /// - Parameter id: The id of the subscription.
  /// - Parameter connection: The connection that opened the subscription.
  /// - Parameter generation: The number of its ``Opening``.
  /// - Parameter work: Sends the notifications.
  /// - Returns: `false` when the subscription was cancelled; then nothing
  ///   starts.
  func run(
    _ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId, generation: Int,
    work: @escaping @Sendable () async -> Void
  ) -> Bool {
    state.withLock { state in
      guard state.entries[connection]?[id]?.generation == generation else {
        return false
      }
      let task = Task { await work() }
      state.entries[connection]?[id]?.cancel = { task.cancel() }
      return true
    }
  }

  /// Removes the entry of a subscription that ends. An entry of a later open
  /// with the same id stays.
  ///
  /// - Parameter id: The id of the subscription.
  /// - Parameter connection: The connection that opened the subscription.
  /// - Parameter generation: The number of its ``Opening``.
  func finish(_ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId, generation: Int) {
    state.withLock { state in
      if state.entries[connection]?[id]?.generation == generation {
        _ = state.remove(id, of: connection)
      }
    }
  }

  /// Cancels one subscription and removes it. An id with no open
  /// subscription on `connection` does nothing.
  ///
  /// - Parameter id: The id of the subscription.
  /// - Parameter connection: The connection that opened the subscription.
  func cancel(_ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId) {
    state.withLock { $0.remove(id, of: connection) }?.cancel()
  }

  /// Cancels and removes each subscription of one connection: its
  /// connection closed, so no notification can reach the client.
  ///
  /// - Parameter connection: The connection that closed.
  func cancelAll(of connection: ConnectionId) {
    let removed = state.withLock { $0.entries.removeValue(forKey: connection) } ?? [:]
    for entry in removed.values {
      entry.cancel()
    }
  }
}
