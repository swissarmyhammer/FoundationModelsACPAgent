import Foundation
import FoundationModelsMultitool
import Synchronization

import enum FoundationModelsExtras.ToolMode
import enum FoundationModelsExtras.UserPresence

/// The connect of the MCP servers of one session, in the background.
///
/// A session starts at once. Each server of the roster (``MCPComposition/Roster``) connects at
/// the same time with the others, and a server that does not answer holds nothing but the first
/// prompt, which waits for each server that still connects (``waitUntilSettled()``) until the
/// person cancels it. There is no time limit. A person who does not want to wait for one server
/// turns it off with the `mcpServers` tool or endpoint: its connect then ends, and the prompt goes
/// on without it (``MCPComposition/ServerOutcome/FailureReason/connectReplaced``).
///
/// The table of the outcomes is live. Each entry of the roster starts as ``Result/connecting``, and
/// it becomes `connected` or `failed` one time. ``updates(includingCurrent:)`` gives each change
/// of the table, thus the status report of the session and the `run` command of the CLI can tell
/// the person what the prompt waits for.
///
/// A connected server goes to the host through the `connected` closure of ``start(owning:connected:)``
/// before its outcome is `connected`, thus a prompt that waited for the outcome finds the server
/// in the registry. When the closure throws, the server is disconnected and its outcome is
/// `failed`.
///
/// The object is a ``Stoppable`` for the server pool of the session: ``stop()`` ends each connect
/// that runs, waits for it, and stops what the object owns. A pool that shuts down stops the
/// connects first, so no server connects into a pool that closes.
final class MCPBackgroundConnect: Sendable, Stoppable {
  typealias Outcome = MCPComposition.ServerOutcome

  /// What the host does with a server that connected: it adds the server and its processes to
  /// the pool of the session, and adds the server to the registry. A thrown error makes the
  /// outcome of the server `failed`.
  typealias Connected =
    @Sendable (
      FoundationModelsMultitool.MCPServer, [StdioServerProcess.ShutdownHandle]
    ) async throws -> Void

  /// What the host does with a server whose connect a disable ended (``MCPComposition/ServerOutcome/FailureReason/connectReplaced``):
  /// it adds the server and its processes to the pool of the session, so the close of the session
  /// shuts them down, also when an enable connected the server after the disable. The server is
  /// not in the registry, and it has no outcome `connected`.
  typealias Kept = Connected

  /// One entry of the roster and its server. The server exists before it connects, so the
  /// `mcpServers` endpoint can turn it off while it connects.
  private struct Slot: Sendable {
    /// The entry of the roster.
    let entry: MCPComposition.Roster.Entry

    /// The server. It connects in the background.
    let server: FoundationModelsMultitool.MCPServer
  }

  /// What the lock guards.
  private struct State: Sendable {
    /// The outcome of each entry of the roster, in roster order, and then the outcome of each
    /// refused server that has a name.
    var outcomes: [Outcome]

    /// The shutdown handles of the processes of the connected servers, in connect order.
    var processes: [StdioServerProcess.ShutdownHandle] = []

    /// The task of the connects, or `nil` before ``start(owning:connected:)``.
    var task: Task<Void, Never>?

    /// The task of ``follow(_:)``, or `nil`.
    var followTask: Task<Void, Never>?

    /// What ``stop()`` also stops: the surface refresher that the host gave.
    var owned: (any Stoppable)?

    /// True after ``stop()`` began.
    var isStopped = false

    /// The streams of ``updates(includingCurrent:)`` that wait for a change, by their token.
    var subscribers: [UUID: AsyncStream<Outcome>.Continuation] = [:]
  }

  /// The entries of the roster with their servers, in roster order.
  private let slots: [Slot]

  /// The refusals of the roster, which ``connected`` gives back.
  private let refusals: [MCPComposition.Refusal]

  /// The tool mode that each stdio process gets.
  private let mode: ToolMode

  /// Changes the session configuration of each http server.
  private let httpConfiguration: MCPComposition.HTTPConfiguration

  /// The live state.
  private let state: Mutex<State>

  /// Makes the connect of a roster. It logs each refusal of the roster and the outcome of each
  /// refused server, and it starts no connect (``start(owning:connected:)``).
  ///
  /// - Parameters:
  ///   - roster: The composed roster.
  ///   - mode: The tool mode that each stdio process gets.
  ///   - userPresence: The user presence that each server gets.
  ///   - httpConfiguration: Changes the session configuration of each http server.
  init(
    roster: MCPComposition.Roster, mode: ToolMode, userPresence: UserPresence,
    httpConfiguration: @escaping MCPComposition.HTTPConfiguration
  ) {
    for refusal in roster.refusals {
      ACPAgentTelemetry.logger(.mcpComposition).error(
        refusal.logMessage, metadata: refusal.logMetadata)
    }
    for outcome in roster.refusalOutcomes {
      MCPComposition.log(outcome: outcome)
    }
    let slots = roster.entries.map { entry in
      Slot(
        entry: entry,
        server: FoundationModelsMultitool.MCPServer(
          name: entry.configuration.name, userPresence: userPresence))
    }
    self.slots = slots
    self.refusals = roster.refusals
    self.mode = mode
    self.httpConfiguration = httpConfiguration
    self.state = Mutex(
      State(
        outcomes: slots.map {
          Outcome(
            name: $0.entry.configuration.name,
            transport: MCPComposition.transport(of: $0.entry.configuration.transport),
            origin: $0.entry.origin, result: .connecting)
        } + roster.refusalOutcomes))
  }

  // MARK: - Reads

  /// The outcome of each server, in roster order, then the outcome of each refused server that has
  /// a name.
  var outcomes: [Outcome] {
    state.withLock { $0.outcomes }
  }

  /// Every server of the roster, in roster order, also a server that failed.
  var allServers: [FoundationModelsMultitool.MCPServer] {
    slots.map(\.server)
  }

  /// The servers that connect now or are connected, in roster order. A server that failed is not
  /// one of them, except a server whose connect a disable ended: an enable connects it again. The `mcpServers` endpoint reaches these servers.
  var attachableServers: [FoundationModelsMultitool.MCPServer] {
    state.withLock { state in
      slots.indices.filter { !state.outcomes[$0].result.isLost }.map { slots[$0].server }
    }
  }

  /// The servers that connected, in roster order.
  var connectedServers: [FoundationModelsMultitool.MCPServer] {
    state.withLock { state in
      slots.indices.filter { state.outcomes[$0].result == .connected }.map { slots[$0].server }
    }
  }

  /// The composition of the servers that connected, as the waiting form of the composition gives
  /// it (``MCPComposition/connectServers(mode:section:clientServers:userPresence:httpConfiguration:)``).
  var connected: MCPComposition.ConnectedServers {
    let (outcomes, processes) = state.withLock { ($0.outcomes, $0.processes) }
    return MCPComposition.ConnectedServers(
      servers: connectedServers, processes: processes, refusals: refusals, outcomes: outcomes)
  }

  /// Whether no server connects any more: each outcome is `connected` or `failed`.
  var isSettled: Bool {
    state.withLock { Self.isSettled($0.outcomes) }
  }

  // MARK: - Updates

  /// A stream of the changes of the table of the outcomes.
  ///
  /// The stream gives one outcome for each change, in the order of the changes. It finishes when
  /// the table is settled and when ``stop()`` runs. A cancel of the task that iterates it ends the
  /// iteration.
  ///
  /// - Parameter includingCurrent: Whether the stream starts with the present outcomes, in
  ///   roster order. The snapshot and the later changes have no gap and no repeat.
  /// - Returns: The stream. A table that is settled gives a stream with only the present
  ///   outcomes, or an empty stream.
  func updates(includingCurrent: Bool = true) -> AsyncStream<Outcome> {
    let (stream, continuation) = AsyncStream.makeStream(of: Outcome.self)
    let token = UUID()
    let isOver = state.withLock { state -> Bool in
      if includingCurrent {
        state.outcomes.forEach { continuation.yield($0) }
      }
      guard !state.isStopped, !Self.isSettled(state.outcomes) else {
        return true
      }
      state.subscribers[token] = continuation
      return false
    }
    if isOver {
      continuation.finish()
    }
    continuation.onTermination = { [weak self] _ in
      self?.removeSubscriber(token)
    }
    return stream
  }

  /// Forgets a stream that ended.
  ///
  /// - Parameter token: The token of the stream.
  private func removeSubscriber(_ token: UUID) {
    state.withLock { _ = $0.subscribers.removeValue(forKey: token) }
  }

  /// Waits until no server connects, or until the task of the caller is cancelled.
  ///
  /// - Throws: `CancellationError` when the task of the caller was cancelled. A wait that ended
  ///   because ``stop()`` ran does not throw.
  func waitUntilSettled() async throws {
    for await _ in updates(includingCurrent: false) {}
    try Task.checkCancellation()
  }

  /// Waits like ``waitUntilSettled()``, and throws nothing: the end of the wait is the end of
  /// the work of the caller, which reads its own cancel afterwards.
  func waitUntilSettledOrCancelled() async {
    _ = try? await waitUntilSettled()
  }

  /// Calls `handler` with the servers that connect now or are connected after each change of the
  /// table, until the table is settled or ``stop()`` runs. The host gives them to the
  /// `mcpServers` endpoint (`MCPSessionConnections.attach`). ``stop()`` waits for a call that
  /// runs, so no call comes after it.
  ///
  /// - Parameter handler: Gets the servers.
  func follow(_ handler: @escaping @Sendable ([FoundationModelsMultitool.MCPServer]) -> Void) {
    let changes = updates(includingCurrent: false)
    let task = Task { [self] in
      for await _ in changes {
        handler(attachableServers)
      }
    }
    state.withLock { $0.followTask = task }
  }

  // MARK: - Start and stop

  /// Starts the connect of each entry of the roster, at the same time, and returns at once. A
  /// second call does nothing.
  ///
  /// - Parameters:
  ///   - owning: What ``stop()`` also stops after it ended the connects: the surface refresher of
  ///     the session, whose `connected` closure adds the servers.
  ///   - connected: What the host does with a server that connected, before its outcome is
  ///     `connected`.
  ///   - kept: What the host does with a server whose connect a disable ended.
  func start(
    owning owned: (any Stoppable)? = nil, connected: @escaping Connected,
    kept: @escaping Kept = { _, _ in }
  ) {
    state.withLock { state in
      guard state.task == nil, !state.isStopped else {
        return
      }
      state.owned = owned
      state.task = Task { [self] in
        await withTaskGroup(of: Void.self) { group in
          for index in slots.indices {
            group.addTask { await self.connect(index, connected: connected, kept: kept) }
          }
        }
      }
    }
  }

  /// Ends each connect that runs, waits for the end, and stops what this value owns. A server
  /// that did not end its connect gets the outcome `failed` with the reason `connectCancelled`.
  /// A second call waits for the end of the first. The servers that connected stay connected: the
  /// pool of the session closes them.
  func stop() async {
    let (task, follow, owned) = state.withLock { state in
      state.isStopped = true
      return (state.task, state.followTask, state.owned)
    }
    task?.cancel()
    await task?.value
    settleRemainingAsCancelled()
    follow?.cancel()
    await follow?.value
    await owned?.stop()
  }

  /// Gives the outcome `failed` with the reason `connectCancelled` to each server that still
  /// connects, and ends each stream.
  private func settleRemainingAsCancelled() {
    let finished = state.withLock { state -> [AsyncStream<Outcome>.Continuation] in
      for index in slots.indices where state.outcomes[index].result == .connecting {
        state.outcomes[index] = state.outcomes[index].with(.failed(reason: .connectCancelled))
      }
      defer { state.subscribers = [:] }
      return Array(state.subscribers.values)
    }
    finished.forEach { $0.finish() }
  }

  // MARK: - The connect of one server

  /// Connects one server, and records its outcome.
  ///
  /// - Parameters:
  ///   - index: The index of the entry in the roster.
  ///   - connected: What the host does with the server after the connect.
  ///   - kept: What the host does with the server when a disable ended the connect.
  private func connect(_ index: Int, connected: Connected, kept: Kept) async {
    let slot = slots[index]
    var spawned: [StdioServerProcess.ShutdownHandle] = []
    let result: Outcome.Result
    do {
      try await MCPComposition.connect(
        entry: slot.entry.configuration, mode: mode, httpConfiguration: httpConfiguration,
        server: slot.server, spawnedProcesses: &spawned)
      try await connected(slot.server, spawned)
      state.withLock { $0.processes += spawned }
      result = .connected
    } catch MCPCompositionError.connectReplaced {
      // A disable ended the connect, and an enable can connect the server again with its
      // transport factory. So the server and its processes stay, and the pool closes them.
      do {
        try await kept(slot.server, spawned)
      } catch {
        await MCPComposition.shutDown(servers: [slot.server], processes: spawned)
      }
      result = .failed(reason: .connectReplaced)
    } catch {
      await MCPComposition.shutDown(servers: [slot.server], processes: spawned)
      result = .failed(reason: Outcome.FailureReason(connectError: error))
    }
    record(result, at: index)
  }

  /// Records the final result of one server, logs it, and gives it to each stream. The last
  /// result of the table ends each stream.
  ///
  /// - Parameters:
  ///   - result: The result.
  ///   - index: The index of the entry in the roster.
  private func record(_ result: Outcome.Result, at index: Int) {
    let (outcome, streams, isSettled) = state.withLock {
      state -> (Outcome, [AsyncStream<Outcome>.Continuation], Bool) in
      let outcome = state.outcomes[index].with(result)
      state.outcomes[index] = outcome
      let streams = Array(state.subscribers.values)
      streams.forEach { $0.yield(outcome) }
      let isSettled = Self.isSettled(state.outcomes)
      if isSettled {
        state.subscribers = [:]
      }
      return (outcome, streams, isSettled)
    }
    MCPComposition.log(outcome: outcome)
    if isSettled {
      streams.forEach { $0.finish() }
    }
  }

  /// Whether no outcome of a table is `connecting`.
  ///
  /// - Parameter outcomes: The table.
  /// - Returns: `true` when each outcome is final.
  private static func isSettled(_ outcomes: [Outcome]) -> Bool {
    !outcomes.contains { $0.result == .connecting }
  }
}

extension MCPComposition.ServerOutcome.Result {
  /// Whether the server did not connect and does not connect now, and no enable can connect it:
  /// a failure other than a disable that ended the connect.
  fileprivate var isLost: Bool {
    if case .failed(let reason) = self { reason != .connectReplaced } else { false }
  }
}

extension MCPComposition.ServerOutcome {
  /// This outcome with another result. Each other member stays.
  ///
  /// - Parameter result: The new result.
  /// - Returns: The outcome.
  fileprivate func with(_ result: Result) -> Self {
    Self(name: name, transport: transport, origin: origin, result: result)
  }
}
