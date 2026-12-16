import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

// The build of a fork through the launcher of the session directory (D205).
//
// `RouterSessionDirectory.fork(_:)` maps the cut and chooses the id of the fork. Then it asks the
// launcher of the agent for the fork (`AgentSessionLauncher.forkSession(_:)`). The agent builds
// the fork with a surface of its own and puts it in its session table. Only after that does the
// directory register the fork and mail its first prompt. Thus the first prompt runs on the
// surface of the agent, and the agent holds the fork from its start: a `session/resume` of the
// fork takes the live fork, and nothing stops and restores it.

/// The id of one `session/fork` request while the session directory builds its fork (D205).
///
/// The handler of the request sets the id as a task local around its call of
/// `RouterSessionDirectory.fork(_:)` (``RoutedACPAgent/whileForkRequestWaits(_:_:)``). The
/// Router calls the launcher of the fork (`SessionLauncher.forkSession(_:)`) in the task of that
/// caller, with no new task between them, so the launcher reads the id of the request that it
/// builds (``AgentSessionLauncher/forkSession(_:)``). A fork that the agent did not ask for (the
/// `sessions { fork }` mutation of the `graphql` tool, or of a client through the `sessions`
/// endpoint) runs in another task, so it has no id and cannot take the request.
struct ForkLaunchID: RawRepresentable, Hashable, Sendable {
  /// The `session/fork` request that the current task waits for, or `nil` for none.
  @TaskLocal static var current: ForkLaunchID?

  /// The unique value of the id.
  let rawValue: UUID
}

/// The error of a fork with no `session/fork` request whose source history does not hold the
/// tool call that forked (D205).
///
/// The launcher throws it, so the session directory refuses the fork, removes its recording
/// folder and registers nothing. The `sessions` tool puts the text of this error in its
/// corrective.
enum ToolForkHistoryError: Error, CustomStringConvertible {
  /// The projector of the source handled each output that the source sent, or it stopped, and the
  /// retained history of the source does not hold the calling tool call.
  case callingToolCallNotRecorded(source: SessionId)

  /// The text of the error, which tells the model what to do.
  var description: String {
    switch self {
    case .callingToolCallNotRecorded(let source):
      "The history of the session \(source.rawValue) did not record the tool call that forks it, "
        + "so no fork was made. Try the call again."
    }
  }
}

/// What one `session/fork` request gives its fork. The launcher reads it when it builds the
/// fork, and it writes the activation of the fork back.
struct RequestedFork: Sendable {
  /// Where the fork works, its user presence, and the MCP servers of the request.
  let placement: SessionPlacement

  /// The history that the fork copies from its source, at the cut of the request.
  let copiedHistory: SessionMergeEngine

  /// The connection of the request, which owns the fork.
  let caller: ConnectionId

  /// The activation of the mounted fork, or `nil` until the launcher mounted it.
  var activation: SessionActivation?
}

extension RoutedACPAgent {
  /// Runs `body` while `requested` waits for its launcher: the `session/fork` request gets a new
  /// id (``ForkLaunchID``), the agent keeps the request by that id, and `body` runs with the id
  /// as the task local ``ForkLaunchID/current``. The agent removes the request when `body` ends.
  ///
  /// Each request has its own id, so two requests never share an entry, also for the same source
  /// and the same client.
  ///
  /// - Parameters:
  ///   - requested: The surface and the copied history of the request.
  ///   - body: The work that forks through the session directory.
  /// - Returns: The result of `body`, and the activation of the fork that the launcher mounted
  ///   for the request, or `nil` when the launcher mounted no fork for it.
  /// - Throws: Whatever `body` throws.
  func whileForkRequestWaits<Result: Sendable>(
    _ requested: RequestedFork, _ body: @Sendable () async throws -> Result
  ) async throws -> (result: Result, activation: SessionActivation?) {
    let launch = ForkLaunchID(rawValue: UUID())
    forkLaunches[launch] = requested
    defer { forkLaunches[launch] = nil }
    let result = try await ForkLaunchID.$current.withValue(launch) {
      try await body()
    }
    return (result, forkLaunches[launch]?.activation)
  }

  /// Builds the fork of `request` with a surface of this agent, and puts it in the session table:
  /// the work of ``AgentSessionLauncher/forkSession(_:)``.
  ///
  /// The surface:
  ///
  /// - For a `session/fork` request of this agent (``RequestedFork``): the MCP servers and the
  ///   additional directories of that request, and the user presence of its connection. An
  ///   omitted list gives none (ACP).
  /// - For each other fork (the `sessions { fork }` mutation of the `graphql` tool or of the
  ///   `sessions` endpoint): the MCP servers, the additional directories and the user presence of
  ///   the source (``sourceForkPlacement(of:)``).
  ///
  /// The fork has the agent of its source (``recordForkAgent(of:for:in:)``). The agent builds the
  /// fork through `request` one time, with the tools and the additional directories of its
  /// surface (`SessionLaunchForkRequest.makeFork(tools:additionalDirectories:)`). The Router
  /// writes the directories to the `index.md` record of the fork, so the record holds them also
  /// after a restart. The session directory made the cut, so the agent does not map it again. A
  /// fork with no request copies the part of the history of its source that its model knows
  /// (``toolForkHistory(of:source:)``). Then the agent mounts the fork
  /// (``mountFork(_:composition:placement:history:owner:)``).
  ///
  /// The session directory registers the fork and mails its first prompt after this call.
  ///
  /// A fork with no request is work of its source, so a `session/cancel` of the source stops its
  /// build (``ForkBuilds``, ``stopForkBuilds(of:)``). A stopped build makes no fork. A build that
  /// made its fork before the stop refuses it, also when the fork is mounted: the fork leaves the
  /// table, and the session directory removes its recording folder. A build whose task is
  /// cancelled refuses its fork in the same way. The stop is read after the last wait of the
  /// build, so no cancel that comes during the build keeps a fork.
  ///
  /// - Parameters:
  ///   - request: The fork request of the session directory.
  ///   - launch: The id of the `session/fork` request that the fork is for
  ///     (``ForkLaunchID/current``), or `nil` for a fork that no request of this agent asked for.
  /// - Returns: The fork, mounted and not registered.
  /// - Throws: Whatever the load of the configuration, the composition, the build, the write of
  ///   the history or the mount throws, and the error of a fork at a calling tool call whose
  ///   source history does not record that call (``ToolForkHistoryError``);
  ///   `CancellationError` for a fork with no request whose source was cancelled, or whose task
  ///   was cancelled, during the build. A throw after the composition releases the surface. The
  ///   session directory then refuses the fork and removes its recording folder.
  func launchFork(_ request: SessionLaunchForkRequest, for launch: ForkLaunchID?) async throws
    -> any RoutedSession
  {
    let requested = launch.flatMap { forkLaunches[$0] }
    guard requested == nil else {
      return try await buildFork(request, for: launch)
    }
    forkBuilds.begin(request.forkID, of: SessionId(rawValue: request.sourceID.description))
    defer { forkBuilds.end(request.forkID) }
    let fork = try await buildFork(request, for: nil)
    // No wait comes between this read and the return, and the cancel of the source sets its mark
    // on this actor. So a cancel either finds the build here and gets its fork refused, or it
    // comes after the build, when the call that forks made its fork.
    guard !forkBuilds.isStopped(request.forkID), !Task.isCancelled else {
      await discardUnopenedFork(request.forkID)
      throw CancellationError()
    }
    return fork
  }

  /// Builds and mounts the fork of `request`: the work of ``launchFork(_:for:)``, which adds the
  /// stop of the build by a cancel of the source.
  ///
  /// - Parameters:
  ///   - request: The fork request of the session directory.
  ///   - launch: The id of the `session/fork` request that the fork is for, or `nil` for none.
  /// - Returns: The fork, mounted and not registered.
  /// - Throws: As ``launchFork(_:for:)``.
  private func buildFork(_ request: SessionLaunchForkRequest, for launch: ForkLaunchID?)
    async throws -> any RoutedSession
  {
    let forkId = SessionId(rawValue: request.forkID.description)
    let requested = launch.flatMap { forkLaunches[$0] }
    let placement = requested?.placement ?? sourceForkPlacement(of: request)
    let context = try await loadSessionContext(workingDirectory: placement.workingDirectory)
    recordForkAgent(of: request.sourceID, for: forkId, in: context.transcriptRoot)
    let composition = try await composeSession(
      from: context, workingDirectory: placement.workingDirectory,
      additionalRoots: placement.additionalRoots, clientMCPServers: placement.clientMCPServers,
      userPresence: placement.userPresence, resuming: forkId)
    do {
      // A build that a cancel of the source stopped makes no fork, so no list shows one.
      guard requested != nil || forkBuilds.reachFork(request.forkID) else {
        throw CancellationError()
      }
      let fork = try await request.makeFork(
        tools: composition.surface.tools, additionalDirectories: placement.additionalRoots)
      forkBuilds.noteFork(request.forkID, recordsIn: fork.recordingDirectory)
      let history: SessionMergeEngine
      if let requested {
        history = requested.copiedHistory
      } else {
        await forkHistoryGate?(request.forkID)
        history = try await toolForkHistory(of: fork, source: request.sourceID)
        // A history that held the record at once had no wait that a cancel ends, so the stop is
        // read here: a stopped fork is not mounted.
        guard !forkBuilds.isStopped(request.forkID) else {
          throw CancellationError()
        }
        try Task.checkCancellation()
      }
      let activation = try await mountFork(
        fork, composition: composition, placement: placement, history: history,
        owner: requested?.caller)
      if let launch {
        forkLaunches[launch]?.activation = activation
      }
      return fork
    } catch {
      composition.surface.shellOutput?.finish()
      await composition.surface.shutdown()
      throw error
    }
  }

  /// Mounts a fork that the launcher built, before the session directory registers it.
  ///
  /// The agent writes the copied history to the history file of the fork first
  /// (``SessionHistoryFile``), also when the copy is empty. Thus each later restore of the fork
  /// reads the copy, also in a new process. The copy then goes to the transcript search index
  /// as the history of the fork, off the turn. The hooks of the fork see the key of its folder, as
  /// for each other session of the folder. The connection of a `session/fork` request owns the
  /// fork before the mount, so each update of the mount goes to it. A fork with no owner keeps
  /// its updates in its retained history until a connection takes it with `session/resume`.
  ///
  /// - Parameters:
  ///   - fork: The fork, not registered.
  ///   - composition: The composition of the fork.
  ///   - placement: Where the fork works.
  ///   - history: The history that the fork copies from its source.
  ///   - owner: The connection that owns the fork, or `nil` for none.
  /// - Returns: The activation of the fork.
  /// - Throws: Whatever the write of the history file or the mount throws.
  private func mountFork(
    _ fork: any RoutedSession, composition: SessionComposition, placement: SessionPlacement,
    history: SessionMergeEngine, owner: ConnectionId?
  ) async throws -> SessionActivation {
    let forkId = SessionId(rawValue: fork.id.description)
    try SessionHistoryFile.write(history, in: fork.recordingDirectory)
    transcriptSearchUpdates.indexHistory(history, of: forkId)
    SnapshotSessionKeys.shared.record(
      HookLineage(workingDirectory: placement.workingDirectory, origin: .forked).sessionKey,
      for: forkId)
    if let owner {
      connections.recordStart(of: forkId, by: owner)
    }
    return try await mountSession(
      fork, composition: composition, placement: placement, history: history)
  }

  /// The placement of a fork that no `session/fork` request of this agent asked for: the folder
  /// of the fork, with the additional directories, the user presence and the MCP servers of its
  /// source. A source that the table does not hold gives no additional directory, no MCP server
  /// and the presence of a user.
  ///
  /// - Parameter request: The fork request of the session directory.
  /// - Returns: The placement.
  private func sourceForkPlacement(of request: SessionLaunchForkRequest) -> SessionPlacement {
    let source = sessions[SessionId(rawValue: request.sourceID.description)]
    return SessionPlacement(
      workingDirectory: request.workingDirectory,
      additionalRoots: source?.additionalRoots ?? [],
      userPresence: source?.userPresence ?? .interactive,
      clientMCPServers: source?.clientMCPServers ?? [])
  }

  /// Records the agent of the source of a fork as the agent of the fork
  /// (``SessionAgentStore``), so the composition of the fork and each later restore of it read
  /// the agent of the source. A source with no agent record records nothing: the fork then gets
  /// the agent of a new session. A failed write goes to the log, with the same result
  /// (``recordAgent(_:for:in:)``).
  ///
  /// - Parameters:
  ///   - source: The source of the fork.
  ///   - forkId: The fork.
  ///   - transcriptRoot: The recording root of the source and of the fork.
  private func recordForkAgent(of source: ULID, for forkId: SessionId, in transcriptRoot: URL) {
    guard
      let choice = SessionAgentStore.choice(
        of: SessionId(rawValue: source.description), in: transcriptRoot)
    else {
      return
    }
    recordAgent(choice, for: forkId, in: transcriptRoot)
  }

  /// The history that a fork copies when no `session/fork` request of this agent asked for it:
  /// the part of the retained history of its source that the model of the fork knows.
  ///
  /// The agent does not get the cut of such a fork. It reads the cut from the transcript of the
  /// fork and the settled transcript of the source (``callingRound(of:forkedAs:)``):
  ///
  /// - **A fork at the calling tool call** (`SessionForkCut.callingToolCall`). The part ends
  ///   before the call that forked (``SessionMergeEngine/forkEnd(keepingToolCalls:)``).
  /// - **Each other fork** (the `sessions { fork }` mutation cuts at the last completed turn).
  ///   The part ends before the answer that runs now, and holds each entry when no answer runs
  ///   (``SessionForkPoint/lastCompletedTurn``).
  ///
  /// The projector of the source records the answer that runs in its own step, so the launcher
  /// first waits until the history of the source is complete (``completeHistory(of:holding:)``).
  /// The source history is the one in the table, else the recorded one (``RecordedHistory``): a
  /// fork records in the folder of its source. The fork writes no file of its source.
  ///
  /// - Parameters:
  ///   - fork: The fork, built.
  ///   - source: The source of the fork.
  /// - Returns: The copied history.
  /// - Throws: ``ToolForkHistoryError/callingToolCallNotRecorded(source:)`` when the history of
  ///   the source does not record the call that forked; the cancel of the wait.
  private func toolForkHistory(of fork: any RoutedSession, source: ULID) async throws
    -> SessionMergeEngine
  {
    let sourceId = SessionId(rawValue: source.description)
    let forkTranscript = await fork.transcript
    let round = await callingRound(of: sourceId, forkedAs: forkTranscript)
    let sourceHistory: SessionMergeEngine
    if let recorded = try await completeHistory(of: sourceId, holding: round, for: fork.id) {
      sourceHistory = recorded
    } else {
      sourceHistory = await RecordedHistory.read(
        in: fork.recordingDirectory.deletingLastPathComponent(), sessionId: sourceId
      ).history
    }
    let end =
      round.isEmpty
      ? ForkSourceHistory.snapshot(of: sourceHistory, recipients: [sourceId])
        .end(of: .lastCompletedTurn)
      : sourceHistory.forkEnd(keepingToolCalls: forkTranscript.toolCallIds)
    guard let end else {
      return TerminalOutputFiles.engine()
    }
    return sourceHistory.copiedHistory(endingAt: end)
  }

  /// The tool calls of the round that forked, for a fork at the calling tool call (D205), else
  /// none.
  ///
  /// The Router settles the transcript of the source at the calling tool call before such a fork,
  /// and the fork has the prompt of the running turn. So the round is each tool call of the
  /// settled source transcript that the fork transcript does not keep. A fork at the last
  /// completed turn does not have the prompt of the running turn, which the settled source
  /// transcript holds after an other tool call of that turn. The cut of the Router
  /// (`SessionLaunchForkRequest.forkedAtHistoryOrdinal`) is no key: it counts the entries of the
  /// recorded Router history, and the retained history has other entries.
  ///
  /// - Parameters:
  ///   - sourceId: The source of the fork.
  ///   - forkTranscript: The transcript of the fork.
  /// - Returns: The ids of the calls. They are none also when the table does not hold the source.
  private func callingRound(of sourceId: SessionId, forkedAs forkTranscript: Transcript) async
    -> Set<String>
  {
    guard let source = sessions[sourceId] else {
      return []
    }
    let transcript = await source.session.transcript
    guard transcript.promptIds.isSubset(of: forkTranscript.promptIds) else {
      return []
    }
    return transcript.toolCallIds.subtracting(forkTranscript.toolCallIds)
  }

  /// The retained history of a source in the table, after its projector recorded what a fork
  /// needs (D205).
  ///
  /// The Router announces each call of a round before the first tool body of the round runs, so
  /// the event of a call of the round is sent before this call. The projector of the source records
  /// it when it handles the event. So the launcher waits until the projector handled each output
  /// that the source sent before (``SessionProjector/handleSentOutputs()``), and has no time limit:
  /// a slow client or a busy machine makes the fork late, and does not make it fail. The wait ends
  /// when the source closes, when its projector stops, when the task of the fork is cancelled, and
  /// when a cancel of the source stops the build of the fork (``ForkBuilds``).
  ///
  /// With no calling round, the fork needs the record of the answer that runs now, which the
  /// projector gets before the first call of that answer. With a calling round, a history that
  /// already holds a call of the round is complete, and the launcher does not wait. The ACP id of
  /// a tool call is the id of the call in the transcript (``ACPEventTranslator``).
  ///
  /// - Parameters:
  ///   - sourceId: The source of the fork.
  ///   - round: The tool calls of the round that forked (``callingRound(of:forkedAs:)``).
  ///   - fork: The id of the fork whose build waits.
  /// - Returns: The history, or `nil` when the table does not hold the source and the fork has no
  ///   calling round.
  /// - Throws: ``ToolForkHistoryError/callingToolCallNotRecorded(source:)`` when the history does
  ///   not hold a call of the round after the wait, also when the source left the table
  ///   meanwhile; the cancel of the wait.
  private func completeHistory(
    of sourceId: SessionId, holding round: Set<String>, for fork: ULID
  ) async throws -> SessionMergeEngine? {
    guard let source = sessions[sourceId] else {
      return nil
    }
    if let history = sessions[sourceId]?.history, history.holdsToolCall(among: round) {
      return history
    }
    try await waitForSentOutputs(of: source.projector, for: fork)
    let history = sessions[sourceId]?.history
    guard round.isEmpty || history?.holdsToolCall(among: round) == true else {
      throw ToolForkHistoryError.callingToolCallNotRecorded(source: sourceId)
    }
    return history
  }

  /// Waits until a projector handled each output that its session sent before
  /// (``SessionProjector/handleSentOutputs()``), until the current task is cancelled, or until a
  /// cancel of the source stops the build of the fork (``ForkBuilds/stop(of:)``).
  ///
  /// A cancel ends the wait of the projector only while the session compacts, and a projector can
  /// wait for a client that does not read. So a task of its own waits for the projector, and the
  /// caller waits for the end of a stream, which also ends at a cancel and at the stop.
  ///
  /// - Parameters:
  ///   - projector: The projector.
  ///   - fork: The id of the fork whose build waits.
  /// - Throws: `CancellationError` when the current task is cancelled, or when a cancel of the
  ///   source stopped the build.
  private func waitForSentOutputs(of projector: SessionProjector, for fork: ULID) async throws {
    let (handled, end) = AsyncStream.makeStream(of: Void.self)
    let wait = Task {
      await projector.handleSentOutputs()
      end.finish()
    }
    defer { wait.cancel() }
    forkBuilds.whileWaiting(fork) { end.finish() }
    for await _ in handled {}
    try Task.checkCancellation()
    guard !forkBuilds.isStopped(fork) else {
      throw CancellationError()
    }
  }

  /// Stops the build of each fork that the work of a session builds now: the part of a
  /// `session/cancel` for the forks of the session (``ForkBuilds``). The call sets the marks and
  /// returns with no wait.
  ///
  /// - Parameter sessionId: The session that the cancel stops.
  /// - Returns: The id of each stopped fork whose build reached its fork, for
  ///   ``awaitRemoval(ofStoppedForks:)``.
  nonisolated func stopForkBuilds(of sessionId: SessionId) -> [ULID] {
    forkBuilds.stop(of: sessionId)
  }

  /// Waits until each stopped fork is in no session list: until its build ended, and until the
  /// session directory removed the recording folder of the fork that the build made. A list
  /// reads the recorded forks from these folders, so a list after this call shows none of the
  /// forks.
  ///
  /// Each wait ends. A stopped build ends its waits and refuses its fork
  /// (``launchFork(_:for:)``). The session directory removes the folder of a refused fork when
  /// its launcher throws, and a build that made no fork has no folder to wait for. A removal
  /// that fails goes to the log of the Router, and the folder stays: the wait for it then ends
  /// with the calling task. A cancel of the calling task ends each wait.
  ///
  /// - Parameter forks: The stopped forks (``stopForkBuilds(of:)``).
  nonisolated func awaitRemoval(ofStoppedForks forks: [ULID]) async {
    for fork in forks {
      await forkBuilds.waitForEnd(of: fork)
      guard let node = forkBuilds.refusedNode(of: fork) else {
        continue
      }
      await FolderRemovalWait.wait(for: node)
      forkBuilds.forgetRefusedNode(of: fork)
    }
  }
}
