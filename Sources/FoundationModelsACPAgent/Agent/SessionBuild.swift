import Foundation
import FoundationModelsACP
import FoundationModelsRouter

/// What the one build of a session reads
/// (``RoutedACPAgent/registerSession(_:sessionId:parent:build:events:)``): the parts
/// of the entry that the caller decides.
///
/// A root session takes the parts from its composition and its placement. A
/// nested session takes the parts of the mounted surface from its parent entry
/// (``init(borrowingFrom:)``). It owns the rest. See ``ActiveSession`` for the
/// list.
struct SessionBuild {
  /// The merged per-cwd configuration.
  let configuration: AgentConfiguration

  /// The assembled instructions text.
  let instructions: String

  /// The agent sections of the instructions
  /// (``ActiveSession/agentInstructionSections``).
  let agentInstructionSections: [String]

  /// The session working directory.
  let workingDirectory: URL

  /// The additional confinement roots, in wire order.
  let additionalRoots: [URL]

  /// The MCP servers of the client of the session, in wire order.
  let clientMCPServers: [FoundationModelsACP.MCPServer]

  /// The recording root of the session.
  let transcriptRoot: URL

  /// The mounted tool surface.
  let surface: SessionSurface

  /// The slash-command registry.
  let commands: CommandRegistry

  /// The model slot of the Router session.
  let selectedSlot: ModelSlot

  /// The config-option state that the client saw last.
  let announcedConfigOptions: [SessionConfigOption]

  /// The agent select of the session, or `nil` for none.
  let agentOption: ConfigOptions.AgentOption?

  /// The user presence of the session.
  let userPresence: UserPresence

  /// Whether the session is replay-only.
  let isReplayOnly: Bool

  /// The history that the retained history of the session starts from.
  let history: SessionMergeEngine

  /// The join table of the projector of the session.
  let runCallJoins: RunCallJoinTable

  /// The methods that the client can use on the session.
  let capabilities: SessionCapabilitySet

  /// The context of the builtin commands of the session, or `nil` for a nested session. The
  /// registration binds it before the session is in the table
  /// (``RoutedACPAgent/registerSession(_:sessionId:parent:build:events:)``).
  let builtinContext: BuiltinCommandContext?

  /// The build of a root session. Its parts come from the composition, the
  /// placement and the command registry that the mount made.
  ///
  /// - Parameters:
  ///   - composition: What the composition pipeline built for the session.
  ///   - placement: Where the session works, and its user presence.
  ///   - commands: The command registry of the session.
  ///   - builtinContext: The context of the builtin commands of the session.
  ///   - selectedSlot: The model slot of the Router session.
  ///   - announcedConfigOptions: The config-option list of the first
  ///     announcement.
  ///   - history: The history that the retained history starts from.
  init(
    composition: SessionComposition,
    placement: SessionPlacement,
    commands: CommandRegistry,
    builtinContext: BuiltinCommandContext,
    selectedSlot: ModelSlot,
    announcedConfigOptions: [SessionConfigOption],
    history: SessionMergeEngine
  ) {
    configuration = composition.configuration
    instructions = composition.instructions
    agentInstructionSections = composition.agentInstructionSections
    workingDirectory = placement.workingDirectory
    additionalRoots = placement.additionalRoots
    clientMCPServers = placement.clientMCPServers
    transcriptRoot = composition.transcriptRoot
    surface = composition.surface
    self.commands = commands
    self.builtinContext = builtinContext
    self.selectedSlot = selectedSlot
    self.announcedConfigOptions = announcedConfigOptions
    agentOption = composition.agent?.option
    userPresence = placement.userPresence
    isReplayOnly = composition.isReplayOnly
    self.history = history
    runCallJoins = composition.surface.runCallJoins
    capabilities = .all
  }

  /// The build of a nested session. It borrows the parts of the mounted
  /// surface from its parent. It starts with the history it is given, and a
  /// join table of its own. The nested session has its own join table. The stop of
  /// its projector closes that table. The close must not seal the runs that
  /// the parent waits for. The tool call ids of the nested session and of its
  /// parent never meet. Each session has its own table. The two tables share
  /// the holds on the final status of the `agents` calls
  /// (``AgentCallHolds``) and the projector of the messages between a caller and a child
  /// (``SubagentMessageProjector``). The runs of the whole surface are held in one
  /// place.
  ///
  /// - Parameters:
  ///   - parent: The entry of the parent session.
  ///   - history: The history that the retained history of the nested session
  ///     starts from. A session that starts new has none. A session that a
  ///     resume restores has the history of its file.
  init(borrowingFrom parent: ActiveSession, history: SessionMergeEngine = TerminalOutputFiles.engine()) {
    configuration = parent.configuration
    instructions = parent.instructions
    // The instructions of a sub-agent run are its own preamble and agent
    // body, not the assembly of the parent. So it has no agent section.
    agentInstructionSections = []
    workingDirectory = parent.workingDirectory
    additionalRoots = parent.additionalRoots
    clientMCPServers = parent.clientMCPServers
    transcriptRoot = parent.transcriptRoot
    surface = parent.surface
    commands = parent.commands
    selectedSlot = parent.selectedSlot
    announcedConfigOptions = parent.announcedConfigOptions
    agentOption = parent.agentOption
    userPresence = parent.userPresence
    isReplayOnly = parent.isReplayOnly
    self.history = history
    runCallJoins = RunCallJoinTable(
      holds: parent.surface.runCallJoins.holds, messages: parent.surface.runCallJoins.messages)
    capabilities = SessionCapabilitySet(advertised: SubagentAnnouncer.childCapabilities)
    builtinContext = nil
  }
}

extension RoutedACPAgent {
  /// Makes a new stream of the sessions that the agent registers in ``sessions``. Each call gives
  /// a new stream of its own. The stream gives the id of each session after its entry is in the
  /// table and in the ``ActiveSession/children`` of its parent. It gives each registration after
  /// this call, and it ends when the agent goes away. A caller that subscribes and then reads the
  /// table misses no registration. The unit tests read it: they wait until a nested session is in
  /// the table, with no poll.
  ///
  /// - Returns: The stream of the registrations after this call.
  nonisolated func registrations() -> AsyncStream<SessionId> {
    registrationFeed.subscribe()
  }

  /// The gate that holds the updates of a nested session until the announcer opens it.
  ///
  /// The agents tool starts a nested session, so its surface has an announcer. A surface with
  /// none is an unexpected state. The session then gets a gate that discards each update.
  /// The surprise is recorded here, in the debug build and in the log of a release build.
  ///
  /// - Parameters:
  ///   - session: The Router session.
  ///   - sessionId: The ACP session id of `session`.
  ///   - parent: The session that `session` is nested in.
  ///   - build: The parts that the entry takes from the caller.
  /// - Returns: The gate of the announcer, or a gate that discards every update.
  private func nestedAnnouncementGate(
    for session: any RoutedSession, sessionId: SessionId, parent: SessionId, build: SessionBuild
  ) -> SessionAnnouncementGate {
    guard let announcer = build.surface.agents?.announcer else {
      assertionFailure("a nested session has no announcer")
      ACPAgentTelemetry.logger(.sessionLifecycle).error(
        "A nested session has no announcer; the gate discards every update of the session.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId, parent: parent))
      return .discarded(owner: "\(session.id)")
    }
    return announcer.gate(for: session.id)
  }

  /// The one build of a session, for a root session and for a nested
  /// sub-agent session. It makes the state ledger, the projector with its
  /// elicitation relay, the history sink, and the entry of the table. The
  /// projector has its subscription to `session` before anything can mail the session, and it
  /// reads the events after the session has its link and its entry.
  ///
  /// A root session has no parent (`parent` is `nil`), and its gate is open
  /// (``SessionAnnouncementGate``). A session with a parent is linked in the
  /// ``sessionTree``. It takes the owner of its parent
  /// (``ConnectionTable/owner(of:)``). It takes its gate from the announcer
  /// (``SubagentAnnouncer/gate(for:)``): the gate is closed until the
  /// announcement went out. The parts that a nested session borrows or owns
  /// are in ``ActiveSession``.
  ///
  /// Some steps belong to the mounted surface of a root session only. These
  /// steps are the record of the placement, the bind of the shell identity,
  /// and the command registry. They are also the publication of the
  /// commands, the terminal projection and the status of the MCP servers.
  /// They stay with
  /// ``activateSession(_:composition:placement:history:)``.
  /// A nested session borrows their results from its parent. Else it would
  /// do them a second time on the same surface.
  ///
  /// - Parameters:
  ///   - session: The Router session.
  ///   - sessionId: The ACP session id: the ULID of `session`.
  ///   - parent: The session that this session is nested in, or `nil`.
  ///   - build: The parts that the entry takes from the caller.
  ///   - events: The outputs that the projector reads in place of a new
  ///     subscription to `session`, or `nil` to subscribe. The announcer
  ///     keeps the outputs of a run from its first event
  ///     (``SubagentAnnouncer/observe(_:output:)``). So the projector of a
  ///     child misses no event that the run sent before the registration.
  /// - Throws: ``RequestError/agentShutDown(operation:)`` when the shutdown of the agent began
  ///   (``isShuttingDown``); the check and the entry have no suspension between them, so a session
  ///   that registers is always in the table when the shutdown marks the open sessions
  ///   (``interruptOpenSessions()``). `RequestError.unknownSession` when `parent` is not in the
  ///   table, and ``SessionTreeError`` when the link is refused. A refused
  ///   build stops its projector and leaves no entry and no link.
  func registerSession(
    _ session: any RoutedSession, sessionId: SessionId, parent: SessionId?, build: SessionBuild,
    events: AsyncStream<SessionOutput>? = nil
  ) async throws {
    // The gate is the one object that the announcer opens, and it exists
    // before the first suspension. So an announcement that goes out at any
    // time before, during or after this registration opens this gate.
    // A root session is known from its response, so its gate is open.
    let announcement: SessionAnnouncementGate
    if let parent {
      announcement = nestedAnnouncementGate(
        for: session, sessionId: sessionId, parent: parent, build: build)
    } else {
      announcement = SessionAnnouncementGate(isOpen: true)
    }
    let send = historySink(for: sessionId, gate: announcement)
    let stateLedger = SessionStateLedger(
      send: send, announce: unrecordedSink(for: sessionId, gate: announcement))
    if let parent {
      await stateLedger.observeActivity { [weak self] isActive, version in
        await self?.sessions[parent]?.stateLedger.subagentActivity(
          sessionId, isActive: isActive, version: version)
      }
    }
    let shellOutput = build.surface.shellOutput
    let table = connections
    let projector = SessionProjector(
      sessionId: sessionId,
      parentSessionId: parent,
      modelName: ConfigOptions.handle(for: build.selectedSlot, of: residentProfile).chosen
        .stringValue,
      send: send,
      shellSnapshot: { commandID in shellOutput?.snapshot(for: commandID) },
      relay: ElicitationRelay(
        sessionId: sessionId, parentSessionId: parent, stateLedger: stateLedger,
        announcement: announcement,
        claims: elicitationClaims,
        resumeHold: { table.route(forSession: sessionId)?.hold },
        outboundPath: { table.path(forSession: sessionId) }),
      runCallJoins: build.runCallJoins,
      stateLedger: stateLedger,
      liftMailDeliveryPause: { [weak self] in await self?.liftMailDeliveryPause(of: sessionId) },
      mailTurnEnded: { [weak self] in await self?.turnEnded(sessionId) },
      recordDelivery: { [weak self] in await self?.recordInHistory($0, of: sessionId) },
      entryRecorded: { [weak self] in await self?.writeHistory(of: sessionId, indexesSearch: false) },
      contextBreakdown: { [weak self] in await self?.contextBreakdown(of: sessionId) },
      contextFit: { [weak self] in await self?.contextFit(of: sessionId) })
    // The subscription comes before the entry, so no event of the session is lost. The projector
    // reads it only after the link and the entry. An update from before the link has no
    // connection, and it would go to no client.
    let outputs: AsyncStream<SessionOutput>
    if let events {
      outputs = events
    } else {
      outputs = await session.streamSessionEvents()
    }
    // The session follows the settings of its folder until its close
    // (``releaseSessionLevel(cwd:)``), and its folder may have library watches. The follow
    // comes before the entry: a close that finds the entry then always finds the follow to
    // release. A follow after the entry waited while a close could run, and that close
    // released nothing, so the folder stayed watched (card ^qytf60q).
    await followSessionLevel(cwd: build.workingDirectory)
    // No `await` stands between the link and the entry, so the parent
    // cannot leave the table between them.
    do {
      try requireRunning(for: Self.registrationOperation)
      try linkNested(sessionId, under: parent)
    } catch {
      await releaseSessionLevel(cwd: build.workingDirectory)
      await projector.stop()
      throw error
    }
    // The builtins have their session and projector before the entry is in the table: a client
    // that knows the id can send a command as soon as the entry is there.
    build.builtinContext?.bind(
      BuiltinCommandContext.Binding(
        session: session, sessionId: sessionId, transcriptDirectory: session.recordingDirectory,
        projector: projector, registry: build.commands))
    sessions[sessionId] = ActiveSession(
      session: session,
      configuration: build.configuration,
      instructions: build.instructions,
      agentInstructionSections: build.agentInstructionSections,
      workingDirectory: build.workingDirectory,
      additionalRoots: build.additionalRoots,
      clientMCPServers: build.clientMCPServers,
      transcriptDirectory: session.recordingDirectory,
      transcriptRoot: build.transcriptRoot,
      surface: build.surface,
      commands: build.commands,
      selectedSlot: build.selectedSlot,
      announcedConfigOptions: build.announcedConfigOptions,
      agentOption: build.agentOption,
      userPresence: build.userPresence,
      stateLedger: stateLedger,
      projector: projector,
      parentSessionId: parent,
      announcement: announcement,
      capabilities: build.capabilities,
      isReplayOnly: build.isReplayOnly,
      retainedHistory: RetainedHistory(build.history))
    sessions[sessionId]?.builtinContext = build.builtinContext
    if let parent {
      sessions[parent]?.children.append(sessionId)
    }
    registrationFeed.publish([sessionId])
    recordActiveSessions()
    // A disable of an MCP server reaches the servers of the surface that the session owns
    // (card ^fty10wn); a nested session borrows the surface of its parent. A server that still
    // connects is attached too, so a person can turn it off while the prompt waits for it. The
    // attached servers follow the background connect: a server that fails leaves them.
    if parent == nil {
      let connections = mcpConnections
      let routerSessionId = session.id
      connections.attach(build.surface.mcpServers, to: routerSessionId)
      build.surface.mcpConnect?.follow { servers in
        connections.attach(servers, to: routerSessionId)
      }
    }
    await projector.attach(
      outputs, from: SessionProjector.Source(id: session.id, session: session))
    // A new entry can unblock an announcement that waited for it.
    build.surface.agents?.announcer.retryBlocked()
  }

  /// Records the parent link of a session in the ``sessionTree``. The
  /// session then has the owner of its parent (``ConnectionTable/owner(of:)``).
  /// A root session records nothing.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - parent: The session that it is nested in, or `nil`.
  /// - Throws: `RequestError.unknownSession` when `parent` is not in the
  ///   table, `RequestError.closedSession` when `parent` is closed or its teardown started
  ///   (``ActiveSession/isClosing``), and ``SessionTreeError`` when the tree refuses the link.
  ///   The teardown of a parent reads its children one time and retires only them, so a child
  ///   linked after the start of the teardown would stay open with no close that ends it.
  private func linkNested(_ sessionId: SessionId, under parent: SessionId?) throws {
    guard let parent else {
      return
    }
    guard let parentEntry = sessions[parent] else {
      throw RequestError.unknownSession(id: parent)
    }
    guard !parentEntry.isClosed, !parentEntry.isClosing else {
      throw RequestError.closedSession(id: parent)
    }
    try sessionTree.link(sessionId, toParent: parent)
  }

  /// Registers the Router session of a sub-agent as a session nested in
  /// `parent`. The ACP id of the nested session is the ULID of its Router
  /// session, as for a root session. No table maps one id to another.
  ///
  /// The build is the one of a root session
  /// (``registerSession(_:sessionId:parent:build:events:)``), with the surface of
  /// the parent borrowed. The gate of the nested session starts closed. So
  /// nothing leaves for it before its announcement, unless the announcement went
  /// out already.
  ///
  /// - Parameters:
  ///   - session: The Router session of the sub-agent.
  ///   - parent: The session that started the sub-agent: a root session,
  ///     or a nested session that is in the table.
  ///   - events: The outputs that the projector reads, or `nil` to
  ///     subscribe to `session` (``registerSession(_:sessionId:parent:build:events:)``).
  ///   - history: The history that the retained history of the nested session
  ///     starts from. It is empty for a new run.
  /// - Returns: The ACP session id of the nested session.
  /// - Throws: Whatever ``registerSession(_:sessionId:parent:build:events:)``
  ///   throws. When the call throws, the agent does not own `session`: the
  ///   caller closes it (`RoutedSession.close()`), or its inbox watch and its
  ///   other work stay on the one folder watcher of the process.
  @discardableResult
  func registerNestedSession(
    _ session: any RoutedSession, parent: SessionId, events: AsyncStream<SessionOutput>? = nil,
    history: SessionMergeEngine = TerminalOutputFiles.engine()
  ) async throws -> SessionId {
    guard let parentEntry = sessions[parent] else {
      throw RequestError.unknownSession(id: parent)
    }
    let sessionId = SessionId(rawValue: session.id.description)
    // The key goes in before the registration, so the `snapshots` tool of the child reads it
    // before the first submission of the child.
    SnapshotSessionKeys.shared.record(
      snapshotKey(ofNestedIn: parent, entry: parentEntry), for: sessionId)
    do {
      try await registerSession(
        session, sessionId: sessionId, parent: parent,
        build: SessionBuild(borrowingFrom: parentEntry, history: history),
        events: events)
    } catch {
      SnapshotSessionKeys.shared.forget(sessionId)
      throw error
    }
    return sessionId
  }

  /// The snapshot key of a session nested in `parent`: the key of its parent, so a child shares
  /// the one timeline of its folder with its root. The Router gives the hooks of the child the
  /// same key. A parent with no recorded key gives the key of its working directory, which is
  /// the key that the hooks of a root session have.
  ///
  /// - Parameters:
  ///   - parent: The parent session.
  ///   - entry: The entry of the parent in the table.
  /// - Returns: The snapshot key of the child.
  private func snapshotKey(ofNestedIn parent: SessionId, entry: ActiveSession) -> String {
    SnapshotSessionKeys.shared.sessionKey(of: parent.rawValue)
      ?? AgentHome.projectKey(of: entry.workingDirectory)
  }

  /// Retires a nested session. It tears the session down with the sessions
  /// nested in it (``tearDownSession(_:entry:)``). It also removes its entry,
  /// its link and its owner. A host calls it when the run of the sub-agent
  /// closed its Router session. A session that is not nested is left as it
  /// is. A session that the table does not hold is left as it is too. A root
  /// session stays in the table, closed and resumable.
  ///
  /// - Parameters:
  ///   - sessionId: The nested session.
  ///   - stopsEndAtCancel: `true` in the shutdown of the process: a cancel then ends the wait
  ///     for each stop of the teardown.
  func retireSession(_ sessionId: SessionId, stopsEndAtCancel: Bool = false) async {
    guard let parent = sessions[sessionId]?.parentSessionId else {
      return
    }
    await tearDownSession(sessionId, stopsEndAtCancel: stopsEndAtCancel)
    // The child sent its last updates, so the list of the parent can drop it.
    await sessions[parent]?.stateLedger.subagentRetired(sessionId)
    // The session stays readable by its id while its root lives: its snapshot key stays, and the
    // table of the retired sessions names its root. Both go when the root leaves the table.
    retiredNestedSessions[sessionId] = sessionTree.ancestors(of: sessionId).first ?? parent
    sessionTree.remove(sessionId)
    sessions[parent]?.children.removeAll { $0 == sessionId }
    sessions.removeValue(forKey: sessionId)
    recordActiveSessions()
  }
}
