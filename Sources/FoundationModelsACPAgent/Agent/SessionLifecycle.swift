import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsRouter
import Logging

extension RoutedACPAgent {
  /// Closes one session and releases its resources.
  ///
  /// This is a MUST. A close during an active prompt cancels the prompt as
  /// `session/cancel` would, and the `idle` terminator with the `cancelled`
  /// stop reason goes out before this response. Then the session sweep runs
  /// through ``RoutedSession/close()`` — `deinit` does not run it — every
  /// descendant closes, the host-owned shell stream finishes, and the MCP
  /// servers shut down after the sweep. Recording closes; the transcript
  /// stays on disk, so the session stays listable and resumable.
  ///
  /// - Parameter params: The request naming the session to close.
  /// - Returns: The empty response. Close is idempotent: a second close of
  ///   the same session answers `{}` as well. The agent reads a closed root session from the
  ///   session store (``isClosedInStore(_:)``), because the entry of a closed session leaves
  ///   the table at the end of its teardown (card ^1xa46ze). A second close that comes while the
  ///   first still runs waits for its end.
  /// - Throws: The order rule's invalid-request error, or
  ///   `RequestError.unknownSession` for an id that no session of the table or of the store
  ///   holds.
  public func closeSession(_ params: CloseSessionRequest) async throws -> CloseSessionResponse {
    try await closeSession(params, from: .direct)
  }

  /// Closes one session for one connection: the work of
  /// ``closeSession(_:)``.
  ///
  /// - Parameters:
  ///   - params: The request naming the session to close.
  ///   - caller: The connection of the request.
  /// - Returns: The empty response.
  /// - Throws: The errors that ``closeSession(_:)`` names.
  func closeSession(_ params: CloseSessionRequest, from caller: ConnectionId) async throws
    -> CloseSessionResponse
  {
    try requireInitialized(before: ACPMethod.sessionClose, from: caller)
    guard sessions[params.sessionId] != nil else {
      guard await isClosedInStore(params.sessionId) else {
        throw RequestError.unknownSession(id: params.sessionId)
      }
      return CloseSessionResponse()
    }
    try requirePermitted(ACPMethod.sessionClose, on: params.sessionId)
    await tearDownSession(params.sessionId)
    return CloseSessionResponse()
  }

  /// Moves one session to the Trash: `session/delete` is Move to Trash on
  /// this agent, which advertises the Trash (`SAH.InitializeMeta.trash`).
  /// The session stays recorded. `_sah/session/putBack` gives it back, and
  /// `_sah/session/emptyTrash` is the one delete (card ^q293d42).
  ///
  /// An active session is closed first, with the full `session/close`
  /// semantics (``closeSession(_:)``, descendants included). An id that
  /// never existed, or one already deleted, gives silent success: "nothing
  /// to remove" is not an error. A session in the Trash already stays
  /// there, with no error.
  ///
  /// - Parameter params: The request naming the session to move to the
  ///   Trash.
  /// - Returns: The empty response.
  /// - Throws: The order rule's invalid-request error, or the error of the
  ///   session directory.
  public func deleteSession(_ params: DeleteSessionRequest) async throws -> DeleteSessionResponse {
    try await deleteSession(params, from: .direct)
  }

  /// Moves one session to the Trash for one connection: the work of
  /// ``deleteSession(_:)``.
  ///
  /// - Parameters:
  ///   - params: The request naming the session to move to the Trash.
  ///   - caller: The connection of the request.
  /// - Returns: The empty response.
  /// - Throws: The order rule's invalid-request error, or the error of the
  ///   session directory.
  func deleteSession(
    _ params: DeleteSessionRequest, from caller: ConnectionId
  ) async throws -> DeleteSessionResponse {
    try requireInitialized(before: ACPMethod.sessionDelete, from: caller)
    try requirePermitted(ACPMethod.sessionDelete, on: params.sessionId)
    guard let id = ULID(ulidString: params.sessionId.rawValue) else {
      // A non-ULID id names no session this agent ever minted.
      return DeleteSessionResponse()
    }
    do {
      try await moveToTrash(params.sessionId, id: id, by: caller)
    } catch SessionDirectoryError.unknownSession {
      return DeleteSessionResponse()
    }
    return DeleteSessionResponse()
  }

  /// Moves the session `id` to the Trash of the session directory. An
  /// entry of the session table closes first, as `session/close` closes it,
  /// and leaves the table: a session in the Trash is not live.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - id: The ULID of the session.
  ///   - caller: The connection of the request, for the audit of the
  ///     directory.
  /// - Throws: `SessionDirectoryError.unknownSession` when no session has
  ///   the id, or another error of the session directory.
  func moveToTrash(_ sessionId: SessionId, id: ULID, by caller: ConnectionId) async throws {
    if sessions[sessionId] != nil {
      await tearDownSession(sessionId)
      sessions.removeValue(forKey: sessionId)
      recordActiveSessions()
    }
    try await sessionDirectory.trash(id, by: .user(clientID: caller.rawValue))
  }

  // MARK: - The files of the agent at Empty Trash

  /// Deletes the files that the agent keeps for each deleted session of
  /// `ids`: the deletion hook of the session directory
  /// (``AgentSessionDeletionHost``). The directory calls it after Empty
  /// Trash removed the recordings, so the `index.md` of each id is gone.
  ///
  /// - The host folder `<root>/<id>/` under each candidate root: a fork
  ///   records in the folder of its source, and its own folder holds only
  ///   the files of the agent.
  /// - The folder of the large tool outputs of the session
  ///   (``AgentHome/toolOutputDirectory(of:session:)``), and no folder of another session.
  /// - The items of the transcript search, and the content catalog record.
  /// - The snapshot timeline of the working directory of a deleted session,
  ///   when no other session uses it (``removeSnapshotTimeline(of:recorded:)``).
  ///   The key is the key of the working folder of the summary, which the
  ///   directory read before the delete, also for a session that never ran
  ///   in this process, and the key that the agent recorded for the session
  ///   (``SnapshotSessionKeys``) when it has one.
  /// - The entry of a deleted session in the session table, if it still has one.
  ///
  /// The call cannot fail: each failed removal is logged.
  ///
  /// - Parameter deleted: The summaries of the deleted sessions, read
  ///   before the delete, oldest first.
  func deleteHostFiles(of deleted: [SessionSummary]) async {
    let roots = await candidateTranscriptRoots()
    let remaining = Self.recordedSessions(under: roots)
    var timelineKeys: Set<String> = []
    for summary in deleted {
      let sessionId = SessionId(rawValue: summary.id.ulidString)
      timelineKeys.insert(AgentHome.projectKey(of: summary.workingDirectory))
      if let key = SnapshotSessionKeys.shared.sessionKey(of: sessionId.rawValue) {
        timelineKeys.insert(key)
      }
      sessions.removeValue(forKey: sessionId)
      connections.forget(sessionId)
      removeSessionTree(ulidString: summary.id.ulidString, from: roots)
      removeToolOutputFolder(of: summary)
      SnapshotSessionKeys.shared.forget(sessionId)
    }
    transcriptSearchUpdates.remove(Set(deleted.map { SessionId(rawValue: $0.id.ulidString) }))
    contentRemovalFeed.publish(deleted.map(\.id).sorted())
    for key in timelineKeys.sorted() {
      await removeSnapshotTimeline(of: key, recorded: remaining)
    }
  }

  /// Adopts `descendant` as a child of `sessionId`, so `session/close`
  /// closes it too. A fork is this session's work: if it continued after
  /// the close, it would take the model from other sessions with no
  /// watcher. The runs
  /// of the `agents` tool are not registered here: the teardown stops them
  /// through `SessionSurface.stopAgentRuns()`.
  ///
  /// - Parameters:
  ///   - descendant: The child session to close at the parent's teardown.
  ///   - sessionId: The parent session in the table.
  func adoptDescendant(_ descendant: any RoutedSession, of sessionId: SessionId) {
    sessions[sessionId]?.descendants.append(descendant)
  }

  // MARK: - The close of the connection

  /// Tears down one connection after it closed (ACPA-5d, D120 d): removes
  /// its row from ``connections`` and frees each session that it owns. A
  /// freed session has no owner, and it is not closed: its work goes on
  /// (D68), each of its updates goes into its retained history, and any
  /// connection that can take it takes it with `session/resume`. A client
  /// can go away with no `session/close`: it closes its end of the wire,
  /// its input stream fails, or the host closes the connection. One
  /// `notice` record names the reason. The teardown also cancels each
  /// GraphQL tunnel subscription of the connection (ACPA-13), because no
  /// notification of it can reach the client.
  ///
  /// The teardown task of ``bind(connection:)`` calls it when
  /// `AgentSideConnection.closed` gives its reason. The connection already
  /// ended each inbound handler then, so no handler of it runs beside this
  /// teardown.
  ///
  /// The close of the sessions is the job of the host at its end
  /// (``closeOpenSessions()``, ``shutdown()``), not of a connection close.
  /// A connection loss while the process lives is not a shutdown of the
  /// sessions: they stay active and nothing is suspended, because ACP lets
  /// the agent go on with the work or cancel it.
  ///
  /// - Parameters:
  ///   - id: The id of the closed connection.
  ///   - reason: Why the connection closed.
  func tearDownConnection(_ id: ConnectionId, after reason: ConnectionCloseReason) {
    var metadata: Logger.Metadata = [
      ACPAgentTelemetry.LogMetadataKey.connectionCloseReason:
        "\(Self.connectionCloseReasonName(reason))"
    ]
    if case .transportFailed(let error) = reason {
      metadata[ACPAgentTelemetry.LogMetadataKey.errorType] =
        "\(ACPAgentTelemetry.errorTypeName(of: error))"
    }
    ACPAgentTelemetry.logger(.sessionLifecycle).notice(
      "The connection closed. Its sessions go on with no owner.", metadata: metadata)
    connections.remove(id)
    graphQLSubscriptions.cancelAll(of: id)
  }

  /// Closes each open session of the agent, as `session/close` closes one:
  /// the shell stream finishes, the MCP servers shut down, and
  /// `session-history.json` is written. A session already closed is
  /// skipped. A host calls it at its end, after its connections closed,
  /// because a closed connection frees its sessions and does not close
  /// them (``tearDownConnection(_:after:)``), and `RoutedSession` does not
  /// run its sweep in `deinit`.
  ///
  /// After the sessions close, the call waits until the hook dispatcher
  /// delivered each post event (`HookDispatcher.drain()`). Thus the
  /// `SessionEnd` of each session and the last snapshots are complete
  /// before the host process ends, for `acp-agent acp` and for
  /// `acp-agent run`. Last, the call stops each fetch of the
  /// ``marketplaceStores``, and the watch of each `config.yaml` of the
  /// ``settingsStore`` (``SettingsStore/stopWatching()``), because no session
  /// reads the settings again.
  ///
  /// The agent stays usable: a later `session/resume` brings a closed
  /// session back.
  public func closeOpenSessions() async {
    await closeSessions { _ in true }
    await stopStores()
  }

  /// Stops the ``marketplaceStores``, which also ends a launch sync that a person skipped, and
  /// then the watch of the ``settingsStore``, which the marketplace stores read.
  private func stopStores() async {
    await marketplaceStores.stop()
    await settingsStore.stopWatching()
  }

  /// The orderly shutdown of the process: suspends every live Router session, then closes
  /// each open session, with the history written and the MCP servers stopped.
  ///
  /// The order matters. The suspend comes first: after it the journal of a session refuses
  /// every terminal event, so a run that works at this moment stays an orphan in the journal
  /// of its caller, and the next start can restore it. Then each session closes. The shutdown
  /// does not cancel the open prompt of a session: the open tool calls of the session and of
  /// its children get the status `paused` and no final status, and the prompt ends as
  /// interrupted (``interruptOpenWork(of:entry:)``). The history then reads the calls as
  /// interrupted, and a resume restores the child of each. The
  /// agent runs of the surface of a session are stopped (`AgentRunner.stop()`), never cancelled
  /// (`cancelRuns`): a stop marks no run as ended and posts no result. A user `session/close`
  /// is not a shutdown, and it keeps cancelling the runs and marking them as ended
  /// (``closeSession(_:)``).
  ///
  /// A connection that closes while the process lives is not a shutdown: the sessions stay
  /// active (``tearDownConnection(_:after:)``), and nothing is suspended.
  ///
  /// After the close, the shutdown stops each folder watch of the agent: the watches of the
  /// agent itself (``stopAgentWatches()``), and the watches of the stores.
  ///
  /// Then the shutdown waits until the transcript search index applied each change
  /// that it got (the history of each closed session too), and until the index wrote its
  /// catalog to its folder. Thus the next start of the agent finds the last turn (D207). The
  /// follow of the external sessions stops before that wait, so the saves hold its last change.
  /// Then the index of the external sessions stops its watches and its reads, and writes its
  /// last index file (D212).
  ///
  /// A cancel of the shutdown ends each wait for a stop at once: the scheduler, a model slot
  /// switch, the agent runs, the close of each Router session, the release of the session level
  /// of each folder, the MCP servers and watches of each surface, the delivery of the hook
  /// events, the watches of the agent, the stores, the watch of the settings, and the search
  /// indexes (``CancellableWait/stop(endsAtCancel:_:)``). Each such stop goes on with no waiter. The
  /// shutdown then still pauses each session and writes its history. The waits that a cancel
  /// does not end are for the work of the agent itself: the updates of the pause, and the end of
  /// each projector. Their sends fail at once when the connection is closed.
  ///
  /// A shutdown that runs in a task that is already cancelled cancels each stop before it
  /// starts. This is the rule and it stays: a stop that reads its cancel does less then. For
  /// example, the stop of an MCP server ends without its orderly exit, and the projector
  /// flush may drop events that were buffered. Each package stop must return at its cancel, and
  /// the shutdown never waits on a clock (card ^b4zf9hh).
  ///
  /// From its first step on, the agent makes no session: `session/new`, `session/resume`,
  /// `session/fork` and each registration of a session (a nested session too) end with
  /// ``RequestError/agentShutDown(operation:)`` (card ^m1wzv1c). The shutdown stops the rule watches of
  /// the agent, so a session that it made later would read a stale rule book. The mark never goes
  /// back: a host that wants a session makes a new agent.
  ///
  /// The call is for `acp-agent acp` and `acp-agent run` when the process ends: on the end of
  /// the input, on `SIGTERM`, and after a prompt of the command line. With no live session it
  /// closes nothing and returns.
  public func shutdown() async {
    // The mark has no suspension before it. From here on the agent makes no session
    // (``requireRunning(for:)``), so no session registers after the pause below marked the open ones.
    beginShutdown()
    // No firing starts a session after this point.
    let schedules = processSchedules
    await CancellableWait.stop { await schedules?.stop() }
    sessionDirectory.suspendLiveSessions()
    await closeSessions(where: { _ in true }, isShutdown: true)
    await CancellableWait.stop { await self.stopAgentWatches() }
    // The end of the watch of the settings comes after the stop of each of their readers that
    // the agent stops, and no read after it watches a level again. One stop holds the two, so a
    // cancelled shutdown keeps this order too.
    await CancellableWait.stop {
      await self.stopStores()
      await self.settingsStore.endWatching()
    }
    await waitUntilTheSearchIndexApplied()
    let updates = transcriptSearchUpdates
    await CancellableWait.stop { await updates.stopFollowingExternalSessions() }
    let index = transcriptSearchIndex
    await CancellableWait.stop { await index.waitForSaves() }
    let externalIndex = sessionImporter.index
    await CancellableWait.stop { await externalIndex.stop() }
  }

  /// Stops the watches that the agent holds for its whole life: the watch of the `profiles`
  /// folder of the ``modelsEndpoint``, the watch of each library domain (``libraryWatches``),
  /// and the watches of the rules: of the book of the ``processRuleGate``, of the user rule
  /// folders of the ``ruleRegistry`` under it, and the shared start watch of both
  /// (``ruleRootWatches``). The process has one folder watcher, so the
  /// shutdown stops them and does not wait for the release of the agent (cards ^qytf60q,
  /// ^tct4078, ^30w4z4s). The models endpoint stops before the settings store: the endpoint
  /// starts the watch of the user level of the store. The book stops before its registry, which
  /// it follows.
  private func stopAgentWatches() async {
    await modelsEndpoint.stopWatching()
    await libraryWatches.stopAll()
    await processRuleGate.book.stopWatching()
    await ruleRegistry.stopWatching()
    for watch in ruleRootWatches {
      await watch.stop()
    }
  }

  /// Closes each open session that has no owner now, as `session/close`
  /// closes one, and waits until the hook dispatcher delivered each post
  /// event. A session that a bound connection or ``ConnectionId/direct``
  /// owns stays open, and the watch of the ``settingsStore`` goes on.
  ///
  /// A host that serves many connections in turn calls it to end the
  /// sessions that no client took after their connection closed. The test
  /// harness calls it at the close of one harness, so that the sessions of
  /// that harness end inside its test, while another harness on the same
  /// agent keeps its own sessions.
  public func closeSessionsWithNoOwner() async {
    await closeSessions { connections.owner(of: $0) == nil }
  }

  /// Closes each open session that `isSelected` accepts, as `session/close`
  /// closes one, and then waits until the hook dispatcher delivered each
  /// post event. A session already closed is skipped. A session whose teardown runs now is not
  /// skipped: the call waits for the end of that teardown (card ^fx2rjdq), so it returns only
  /// when the surface of each selected session ended.
  ///
  /// - Parameters:
  ///   - isSelected: Whether the session with this id is closed.
  ///   - isShutdown: `true` for the shutdown of the process (``shutdown()``), passed to
  ///     ``tearDownSession(_:entry:isShutdown:)``.
  private func closeSessions(
    where isSelected: (SessionId) -> Bool, isShutdown: Bool = false
  ) async {
    // A closed entry in the table is one whose teardown runs now: it leaves the table at the end
    // of the teardown. The call joins that teardown.
    let open = sessions.filter {
      (!$0.value.isClosed || sessionTeardowns.isRunning($0.key)) && isSelected($0.key)
    }
    let parents = open.compactMapValues(\.parentSessionId)
    for sessionId in Self.parentsFirst(Array(open.keys), parents: parents) {
      // The teardown of a parent retires the sessions nested in it, so a nested one is gone from
      // the table when its turn comes, and its teardown returns at once.
      await tearDownSession(sessionId, isShutdown: isShutdown, stopsEndAtCancel: isShutdown)
    }
    await drainHookEvents(endsAtCancel: isShutdown)
  }

  /// Waits until the hook dispatcher delivered each post event. The shutdown of the process ends
  /// the wait at its cancel (``CancellableWait/stop(endsAtCancel:_:)``): a visitor of a hook can
  /// hold the delivery for ever, and a test proves the end of the wait with no clock, as the step
  /// that it is (card ^b4zf9hh).
  ///
  /// The call is `nonisolated`, so a test runs it on one serial executor and reads the order of
  /// its end and of a cancel.
  ///
  /// - Parameter endsAtCancel: Whether a cancel of the calling task ends the wait.
  nonisolated func drainHookEvents(endsAtCancel: Bool) async {
    let dispatcher = hooks.dispatcher
    await CancellableWait.stop(endsAtCancel: endsAtCancel) { await dispatcher.drain() }
  }

  /// Waits until the transcript search index applied each change that it got, also the history of
  /// each closed session, so the next start of the agent finds the last turn (D207). A cancel of
  /// the shutdown ends the wait. The call is `nonisolated` for the same reason as
  /// ``drainHookEvents(endsAtCancel:)``.
  nonisolated func waitUntilTheSearchIndexApplied() async {
    let updates = transcriptSearchUpdates
    await CancellableWait.stop { await updates.waitUntilApplied() }
  }

  /// The name of a close reason, for the log record of a connection close.
  /// The error of a failed transport is not in the name, because an error
  /// message can hold content.
  ///
  /// - Parameter reason: Why the connection closed.
  /// - Returns: `endOfInput`, `transportFailed` or `closedLocally`.
  static func connectionCloseReasonName(_ reason: ConnectionCloseReason) -> String {
    switch reason {
    case .endOfInput: "endOfInput"
    case .transportFailed: "transportFailed"
    case .closedLocally: "closedLocally"
    }
  }

  // MARK: - The closing order

  /// Puts the sessions of a close in the order of the visit: a session before the sessions nested
  /// in it. The session that owns the surface stops the agent runs first, and then it retires the
  /// sessions nested in it (``tearDownSession(_:entry:isShutdown:)``). A nested session that closes
  /// before that would end its run as cancelled, and the result of the run would go to the
  /// caller. The table has no order, so the visit sorts by the depth of each session. The ids
  /// break a tie, so the order is the same on each call.
  ///
  /// - Parameters:
  ///   - sessionIds: The sessions to visit.
  ///   - parents: The parent of each nested session. A session with no key has no parent.
  /// - Returns: Each session of `sessionIds` once, the less nested one first.
  static func parentsFirst(_ sessionIds: [SessionId], parents: [SessionId: SessionId])
    -> [SessionId]
  {
    sessionIds.sorted { lhs, rhs in
      let (lhsDepth, rhsDepth) = (depth(of: lhs, in: parents), depth(of: rhs, in: parents))
      return lhsDepth == rhsDepth ? lhs.rawValue < rhs.rawValue : lhsDepth < rhsDepth
    }
  }

  /// The number of parents above a session. The walk ends after one step for each parent link, so
  /// a cycle of links gives a number and does not loop without end.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - parents: The parent of each nested session.
  /// - Returns: `0` for a session with no parent.
  private static func depth(of sessionId: SessionId, in parents: [SessionId: SessionId]) -> Int {
    var depth = 0
    var current = sessionId
    while depth < parents.count, let parent = parents[current] {
      depth += 1
      current = parent
    }
    return depth
  }

  // MARK: - The teardown

  /// Runs the full `session/close` teardown of one session: cancel the open prompts (at the
  /// shutdown of the process: pause the open tool calls and interrupt the prompts),
  /// stop the agent runs, run the session sweep, close every descendant,
  /// wait for the end of the cancelled prompts,
  /// finish the shell stream, shut the MCP servers down, and write the
  /// retained history to its file — in that order. The entry is marked closed early, and a root
  /// session leaves the table at the end, so the table grows with no closed session. A resume
  /// of the id loads the session from the store.
  ///
  /// The close of the Router session is the only call that cancels a
  /// compaction. So no step before it waits behind a compaction.
  ///
  /// A session that is nested in another one (``ActiveSession/parentSessionId``)
  /// borrows the surface of its parent. Its teardown never stops the agent
  /// runs, never finishes the shell stream and never shuts the surface
  /// down: only the session that owns the surface does
  /// (``ActiveSession/ownsSurface``). Each session nested in the session
  /// retires (``retireSession(_:)``) after the agent runs stop.
  ///
  /// It is idempotent, and a second caller joins the first. A session that the table does not
  /// hold has released its resources, so this returns at once. A session whose teardown runs now
  /// is not torn down twice: the call waits until that teardown ended, or until the task is
  /// cancelled (``SessionTeardowns``, card ^fx2rjdq).
  ///
  /// - Parameters:
  ///   - sessionId: The session to tear down.
  ///   - isShutdown: `true` for the shutdown of the process (``shutdown()``): the open prompts
  ///     and tool calls are interrupted and paused (``interruptOpenWork(of:entry:)``), and the
  ///     agent runs are stopped and not cancelled, so they stay restorable.
  ///   - stopsEndAtCancel: `true` in the shutdown of the process, also for a nested session
  ///     that it retires: a cancel then ends the wait for each stop
  ///     (``CancellableWait/stop(endsAtCancel:_:)``).
  /// - Returns: The retained history of the session as the teardown left it, for a resume that
  ///   keeps it. `nil` when this call did no teardown: the table did not hold the session, or
  ///   it joined the teardown of another caller.
  @discardableResult
  func tearDownSession(
    _ sessionId: SessionId, isShutdown: Bool = false, stopsEndAtCancel: Bool = false
  ) async -> SessionMergeEngine? {
    guard sessions[sessionId] != nil else {
      return nil
    }
    guard sessionTeardowns.begin(sessionId) else {
      await teardownJoinGate?(sessionId)
      await sessionTeardowns.waitForEnd(of: sessionId)
      return nil
    }
    defer { sessionTeardowns.end(sessionId) }
    // A close ends a switch that waits for a prompt, and it waits for a switch
    // that runs. It then closes the Router session that the switch left.
    // The mark comes before the first suspension: from here no nested session links to this one.
    sessions[sessionId]?.isClosing = true
    sessions[sessionId]?.pendingSlot = nil
    await teardownGate?(sessionId)
    await CancellableWait.stop(endsAtCancel: stopsEndAtCancel) {
      await self.awaitSlotSwitch(of: sessionId)
    }
    guard let entry = sessions[sessionId], !entry.isClosed else {
      return nil
    }
    if isShutdown {
      await interruptOpenWork(of: sessionId, entry: entry)
    } else {
      await cancelOpenPrompts(of: entry)
      // A user close cancels the work of each nested session. The client sees `idle` with the
      // stop reason cancelled for each one that works, when its run ends below.
      await noteCancelledWork(of: entry.children)
    }
    // The agent runs stop first: the Router does not know the runs that
    // a `start agent` call started, thus the session sweep below cannot
    // cancel them, and a run that outlives the root session would send
    // its final message to a closed session.
    // A nested session borrows the surface, so only its owner stops the
    // runs of the surface.
    if entry.ownsSurface {
      // A user close ends the runs of the session: each is marked as ended (cancelled). A
      // shutdown of the process ends nothing for good: the runs stay restorable.
      let callers = isShutdown ? [] : [entry.session.id]
      let surface = entry.surface
      let rootID = entry.session.id
      await CancellableWait.stop(endsAtCancel: stopsEndAtCancel) {
        await surface.stopAgentRuns(cancellingCallers: callers)
        // The runner kept the `agents` tool of this root for its sub-agent starts
        // (``mountSession(_:composition:placement:history:)``). The tool holds the runner, so
        // the mount must end here, or the runner of a closed session stays alive.
        await surface.agents?.runner.unmountAgentsTool(fromSession: rootID)
      }
    }
    // The run of each nested session closed its Router session when the
    // runs stopped, so each nested session retires with its own nested
    // sessions, before the session that they are nested in closes.
    for childId in entry.children {
      await retireSession(childId, stopsEndAtCancel: stopsEndAtCancel)
    }
    // The session sweep: it cancels every background run, rejects every
    // pending elicitation, journals the terminal events, and finishes
    // every `streamSessionEvents()` subscription. `deinit` does not run
    // it, so the host must call `close()`.
    let session = entry.session
    let descendants = entry.descendants
    let didClose = await CancellableWait.stop(endsAtCancel: stopsEndAtCancel) {
      await session.close()
      for descendant in descendants {
        await descendant.close()
      }
    }
    if !isShutdown {
      await waitForPromptEnds(of: entry)
    }
    // The subscription of the session ended with the close, so the
    // projector sends each event of it, and then it stops. A close that
    // did not end leaves the subscription open, so the projector then
    // cancels its reader.
    await entry.projector.stop(after: didClose ? [session.id] : [])
    // Mark closed and finish the host-owned shell stream, then shut the
    // MCP servers down — after the sweep, never before, so the settling
    // runs still have their transports. The pool
    // stops the attached `SurfaceRefresher` first.
    markSessionClosed(sessionId)
    let workingDirectory = entry.workingDirectory
    await CancellableWait.stop(endsAtCancel: stopsEndAtCancel) {
      await self.releaseSessionLevel(cwd: workingDirectory)
    }
    if entry.ownsSurface {
      // The detach comes before the shutdown of the server pool: a disable after it reaches no
      // server of this session (card ^fty10wn). One stop holds the two, so a cancelled shutdown
      // keeps this order too.
      let surface = entry.surface
      let routerSessionID = entry.session.id
      let connections = mcpConnections
      await CancellableWait.stop(endsAtCancel: stopsEndAtCancel) {
        // The background connect stops first: it attaches servers to the session until it ends,
        // and it must not attach one after the detach.
        await surface.mcpConnect?.stop()
        await connections.detach(session: routerSessionID)
        await surface.shutdown()
      }
      // The entry of the closed session stays in the table, so it lets the tools, the endpoints
      // and the mount closes go: they hold the graph of each group. The agents mount stays, with
      // its stopped runs and registries.
      sessions[sessionId]?.surface = surface.closedCopy()
    }
    // The retained history goes to its file last, with each update that
    // came after the last prompt, so a new process resumes it whole.
    writeHistory(of: sessionId)
    // A closed root session leaves the table: a resume loads it from the store, and a second close
    // or a config option reads the store (``isClosedInStore(_:)``). A nested session leaves
    // with its retire (``retireSession(_:stopsEndAtCancel:)``).
    let finalHistory = sessions[sessionId]?.history
    if entry.parentSessionId == nil {
      sessions.removeValue(forKey: sessionId)
      connections.forget(sessionId)
      forgetRetiredSessions(of: sessionId)
    }
    return finalHistory
  }

  /// Follows the session level of the folder of a session that opens (card `^dbhyex5`): the
  /// settings store holds the level and watches its file, and the folder may have library
  /// watches. The close of the session calls ``releaseSessionLevel(cwd:)`` one time.
  ///
  /// A level that cannot be read is followed too, thus the release stays paired. The read error
  /// is logged; the session already read its settings at its build.
  ///
  /// - Parameter cwd: The working directory of the session.
  func followSessionLevel(cwd: URL) async {
    libraryWatches.open(folder: cwd)
    await followGate?(cwd)
    do {
      try await settingsStore.startWatching(cwd: cwd)
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "A session opened, and the settings store could not read the settings of its folder.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
    }
  }

  /// Ends the follow of the session level of the folder of a closed session: the one release of
  /// ``followSessionLevel(cwd:)``, in the settings store and in the library watches. Each counts
  /// the follows of the folder, so the last close of the folder ends its watches. Thus N opens and
  /// closes of sessions leave no watch of their folders.
  ///
  /// - Parameter cwd: The working directory of the closed session, in the spelling of its follow.
  func releaseSessionLevel(cwd: URL) async {
    await settingsStore.release(cwd: cwd)
    await libraryWatches.release(folder: cwd)
  }

  /// A close during open prompts cancels them as `session/cancel` would. With no compaction, the
  /// cancel ends each prompt whose mail is in the session before this call returns, so the prompts
  /// end before the agent runs stop.
  ///
  /// Router runs the signals of a session one at a time, and a compaction is a signal too. So the
  /// `cancelAll()` waits behind a compaction that runs, and only the close of the Router session
  /// cancels a compaction. This call then returns at once, and the close of the Router session
  /// ends the prompts (``waitForPromptEnds(of:)``, task ^yp31pgv).
  ///
  /// - Parameter entry: The session that closes.
  private func cancelOpenPrompts(of entry: ActiveSession) async {
    guard !entry.openPrompts.isEmpty else {
      return
    }
    for owner in entry.openPrompts {
      await owner.noteCancelRequested()
    }
    entry.projector.cancelSent(entry.session.cancelAll())
    // A cancelled wait for the sent outputs ends at the `signalDone` of a signal that comes after
    // the `cancelAll()`, or at once while the session compacts.
    let sentOutputs = Task { await entry.projector.handleSentOutputs() }
    sentOutputs.cancel()
    await sentOutputs.value
  }

  /// Waits for the end of each open prompt of a session whose Router session closed. So a client
  /// with a spinner learns before the close response that the prompts ended, with the
  /// `idle(cancelled)` terminator.
  ///
  /// - Parameter entry: The session that closes.
  private func waitForPromptEnds(of entry: ActiveSession) async {
    for owner in entry.openPrompts {
      await owner.waitForPromptEnd()
    }
  }

  /// The shutdown of the process interrupts the open work and does not cancel it. The open tool
  /// calls of the session and of the sessions nested in it pause
  /// (``pauseOpenToolCalls(of:)``), and each open prompt of the session is marked as
  /// interrupted (``PromptStateOwner/noteInterrupted()``). The prompt ends when the session
  /// closes below, with the stop reason `_interrupted` and no cancelled status for any call. The
  /// work is not cancelled, so the history holds no final status for it, and a resume restores
  /// it.
  ///
  /// - Parameters:
  ///   - sessionId: The session that closes.
  ///   - entry: The table entry of the session.
  private func interruptOpenWork(of sessionId: SessionId, entry: ActiveSession) async {
    await pauseOpenToolCalls(of: sessionId)
    for owner in entry.openPrompts {
      await owner.noteInterrupted()
    }
  }

  /// Records, for each session of `sessionIds` that works, and for the sessions nested in them,
  /// that a cancel stops that work: the close of a parent, or a `session/cancel` of the session
  /// or of a parent. The stop reason of the next `idle` of such a session is cancelled. A
  /// session that is idle gets no new `idle`. The end of a nested session does not wait for a
  /// parent that compacts (``SubagentAnnouncer/hurryEnd(of:)``).
  ///
  /// The cancel also marks each open prompt of these sessions
  /// (``PromptStateOwner/noteCancelRequested()``): a person can send a prompt to a nested
  /// session. The caller notes the work before it cancels anything, so a prompt of a nested
  /// session whose mail is not in its session yet sends none
  /// (``PromptStateOwner/sendUnlessCancelled(_:)``). Without the mark here, only the close of the
  /// nested session marked it, after the end of its run, and the closing session refused a mail
  /// that came before.
  ///
  /// - Parameter sessionIds: The sessions whose work the cancel stops.
  func noteCancelledWork(of sessionIds: [SessionId]) async {
    for sessionId in sessionIds {
      guard let nested = sessions[sessionId] else { continue }
      for owner in nested.openPrompts {
        await owner.noteCancelRequested()
      }
      nested.surface.agents?.announcer.hurryEnd(of: nested.session.id)
      await nested.stateLedger.workCancelled()
      await noteCancelledWork(of: nested.children)
    }
  }

  // MARK: - The disk removal

  /// The recording roots of every project in the project store of the
  /// home, resolved through the settings of each project
  /// (``RegisteredRecordingRoots/resolve(in:)``). A delete of a session no
  /// longer in the table searches these for the session's directory.
  ///
  /// A project store that cannot be read, or a project whose settings
  /// cannot be read, gives no root and one `warning` record with the type
  /// of the error. The delete then searches the other roots.
  ///
  /// - Returns: The resolved recording roots, one per registered project
  ///   whose settings can be read.
  private func candidateTranscriptRoots() async -> [URL] {
    let resolution = await RegisteredRecordingRoots.resolve(in: settingsStore)
    for failure in resolution.failures {
      switch failure {
      case .registryUnreadable(let error):
        Self.logCandidateRootFailure(
          "The project store cannot be read. The delete searches no registered project.",
          error: error)
      case .projectUnreadable(_, let error):
        Self.logCandidateRootFailure(
          "The settings of a registered project cannot be read. The delete does not search that project.",
          error: error)
      }
    }
    return resolution.roots
  }

  /// Writes one `warning` record about a recording root that a delete
  /// cannot search. The record holds the type of the error, and no path,
  /// because a path can hold content.
  ///
  /// - Parameters:
  ///   - message: The fixed message of the record.
  ///   - error: The error of the read.
  private static func logCandidateRootFailure(_ message: Logger.Message, error: any Error) {
    ACPAgentTelemetry.logger(.sessionLifecycle).warning(
      message, metadata: ACPAgentTelemetry.errorMetadata(error))
  }

  /// Removes the session's folder under each distinct root: the folder
  /// holds the whole record of the session, its `index.md` and its
  /// transcript, so no other file changes. A failed removal is logged and
  /// the walk continues, so a delete never fails partway and a shared root
  /// is swept once.
  ///
  /// - Parameters:
  ///   - ulidString: The session's canonical ULID string, the name of its
  ///     directory under a recording root.
  ///   - roots: The candidate recording roots to sweep.
  private func removeSessionTree(ulidString: String, from roots: [URL]) {
    var swept: Set<String> = []
    for root in roots where swept.insert(root.standardizedFileURL.path).inserted {
      removeSessionDirectory(ulidString: ulidString, under: root)
    }
  }

  /// Removes the folder of the large tool outputs of a deleted session, also when the session
  /// was not open. A removal that fails is logged with the id of the session and the type of the error, and
  /// with no path and no content of a file.
  ///
  /// - Parameter summary: The summary of the deleted session.
  private func removeToolOutputFolder(of summary: SessionSummary) {
    let folder = home.toolOutputDirectory(of: summary.workingDirectory, session: summary.id)
    guard FileManager.default.fileExists(atPath: folder.path) else { return }
    do {
      try FileManager.default.removeItem(at: folder)
    } catch {
      logSessionDeleteError(
        "The delete could not remove the tool output folder of a session.",
        ulidString: summary.id.ulidString, error: error)
    }
  }

  /// Removes `<root>/<ulidString>/` when it is present. An absent directory
  /// is silent success; a removal error is logged.
  ///
  /// - Parameters:
  ///   - ulidString: The session directory's name.
  ///   - root: The recording root the directory lives under.
  private func removeSessionDirectory(ulidString: String, under root: URL) {
    let directory = root.appendingPathComponent(ulidString, isDirectory: true)
    guard FileManager.default.fileExists(atPath: directory.path) else {
      return
    }
    do {
      try FileManager.default.removeItem(at: directory)
    } catch {
      logSessionDeleteError(
        "The delete could not remove the transcript directory of a session.",
        ulidString: ulidString, error: error)
    }
  }

  // MARK: - The snapshot timeline of a delete

  /// The sessions recorded under the candidate roots of a delete, read
  /// before the delete removes the folder of its session.
  private struct RecordedSessions {
    /// The record of each session that a root holds.
    let records: [SessionRecord]

    /// Whether each root could be read. When one could not, a session of
    /// any working directory can be missing from ``records``.
    let isComplete: Bool

    /// Whether a recorded session works in a folder whose key is
    /// `sessionKey`.
    ///
    /// - Parameter sessionKey: The key of a working directory.
    /// - Returns: `true` when a record has the key.
    func hasSession(withKey sessionKey: String) -> Bool {
      records.contains { AgentHome.projectKey(of: $0.workingDirectory) == sessionKey }
    }
  }

  /// Reads the sessions recorded under each distinct root. A root with no
  /// folder holds no session. A root that cannot be read gives one
  /// `warning` record with the type of the error, and makes the result
  /// incomplete.
  ///
  /// - Parameter roots: The candidate recording roots of the delete.
  /// - Returns: The records, and whether each root could be read.
  private static func recordedSessions(under roots: [URL]) -> RecordedSessions {
    var records: [SessionRecord] = []
    var isComplete = true
    var read: Set<String> = []
    for root in roots where read.insert(root.standardizedFileURL.path).inserted {
      guard FileManager.default.fileExists(atPath: root.path) else { continue }
      do {
        records += try RouterSessionDirectory.recordedSessions(in: root)
      } catch {
        isComplete = false
        logCandidateRootFailure(
          "The sessions of a recording root cannot be read. The delete keeps the snapshot timeline.",
          error: error)
      }
    }
    return RecordedSessions(records: records, isComplete: isComplete)
  }

  /// The snapshot key of a session: the key that the agent recorded for it
  /// (``SnapshotSessionKeys``), else the key of its working directory, from
  /// its table entry or from its record.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - workingDirectory: The working directory of its table entry, or
  ///     `nil` when the table has no entry.
  ///   - recorded: The recorded sessions, which can hold its record.
  /// - Returns: The key, or `nil` when the agent knows no working
  ///   directory of the session.
  private func snapshotKey(
    of sessionId: SessionId, workingDirectory: URL?, recorded: RecordedSessions
  ) -> String? {
    if let sessionKey = SnapshotSessionKeys.shared.sessionKey(of: sessionId.rawValue) {
      return sessionKey
    }
    let record = recorded.records.first { $0.sessionId.description == sessionId.rawValue }
    return (workingDirectory ?? record?.workingDirectory).map(AgentHome.projectKey(of:))
  }

  /// Whether a session other than the deleted one uses the timeline of
  /// `sessionKey`: an entry of the table, a recorded session of the same
  /// working directory, or a session of a root that could not be read.
  ///
  /// - Parameters:
  ///   - sessionKey: The key of the timeline.
  ///   - recorded: The recorded sessions with no record of the deleted
  ///     session.
  /// - Returns: `true` when the timeline must stay.
  private func timelineHasOtherSessions(_ sessionKey: String, recorded: RecordedSessions) -> Bool {
    let inTable = sessions.contains { sessionId, entry in
      snapshotKey(of: sessionId, workingDirectory: entry.workingDirectory, recorded: recorded)
        == sessionKey
    }
    return inTable || recorded.hasSession(withKey: sessionKey) || !recorded.isComplete
  }

  /// Removes the snapshot timeline of `sessionKey`, its shadow folder in
  /// the ``AgentHooks/snapshotStore``, when no other session uses it
  /// (``timelineHasOtherSessions(_:recorded:)``). Then the timeline stays,
  /// and one `notice` record names the key.
  ///
  /// The teardown of the session sent its `SessionEnd`, and `SnapshotHook`
  /// releases the key on that event. The hook gets the event on the queue
  /// of the dispatcher, thus the call drains the dispatcher first. Then the
  /// release is done before the remove.
  ///
  /// The delete never fails because of the timeline. When another owner
  /// has the key open, the timeline stays and one `notice` record names the
  /// key. Each other error gives one `error` record with the key and the
  /// error case. A key with no shadow folder is not an error.
  ///
  /// - Parameters:
  ///   - sessionKey: The session key of the timeline: the key of the
  ///     working directory of the deleted session.
  ///   - recorded: The recorded sessions with no record of the deleted
  ///     session.
  private func removeSnapshotTimeline(of sessionKey: String, recorded: RecordedSessions) async {
    guard !timelineHasOtherSessions(sessionKey, recorded: recorded) else {
      ACPAgentTelemetry.logger(.sessionLifecycle).notice(
        "Another session of the working directory is left. The delete keeps its snapshot timeline.",
        metadata: ACPAgentTelemetry.snapshotKeyMetadata(sessionKey))
      return
    }
    await hooks.dispatcher.drain()
    do {
      try await hooks.snapshotStore.remove(sessionKey: sessionKey)
    } catch SnapshotError.sessionKeyOpen {
      ACPAgentTelemetry.logger(.sessionLifecycle).notice(
        "Another owner has the session key open. The delete keeps its snapshot timeline.",
        metadata: ACPAgentTelemetry.snapshotKeyMetadata(sessionKey))
    } catch {
      ACPAgentTelemetry.logger(.sessionLifecycle).error(
        "The delete could not remove the snapshot timeline of a session key.",
        metadata: ACPAgentTelemetry.snapshotKeyMetadata(sessionKey, error: error))
    }
  }

  /// Writes one `error` record for a removal that failed during a delete.
  /// The metadata holds the session id and the error type, from
  /// `ACPAgentTelemetry.errorMetadata(_:sessionId:)`. The message is a
  /// fixed text that tells which removal failed.
  ///
  /// - Parameters:
  ///   - message: The fixed text that tells which removal failed.
  ///   - ulidString: The canonical ULID string of the deleted session.
  ///   - error: The error that the removal threw.
  private func logSessionDeleteError(
    _ message: Logger.Message, ulidString: String, error: any Error
  ) {
    ACPAgentTelemetry.logger(.sessionLifecycle).error(
      message,
      metadata: ACPAgentTelemetry.errorMetadata(
        error, sessionId: SessionId(rawValue: ulidString)))
  }
}
