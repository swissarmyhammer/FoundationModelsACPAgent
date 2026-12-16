import FoundationModelsACP
import Synchronization

/// The open `_sah/graphql/subscribe` subscriptions of the agent (ACPA-13):
/// each one that opens or runs, grouped by its connection and keyed by its
/// id. A subscription id is unique for each connection (ACP-5), so two
/// connections can use the same id.
///
/// A subscription has two steps, and one task for each:
/// ``open(_:of:sessionId:events:)`` subscribes on the endpoint, and
/// ``run(_:of:generation:work:)`` sends the notifications of its stream.
/// `_sah/graphql/unsubscribe` ends the step that runs now, and so does the close
/// of its connection (``cancelAll(of:)``). The close of its session ends a
/// subscription in its first step (``endOpenings(of:with:)``). A `Mutex` holds the table,
/// because the unsubscribe notification is served in the read loop of the
/// connection and must return at once.
final class GraphQLTunnelSubscriptions: Sendable {
  /// The stream of the responses of one subscription.
  typealias Events = AsyncThrowingStream<String, any Error>

  /// The first step of one subscription: the subscribe on the endpoint, and the wait of the
  /// request for it.
  ///
  /// The wait ends when the endpoint answered, and also when the subscription is given up
  /// (``giveUp(_:)``): an unsubscribe, the close of its connection or of its session, or the
  /// cancel of its request. So an endpoint that does not answer holds no request. Its task is
  /// cancelled, and a stream that it still gives is released with the task, which ends the
  /// stream and its subscriber.
  final class Opening: Sendable {
    /// The number of the subscription, for the next step and for its end.
    let generation: Int

    /// The task that subscribes on the endpoint.
    private let events: Task<Events, any Error>

    /// Why the subscription was given up, or `nil`.
    private let reason = Mutex<(any Error)?>(nil)

    /// Ends when the endpoint answered or the subscription was given up.
    private let settled: AsyncStream<Void>

    /// The end of ``settled``.
    private let settle: AsyncStream<Void>.Continuation

    /// Starts the subscribe on the endpoint.
    ///
    /// - Parameters:
    ///   - generation: The number of the subscription.
    ///   - subscribe: Subscribes on the endpoint, and gives the stream of the live subscription.
    init(generation: Int, subscribe: @escaping @Sendable () async throws -> Events) {
      self.generation = generation
      (settled, settle) = AsyncStream.makeStream()
      let events = Task { try await subscribe() }
      self.events = events
      Task { [settle] in
        _ = await events.result
        settle.finish()
      }
    }

    /// Gives the subscription up: the wait of the request ends with `error`, and the task of the
    /// subscribe is cancelled. The first call gives the reason.
    ///
    /// - Parameter error: Why the subscription ends.
    func giveUp(_ error: any Error) {
      reason.withLock { $0 = $0 ?? error }
      events.cancel()
      settle.finish()
    }

    /// Waits for the stream of the live subscription.
    ///
    /// - Returns: The stream.
    /// - Throws: The reason of a subscription that was given up, `CancellationError` when the
    ///   calling task is cancelled, or the error of the endpoint.
    func stream() async throws -> Events {
      // A cancel of the caller ends this loop too.
      for await _ in settled {}
      if Task.isCancelled {
        giveUp(CancellationError())
      }
      if let reason = reason.withLock({ $0 }) {
        throw reason
      }
      return try await events.value
    }
  }

  /// One open subscription.
  private struct Entry {
    /// The number of the open that made this entry. A step and an end touch
    /// only their own entry, not a later one with the same id.
    let generation: Int

    /// The session of the subscription, or `nil`.
    let sessionId: SessionId?

    /// The first step, while the request waits for it, or `nil` when the subscription runs.
    var opening: Opening?

    /// Cancels the task that sends the notifications, when the subscription runs.
    var cancelRun: (@Sendable () -> Void)?

    /// Ends the subscription in the step that it is in.
    ///
    /// - Parameter error: The reason, for a request that still waits.
    func end(_ error: any Error) {
      opening?.giveUp(error)
      cancelRun?()
    }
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
  /// - Parameter sessionId: The session of the subscription, or `nil`.
  /// - Parameter events: Subscribes on the endpoint, and gives the stream of
  ///   the live subscription.
  /// - Returns: The opening, or `nil` when a subscription of `connection`
  ///   already has `id`; then nothing starts.
  func open(
    _ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId, sessionId: SessionId?,
    events: @escaping @Sendable () async throws -> Events
  ) -> Opening? {
    state.withLock { state in
      guard state.entries[connection]?[id] == nil else {
        return nil
      }
      let generation = state.nextGeneration
      state.nextGeneration += 1
      let opening = Opening(generation: generation, subscribe: events)
      state.entries[connection, default: [:]][id] = Entry(
        generation: generation, sessionId: sessionId, opening: opening)
      return opening
    }
  }

  /// Starts the task that sends the notifications of a subscription that is
  /// live, unless the subscription ended during its open.
  ///
  /// - Parameter id: The id of the subscription.
  /// - Parameter connection: The connection that opened the subscription.
  /// - Parameter generation: The number of its ``Opening``.
  /// - Parameter work: Sends the notifications.
  /// - Returns: `false` when the subscription ended; then nothing starts.
  func run(
    _ id: SAH.GraphQL.SubscriptionId, of connection: ConnectionId, generation: Int,
    work: @escaping @Sendable () async -> Void
  ) -> Bool {
    state.withLock { state in
      guard state.entries[connection]?[id]?.generation == generation else {
        return false
      }
      let task = Task { await work() }
      state.entries[connection]?[id]?.opening = nil
      state.entries[connection]?[id]?.cancelRun = { task.cancel() }
      return true
    }
  }

  /// Ends each subscription of a session whose request still waits for its endpoint: the session
  /// closed, so the subscription cannot become live. A subscription that runs stays: the close of
  /// the session ends the stream of its endpoint.
  ///
  /// - Parameter sessionId: The session that closed.
  /// - Parameter error: The error of each request that waits.
  func endOpenings(of sessionId: SessionId, with error: any Error) {
    let openings = state.withLock { state in
      state.entries.values.flatMap(\.values).filter { $0.sessionId == sessionId }
        .compactMap(\.opening)
    }
    for opening in openings {
      opening.giveUp(error)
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
    state.withLock { $0.remove(id, of: connection) }?.end(CancellationError())
  }

  /// Cancels and removes each subscription of one connection: its
  /// connection closed, so no notification can reach the client.
  ///
  /// - Parameter connection: The connection that closed.
  func cancelAll(of connection: ConnectionId) {
    let removed = state.withLock { $0.entries.removeValue(forKey: connection) } ?? [:]
    for entry in removed.values {
      entry.end(CancellationError())
    }
  }
}
