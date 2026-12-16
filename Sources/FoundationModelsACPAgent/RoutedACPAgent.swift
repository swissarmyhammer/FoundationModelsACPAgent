import ACPImport
import FolderWatch
import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsAgents
import protocol FoundationModelsDecision.DecisionModel
import FoundationModelsExtras
import FoundationModelsSkills
import FoundationModelsHooks
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRouter
import FoundationModelsRules
import Logging
import Marketplace
import Synchronization

/// The composed ACP agent over the Router runtime.
///
/// This is the wire package's `Agent` conformance. Each ACP noun names its
/// peer in the Router stack, and a noun with no peer is off, honestly. The
/// runtime stays wire-free: `RoutedSession` is Router's session surface, and
/// this type translates between it and the protocol.
///
/// The handshake lives in `Agent/Initialization.swift`: the
/// implementation identity, the protocol version negotiation, the advertised
/// capabilities, and the reading of the client's capabilities.
///
/// There is no authentication surface: a local on-device agent has
/// nothing to authenticate. The `initialize`
/// response omits `authMethods` and `capabilities.auth`, so `auth/login` and
/// `auth/logout` keep the wire package's default: `-32601`, the method is not
/// available on this agent. The agent never raises `-32000`.
///
/// One agent serves each client connection (ACPA-5, D120), as a listener
/// with a connection table (``connections``): ``bind(connection:)`` gives
/// each connection its own ``RoutedACPConnection``, which names the
/// connection on each call. The `Agent` methods of the agent itself serve
/// the ``ConnectionId/direct`` caller: a test or an in-process host with no
/// wire.
///
/// `session/new` lives in `Agent/SessionSetup.swift`: the
/// per-cwd composition pipeline and the actor-held session table. Each
/// remaining session handler lives beside it in its own `Agent/` file, and
/// the file comments below name where.
public actor RoutedACPAgent: Agent {
  /// The frontend-supplied dotfolder name. It roots the
  /// configuration stack and the transcript directory. It never goes on
  /// the wire, because it is the private choice of the user:
  /// `initialize` reports ``implementation`` instead.
  public let name: DotfolderName

  /// The resident profile, resolved at construction and held strongly
  /// for the life of the agent.
  ///
  /// Every `RoutedModel` holds its owning profile weakly, and each
  /// public `makeSession` traps once the profile is released; only the
  /// vended session retains it. This reference keeps the resident
  /// models alive between sessions.
  public nonisolated let residentProfile: LanguageModelProfile

  /// The transcript search index of the sessions of this server (D207 (b), Q66), over
  /// ``AgentHome/serverSessionSearchDirectory``. It embeds with the `embedding` slot of
  /// ``residentProfile``, and keeps its catalog in that folder, so the agent starts from the
  /// stored catalog. ``transcriptSearchUpdates`` keeps it current, and ``shutdown()`` waits for
  /// its saves.
  nonisolated let transcriptSearchIndex: TranscriptSearchIndex

  /// The updates of ``transcriptSearchIndex`` (^en1kt61): the history of each write, each
  /// change of the session directory, each delete, and the reconcile at launch. They run off
  /// the turn.
  nonisolated let transcriptSearchUpdates: TranscriptSearchUpdates

  /// The share calls of the host (D208), or `nil` for a host with no share. With calls, the
  /// `sessions` tool of each session gets a ``HostSessionSharer`` over them
  /// (``CatalogContext/sessionSharer``).
  nonisolated let sessionShareHost: SessionShareHost?

  /// The importer of the sessions of other agents (D209), over the index of the external
  /// sessions of the import roots of the host (D212). The `sessions` tool of each session gets
  /// it as the host of the external sessions (``CatalogContext/externalSessionHost``). A source
  /// agent with no root is in the `unreadableSources` of each page of the external sessions.
  nonisolated let sessionImporter: AgentSessionImporter

  /// The host of the external sessions of the import roots (D212): the host that the `sessions`
  /// tool of each session gets. A host app, or the real-disk test of the index in the
  /// IntegrationTests package, reads the index through it.
  public nonisolated var externalSessionHost: any ExternalSessionHost { sessionImporter }

  /// Replaces all the import roots of the host (D209). The index of the external sessions
  /// starts a build of each new root, with no restart of the agent: a sandboxed app calls it
  /// when the user gives the access to `~/.claude` or `~/.codex` after the launch. A root that
  /// is gone loses its entries and its index file (D212).
  ///
  /// - Parameter roots: The folder of each source agent whose sessions the host can read now.
  ///   A source agent with no folder, or whose folder has a folder that the process has no
  ///   access to (`EPERM` or `EACCES`), is in the `unreadableSources` of
  ///   the `externalSessions` query. A continue of a session of a source agent with no folder
  ///   gives `ExternalSessionError.sourceUnreadable`. With no folder, the `indexState` is not
  ///   complete.
  public nonisolated func setImportRoots(_ roots: [ImportSourceAgent: URL]) async {
    await sessionImporter.replaceRoots(roots)
  }

  /// The sessions that `session/delete` removed, for the sessions part of the content catalog
  /// (``SessionContentCatalog/changes()``).
  nonisolated let contentRemovalFeed = SubscriberFeed<ULID>()

  /// The source of the boards that the host gave (``useBoardContentSource(_:)``).
  nonisolated let boardContentSource = BoardContentSourceHolder()

  /// The watches of the library domains that the host read, for the library part of the
  /// content catalog (``LibraryContentCatalog``). They watch through the dotfolder watch service
  /// over the folder watcher of the host.
  nonisolated let libraryWatches: LibraryWatches

  /// The subscribers of the turn ends of the sessions of this server (``turnEnds()``).
  nonisolated let turnEndFeed = SubscriberFeed<SessionId>()

  /// The subscribers of the registrations of the sessions in ``sessions`` (``registrations()``).
  nonisolated let registrationFeed = SubscriberFeed<SessionId>()

  /// The session directory of the router that resolved
  /// ``residentProfile`` (`Router.sessionDirectory`). Each session that
  /// the profile vends or restores registers in it, so the agent changes
  /// the record of a session through it: the additional directories at
  /// each mount. Router gives each new root session its default name when
  /// it registers the session. Router writes each
  /// change to the `index.md` of the session folder.
  nonisolated let sessionDirectory: RouterSessionDirectory

  /// The one scheduler of the process (card ^6vsef6f), or `nil` when this Mac
  /// has no machine id. The init starts it after the directory has its
  /// launcher, and ``shutdown()`` stops it first.
  nonisolated let processSchedules: ProcessSchedules?

  /// The function that records that a client opened a session
  /// (``recordUse(of:)``). By default it calls `markUsed(_:)` of
  /// ``sessionDirectory``.
  var sessionUseRecorder: SessionUseRecorder

  /// The recording roots that this agent composed a session under. The session directory reads
  /// them with the roots of the project store (``recordingRootsOfTheDirectory()``), so it finds
  /// the recorded nested sessions of a session that it restores.
  nonisolated let knownRecordingRoots = KnownRecordingRoots()

  /// The connection table (ACPA-5, D120): one row for each bound
  /// connection and one for ``ConnectionId/direct``, with the client
  /// capabilities of the `initialize` of each, and the owner
  /// and the starter of each session (D11, D120 c).
  ///
  /// The order rule reads it: a `session/*` request of a connection whose
  /// row has no capabilities came before the `initialize` of that
  /// connection, and is refused.
  nonisolated let connections = ConnectionTable()

  /// The one folder watcher of the host (decision of the user, 2026-12-07): each part that
  /// watches folders gets it, and each registry that watches a dotfolder stack (the rules, the
  /// schedules, and the skills and the agents of each session) gets the dotfolder watch service
  /// over it (``HostDotfolderWatch/service(over:)``). It is ``HostFolderWatcher/shared`` by
  /// default, one for the process, so each agent of the process shares one FSEvents stream. A
  /// test gives a watcher over fake folder events.
  nonisolated let hostFolderWatcher: FolderWatcher?

  /// The `doctor` component of the folder watches of this agent: it names each watch that could
  /// not start when the agent started, and its folder. A host adds it to its doctor report.
  public nonisolated let folderWatchDoctor: FolderWatchDoctor

  /// The parent links of the sessions: a root session has none, and a
  /// nested sub-agent session has one (``SessionTree``). It is the tree
  /// of ``connections``: the table reads the same links for the owner.
  nonisolated var sessionTree: SessionTree { connections.tree }

  /// The questions that the relays of child sessions hold. The relay of an ancestor session
  /// drops the relayed copy of such a question, so the client gets one request
  /// (``ElicitationClaims``).
  nonisolated let elicitationClaims = ElicitationClaims()

  /// The tool mode that the host selected (ACPA-19b, D128 (d)). Each
  /// session composes its tools in this mode (``CatalogContext/toolMode``),
  /// and the `initialize` result gives it in `_meta.sah.mode`. In
  /// ``FoundationModelsExtras/ToolMode/sandboxed`` no session gets a tool
  /// that starts a child process.
  public nonisolated let toolMode: ToolMode

  /// The URL of the download page of OpenTestudo that the host gave, or
  /// `nil` for none (ACPA-19c, D128 (i)). In
  /// ``FoundationModelsExtras/ToolMode/sandboxed`` the instructions of each
  /// session tell the user that work that needs a child process needs
  /// OpenTestudo, and give this URL (``OpenTestudoInstructions``).
  public nonisolated let openTestudoDownloadURL: URL?

  /// The name of the agent that the host gave, for example `Testudo`, or
  /// `nil` for none. The instructions of each session tell the model this
  /// name (``AgentNameInstructions``), so that it answers "what is your
  /// name". It is not the dotfolder name (``name``).
  public nonisolated let agentName: String?

  /// The probe that tells if the process is sandboxed. The init checks
  /// ``toolMode`` against it, and each session gives it to the Multitool
  /// builder (``CatalogContext/sandboxProbe``).
  nonisolated let sandboxProbe: SandboxProbe

  /// The source of the conflict versions of the agent registry of each
  /// session (``CatalogContext/agentConflictVersions``) and of the scheduler
  /// of the process (``ProcessSchedules``).
  nonisolated let agentConflictVersions: any AgentConflictVersionSource

  /// The client capabilities of the `initialize` of one connection.
  ///
  /// - Parameter id: The id of the connection.
  /// - Returns: The capabilities, or `nil` before the first `initialize` of
  ///   the connection.
  public nonisolated func clientCapabilities(of id: ConnectionId) -> NegotiatedClientCapabilities? {
    connections.clientCapabilities(of: id)
  }

  /// The settings folders of the agent (ACPA-16, D98): ``name``, the
  /// ``AgentHome`` of the host, and ``environment``. Each stack of each
  /// session comes from them: the configuration stack of each
  /// ``makeConfigurationLoader(workingDirectory:)`` and the skills and
  /// agents stacks of each ``CatalogContext``.
  nonisolated let settingsFolders: SettingsFolders

  /// The environment of the host. The per-session dotfolder stacks read
  /// their defaults layer from it. Each session composition gives it to its
  /// ``CatalogContext``, so the session tools read the values that the
  /// host gave (``CatalogContext/environment``).
  nonisolated let environment: [String: String]

  /// The home of the host (task ^98a44n7): each folder outside the project
  /// that the agent and its sessions read or write comes from it, through
  /// ``settingsFolders``.
  public nonisolated var home: AgentHome {
    settingsFolders.home
  }

  /// The store that gives the value of each secret reference
  /// `keychain:<name>` of the configuration (ACPA-18, D101).
  ///
  /// The host gives it, or the initializer sets the login Keychain under
  /// the service ``name``. The configuration load reads the references
  /// through it.
  nonisolated let secretStore: any SecretStore

  /// The settings of the agent in memory (ACPA-17, D100(f)): one settings
  /// object for each level, over ``settingsFolders`` and ``secretStore``.
  /// The session start paths read the merged settings of their `cwd` from
  /// it, and not from a fresh load of the files.
  nonisolated let settingsStore: SettingsStore

  /// The reader that each session of the agent gives its tools, to read the transcript of a session
  /// (``RecordedSessionTranscriptReader``).
  /// It searches the recording roots of the registered projects of ``settingsStore`` and the roots
  /// of the sessions that the agent composed (``knownRecordingRoots``).
  /// Every session that the agent makes or restores gets this one reader.
  ///
  /// **Risk.** Every tool of every session can read every transcript that the reader reaches, MCP
  /// tools included. A transcript can hold a secret. There is no setting that turns the reader off,
  /// and the agent redacts nothing. See ``RecordedSessionTranscriptReader`` for the whole text.
  nonisolated let transcriptReader: RecordedSessionTranscriptReader

  /// The one `settings` endpoint of the agent over ``settingsStore``
  /// (EXTRAS-9 rule 9): the initializer makes it next to the store, and
  /// each session composition gives this same instance to the group
  /// `settings` of its registry (``CatalogContext/settingsEndpoint``). Thus the
  /// schema is built one time for the agent, and each session gives one cursor
  /// sequence.
  nonisolated let settingsEndpoint: SettingsGraph

  /// The one `models` endpoint of the agent (``ModelsGraph``): the model of
  /// each slot, its choices, and their storage, over ``settingsStore``. The
  /// initializer makes it after the profile resolves, with the profile of
  /// this launch and the model that runs in each slot. Each session gives
  /// it through the group `profiles` of its registry (``CatalogContext/modelsEndpoint``).
  public nonisolated let modelsEndpoint: ModelsGraph

  /// The one MCP server registry of the agent (Multitool `MCPServerRegistry`):
  /// it adds, edits, removes and turns on or off one server of `tools.mcp`
  /// at the USER level at a time. Its storage is the settings store
  /// (``SettingsMCPServerStorage``), and its secrets go to ``secretStore``
  /// when that store can write (``SecretWriter``). A save deletes each
  /// item of the MCP scheme that no server uses, and a rename moves the
  /// items of the server. Each session mounts the
  /// top-level `mcpServers` tool over it. A change applies to each session
  /// that starts after it, and a disable or an enable also reaches each
  /// running session through ``mcpConnections``.
  public nonisolated let mcpServerRegistry: MCPServerRegistry

  /// The connected MCP servers of each running session (Multitool 294b9591; card `^fty10wn`).
  /// ``mcpServerRegistry`` reads and switches them: a disable disconnects the server in each
  /// running session (the stdio process ends, or the http connection closes), its tools leave at
  /// the next submission and a later call gets `MCP_SERVER_DISABLED`; an enable connects it
  /// again. Each session that owns its surface attaches its servers at its start, and detaches
  /// them at its close, before the server pool shuts down. An edit of a server connects it again
  /// in each running session with the transport of ``MCPEditTransports`` (card `^zwscner`), whose
  /// secrets pass the guards of a load.
  nonisolated let mcpConnections: MCPSessionConnections

  /// The one marketplace registry of the agent (`MarketplaceRegistry`
  /// of FoundationModelsMarketplaces, D190): it adds, edits and removes one
  /// marketplace of `tools.marketplaces` at the USER level at a time
  /// (``SettingsMarketplaceSourceStorage``). Each session follows its
  /// changes (``MarketplaceStoreTable``), and the `marketplaces` group and
  /// endpoint change the list through it.
  public nonisolated let marketplaceRegistry: MarketplaceRegistry

  /// The marketplace stores of the agent: the store of the list of the USER
  /// level over ``marketplaceRegistry``, and one store for each working directory
  /// of a session. The skills, the agents and the `marketplaces` endpoint of a
  /// session are over the store of its working directory (``MarketplaceLease``).
  /// Thus the endpoint has the scope of the session folder, and the agent itself
  /// gives no `marketplaces` endpoint.
  nonisolated let marketplaceStores: MarketplaceStoreTable

  /// The sync of the marketplaces at the launch of the host. It runs over the
  /// ``marketplaceStores``, whose shutdown ends a pass that continues after a skip.
  nonisolated let marketplaceLaunch: MarketplaceLaunchSync

  /// The `mcpServers` endpoint of ``mcpServerRegistry``. The agent holds it,
  /// thus each session and the tunnel read one change log.
  public nonisolated let mcpServersEndpoint: MCPServersGraph

  /// The one `snapshots` endpoint of the agent over the snapshot store of
  /// ``hooks`` (MT-13), for the GraphQL tunnel (ACPA-13): a client reaches
  /// it with no session, because it has the server scope. Each session's
  /// `snapshots` capability makes its own endpoint over the same store,
  /// with the same session-key maps, and one store has one change log, so
  /// each gives the same cursor (EXTRAS-9 rule 1).
  nonisolated let snapshotsEndpoint: SnapshotsGraph

  /// The one `sessions` endpoint of ``sessionDirectory`` (card ^jvp3wjb). It has the server
  /// scope, and the agent holds it, so a client reads and follows the session lists before the
  /// first session exists. The `sessions` tool of each session over the same directory gives this
  /// same instance, thus all share one change log and one cursor.
  nonisolated let sessionsEndpoint: SessionsGraph

  /// The one rule registry of the agent (FoundationModelsRules): the
  /// built-in rules and the user rules of the rules stack of
  /// ``settingsFolders`` (D63). It watches its folders. Each session makes
  /// its rule book and its `rules` operations over it
  /// (``makeSessionRules(workingDirectory:sessionTag:agent:)``).
  nonisolated let ruleRegistry: RuleRegistry

  /// The one rule checker of the agent (card ^bvb4ck3, C): its judge is the
  /// decision slot of ``residentProfile``. The gate and the `rules` operations
  /// of each session use it (``makeSessionRules(workingDirectory:sessionTag:agent:)``).
  nonisolated let ruleChecker: RuleChecker

  /// The rule gate of a call with no session, and of a session with no
  /// gate (``makeProcessRuleGate(registry:checker:)``).
  nonisolated let processRuleGate: RuleGate

  /// The watch of the layer roots of the rules stack of the process, which the start of the agent
  /// makes in one call (``watchRuleRootsTogether(settingsFolders:folderWatcher:)``, card
  /// ^khw8n3t). The watches of the registry and of the process book join its stream. The
  /// shutdown stops it (``stopAgentWatches()``). It stays until then: a stop earlier makes a
  /// new stream, because the book starts its watch in the background.
  nonisolated let ruleRootWatches: [WatchedFolder]

  /// The open `_sah/graphql/subscribe` subscriptions of each connection
  /// (ACPA-13). The close of a connection cancels its subscriptions.
  nonisolated let graphQLSubscriptions = GraphQLTunnelSubscriptions()

  /// The settle period of each session that this agent makes, in seconds:
  /// the ``CatalogContext/inlineSettleGrace`` of each session composition.
  /// The initializer takes `tools.settleSeconds` of its configuration when the
  /// caller gives no value. A test gives an other value, so that it can see
  /// the value in each session.
  nonisolated let inlineSettleGrace: TimeInterval

  /// The live sessions, keyed by the ACP session id. The ACP session
  /// id is the ULID of the root Router session.
  /// Each entry carries its own config, instructions, confinement,
  /// transcript directory, and idle/busy state.
  var sessions: [SessionId: ActiveSession] = [:]

  /// The root session of each nested session whose run ended and that the agent retired
  /// (``retireSession(_:stopsEndAtCancel:)``), until that root leaves the table. A sub-agent
  /// session is a session: a client still reads its timeline and its files by its id, through
  /// the surface of its root (``callGroups(of:)``).
  var retiredNestedSessions: [SessionId: SessionId] = [:]

  /// The waits of ``awaitPromptsFinished(of:)``, keyed by the session and
  /// then by the token of each wait.
  /// ``promptFinished(_:sessionId:)`` resumes them when the session has no
  /// open prompt and the end work of the last prompt is done, and
  /// ``markSessionClosed(_:)`` resumes them when the session closes. A
  /// cancel of the task of a wait resumes that wait.
  var promptsFinishedWaits: [SessionId: [UInt64: CheckedContinuation<Void, Never>]] = [:]

  /// The token of the next wait of ``awaitPromptsFinished(of:)``.
  var nextPromptsFinishedWaitToken: UInt64 = 0

  /// The count of the end works of ``promptFinished(_:sessionId:)`` that
  /// run now, keyed by the session. A session with no running end work has
  /// no key.
  var promptEndWorkCount: [SessionId: Int] = [:]

  /// The surfaces that the `session/fork` requests give their forks, from the request to the
  /// build of the fork through the launcher of the session directory (D205), by the id of each
  /// request (``whileForkRequestWaits(_:_:)``).
  var forkLaunches: [ForkLaunchID: RequestedFork] = [:]

  /// The forks that the work of a session builds now (``ForkBuilds``): a `session/cancel` of the
  /// source stops each, and waits until the stopped fork is in no session list.
  nonisolated let forkBuilds = ForkBuilds()

  /// Changes the session configuration of each http MCP server of the sessions
  /// (``MCPComposition/HTTPConfiguration``). Production changes nothing. A test changes it with
  /// ``useMCPHTTPConfiguration(_:)``, to route the server to an in-process loopback.
  var mcpHTTPConfiguration: MCPComposition.HTTPConfiguration = { $0 }

  /// A check that runs before each end mark of the session of an agent run, and that can throw
  /// in place of the mark (``makeAgentRunHost(recordingRoot:)``), or `nil` for none. Production
  /// has none. A test gives one with ``useSessionEndFault(_:)``: it makes the mark of one session
  /// fail as a full disk does, with no change of the disk (card ^fqdjsh5).
  var sessionEndFault: (@Sendable (ULID) async throws -> Void)?

  /// A wait that runs in the first delivery of an agent run after the check of its parent and
  /// before the registration of its session (``registerChild(_:source:under:)``), or `nil` for
  /// none. Production has none. A test gives one with ``useChildRegistrationGate(_:)``: it closes
  /// the parent in that time, so the agent refuses the session of the run.
  var childRegistrationGate: (@Sendable (SessionId) async -> Void)?

  /// A wait that runs at the start of the teardown of a session, before the first other
  /// suspension of the teardown (``tearDownSession(_:entry:isShutdown:)``), or `nil` for none.
  /// Production has none. A test gives one with ``useTeardownGate(_:)``: it registers a nested
  /// session in that time, so the agent refuses a child of a parent that closes.
  var teardownGate: (@Sendable (SessionId) async -> Void)?

  /// A wait that runs when a teardown of a session joins the teardown that runs for the same
  /// session (``tearDownSession(_:isShutdown:stopsEndAtCancel:)``), before the wait for its end, or
  /// `nil` for none. Production has none. A test gives one with ``useTeardownJoinGate(_:)``: it
  /// learns that the second caller waits, with no clock.
  var teardownJoinGate: (@Sendable (SessionId) async -> Void)?

  /// A wait that runs in the build of a fork with no `session/fork` request, after the build made
  /// its fork and before it reads the history of the source (``launchFork(_:for:)``), or `nil`
  /// for none. Production has none. A test gives one with ``useForkHistoryGate(_:)``: it lets a
  /// cancel of the source and the record of the call that forks come in that time, so the build
  /// finds the record with no wait.
  var forkHistoryGate: (@Sendable (ULID) async -> Void)?

  /// The teardown of each session that runs now, and the waits for its end
  /// (``SessionTeardowns``).
  nonisolated let sessionTeardowns = SessionTeardowns()

  /// A wait that runs in the follow of the folder of a session that opens, after the open of its
  /// library watches and before the follow of its settings level
  /// (``followSessionLevel(cwd:)``), or `nil` for none. Production has none. A test gives one
  /// with ``useFollowGate(_:)``: it closes a sibling session of the folder in that time.
  var followGate: (@Sendable (URL) async -> Void)?

  /// Whether ``shutdown()`` or ``shutdownAfterConnectionTeardown()`` began. It starts at the first
  /// step of the shutdown, before any suspension, and it never goes back: the process ends. From
  /// then on the agent makes no session (``requireRunning(for:)``), because the shutdown stops its
  /// rule watches and a new session would read a stale rule book (card ^m1wzv1c).
  var isShuttingDown = false

  /// Records the number of open sessions in the `active_sessions` gauge
  /// (``AgentMetrics``).
  ///
  /// A closed session stays in ``sessions`` so that it stays resumable, so
  /// the count reads the entries that are not closed. A nested sub-agent
  /// session is an entry of the table, and it is not a session that a
  /// client opened, so the count reads the sessions with no parent. Call it each time a
  /// session is added (`session/new`, `session/resume`), closed
  /// (`session/close`, `session/delete`) or removed.
  func recordActiveSessions() {
    AgentMetrics.recordActiveSessions(
      sessions.values.count { !$0.isClosed && $0.parentSessionId == nil })
  }

  /// The registered linked `SlashCommandProviding` conformers
  /// (the code-backed command source), in registration order. They join
  /// every later session's command registry, after the catalog's own
  /// conformers and before the skills source.
  var commandProviders: [any SlashCommandProviding] = []

  /// Registers linked slash-command conformers for the sessions
  /// created after this call. The frontend seam of the code-backed
  /// lane; the test harness stubs it.
  ///
  /// - Parameter providers: The conformers to append, in order.
  func registerCommandProviders(_ providers: [any SlashCommandProviding]) {
    commandProviders.append(contentsOf: providers)
  }

  /// The host tools that ``registerHostTools(_:)`` registered. The surface
  /// of each later session mounts them after its own tools.
  var hostTools: [any FoundationModels.Tool] = []

  /// Registers tools of the host for the sessions that this agent opens
  /// or resumes after this call. It is the documented direct seam of the
  /// tests (card ^zrqfmah): only tests call it, and no production code or
  /// host does. A host that adds tools in production uses a session tool
  /// factory (``registerSessionToolFactories(_:)``). Each tool comes after
  /// the tools of the catalog, in the order of the calls.
  ///
  /// - Parameter tools: The tools to append, in order.
  func registerHostTools(_ tools: [any FoundationModels.Tool]) {
    hostTools.append(contentsOf: tools)
  }

  /// The factories that ``registerSessionToolFactories(_:)`` registered. The
  /// composition of each later session runs them, in order, and mounts their
  /// tools after ``hostTools``.
  var sessionToolFactories: [SessionToolFactory] = []

  /// The start schema of the one endpoint `sah` (step 5, card ^4gj3a0j): the initializer
  /// composes it from the groups of the packages, and ``registerSessionToolFactories(_:)``
  /// composes it again with the group of each factory. It does not change after the first
  /// connection (``bind(connection:)``), so the schema that a client sees after `initialize`
  /// stays the same.
  var startComposition: StartComposition

  /// `true` after ``bind(connection:)`` bound the first connection. A registration of a session
  /// tool factory after it throws ``StartCompositionError/registrationAfterFirstConnection``.
  nonisolated let hasBoundConnection = Mutex(false)

  /// Registers factories of session tools for the sessions that this agent
  /// opens or resumes after this call. A factory runs once for each
  /// composition of a session, with the context of that session, so a tool
  /// can be bound to the folder of its session. The composition of the
  /// agent (``ComposedAgent/compose(name:workingDirectory:home:mode:sandboxProbe:environment:modelSource:stubChunkGate:stubScript:secretStore:huggingFaceTokenProvider:sessionToolFactories:reporting:)``)
  /// does not call it: it gives its factories to the initializer, which composes the start
  /// schema one time.
  ///
  /// The call composes ``startComposition`` again with the schema-only group of each factory.
  /// It must come before the first connection: the schema of `sah` does not change after a
  /// client saw it.
  ///
  /// - Parameter factories: The factories to append, in order.
  /// - Throws: ``StartCompositionError/registrationAfterFirstConnection`` after the first
  ///   connection; an error of a schema builder or of the composition when the groups do not
  ///   compose one schema. A call that throws registers no factory.
  func registerSessionToolFactories(_ factories: [SessionToolFactory]) throws {
    guard !hasBoundConnection.withLock({ $0 }) else {
      throw StartCompositionError.registrationAfterFirstConnection
    }
    let all = sessionToolFactories + factories
    startComposition = try StartComposition(toolMode: toolMode, factories: all)
    sessionToolFactories = all
  }

  /// The hook objects of this agent: the dispatcher that the router of
  /// ``residentProfile`` sends the hook events of each session to, and the
  /// snapshot store of the `snapshots` capability of each session.
  nonisolated let hooks: AgentHooks

  /// Registers hook visitors of the host on the dispatcher of ``hooks``.
  /// It exists for the tests and for an in-process host that adds its own
  /// visitors after the agent is made. Each visitor comes after the
  /// visitors that are already registered, in the order of the calls. A
  /// visitor gets the events that the sessions send after this call.
  ///
  /// - Parameter visitors: The visitors to append, in order.
  func registerHookVisitors(_ visitors: [any HookVisitor]) {
    for visitor in visitors {
      hooks.dispatcher.register(visitor)
    }
  }

  /// The most answers in a row that run mail alone starts in each session
  /// that this agent opens later (`SessionConfiguration.mailOnlyAnswerLimit`).
  /// Production keeps the Router default. A test sets a small value with
  /// ``useMailOnlyAnswerLimit(_:)``, so the session pauses the delivery of
  /// its mail at once (task ^t03jd5h).
  var mailOnlyAnswerLimit = SessionConfiguration.defaultMailOnlyAnswerLimit

  /// Sets ``mailOnlyAnswerLimit`` for the sessions that this agent opens
  /// after this call. Only a test calls it.
  ///
  /// - Parameter limit: The limit.
  func useMailOnlyAnswerLimit(_ limit: Int) {
    mailOnlyAnswerLimit = limit
  }

  /// Sets ``mcpHTTPConfiguration`` for the sessions that this agent opens after this call. Only a
  /// test calls it.
  ///
  /// - Parameter configuration: Changes the session configuration of each http MCP server.
  func useMCPHTTPConfiguration(_ configuration: @escaping MCPComposition.HTTPConfiguration) {
    mcpHTTPConfiguration = configuration
  }

  /// Sets ``sessionEndFault`` for each end mark of an agent run after this call. Only a test
  /// calls it.
  ///
  /// - Parameter fault: The check before each mark. It throws to fail the mark of its session.
  func useSessionEndFault(_ fault: @escaping @Sendable (ULID) async throws -> Void) {
    sessionEndFault = fault
  }

  /// Sets ``childRegistrationGate`` for each first delivery of an agent run after this call. Only
  /// a test calls it.
  ///
  /// - Parameter gate: The wait. It gets the id of the session of the run.
  func useChildRegistrationGate(_ gate: @escaping @Sendable (SessionId) async -> Void) {
    childRegistrationGate = gate
  }

  /// Sets ``forkHistoryGate`` for each build of a fork after this call. Only a test calls it.
  ///
  /// - Parameter gate: The wait. It gets the id of the fork.
  func useForkHistoryGate(_ gate: @escaping @Sendable (ULID) async -> Void) {
    forkHistoryGate = gate
  }

  /// Sets ``teardownGate`` for each teardown of a session after this call. Only a test calls it.
  ///
  /// - Parameter gate: The wait. It gets the id of the session that closes.
  func useTeardownGate(_ gate: @escaping @Sendable (SessionId) async -> Void) {
    teardownGate = gate
  }

  /// Sets ``teardownJoinGate`` for each join of a teardown after this call. Only a test calls it.
  ///
  /// - Parameter gate: The wait. It gets the id of the session whose teardown the caller joins.
  func useTeardownJoinGate(_ gate: @escaping @Sendable (SessionId) async -> Void) {
    teardownJoinGate = gate
  }

  /// Sets ``followGate`` for each follow of the folder of a session after this call. Only a test
  /// calls it.
  ///
  /// - Parameter gate: The wait. It gets the working folder of the session that opens.
  func useFollowGate(_ gate: @escaping @Sendable (URL) async -> Void) {
    followGate = gate
  }

  /// Binds one more wire connection to this agent (ACPA-5, D120 a), and
  /// gives back the `Agent` that serves it.
  ///
  /// The bind adds a row to ``connections``. Its id is the
  /// `Acp-Connection-Id` that the transport gives
  /// (`AgentSideConnection.connectionInfo`, the HTTP transport); a
  /// transport with no connection header gets a new id from the agent. It
  /// does not replace an earlier connection: each bound connection is
  /// served at the same time, and each session sends its updates through
  /// its own connection.
  /// Call it from the `AgentSideConnection` factory closure, and give back
  /// the result:
  ///
  /// ```swift
  /// let connection = await AgentSideConnection(stream: transport, requestTimeLimit: .noLimit) {
  ///     connection in
  ///     agent.bind(connection: connection)
  /// }
  /// ```
  ///
  /// The row keeps the connection weakly, so the caller that made the
  /// connection keeps it for as long as it serves.
  ///
  /// The bind also starts the teardown task of the connection. It waits
  /// for `AgentSideConnection.closed`, then it removes the row and frees
  /// each session that the connection owns
  /// (``tearDownConnection(_:after:)``), and then it ends. Thus a client
  /// that goes away with no `session/close` (the end of the input, a failed
  /// input stream, or a local close) leaves its sessions running with no
  /// owner (D68), for another client to take. The task holds this agent
  /// strongly until its end, so the row of a closed connection is always
  /// removed. The hold adds no lifetime, because the read loop of the
  /// connection already keeps this agent until the loop ends, and `closed`
  /// fires at the end of that loop. A host closes the sessions at its own
  /// end (``closeOpenSessions()``).
  ///
  /// - Parameter connection: The new connection.
  /// - Returns: The `Agent` of the connection, which names the connection
  ///   on each call to this agent.
  public nonisolated func bind(connection: AgentSideConnection) -> RoutedACPConnection {
    let info = connection.connectionInfo
    let id = ConnectionId.make(for: info)
    hasBoundConnection.withLock { $0 = true }
    connections.add(connection, id: id)
    connectionTeardowns.add(connection, id: id)
    // Never wait for `closed` in an inbound handler: the value waits
    // for each handler to end. This task is not a handler.
    Task {
      await tearDownConnectionAtItsClose(id, of: connection)
    }
    return RoutedACPConnection(id: id, agent: self)
  }

  /// Waits for the close of a connection, then tears it down
  /// (``tearDownConnection(_:after:)``), and ends each wait for that
  /// teardown. The work of the teardown task of ``bind(connection:)``.
  ///
  /// The wait throws only when its task is cancelled. The connection is then
  /// still open, so the method removes nothing, and no wait for the teardown
  /// ends. No code cancels a teardown task, so a cancel is a fault of the
  /// code, and it is logged.
  ///
  /// - Parameters:
  ///   - id: The id of the connection.
  ///   - connection: The connection.
  private func tearDownConnectionAtItsClose(
    _ id: ConnectionId, of connection: AgentSideConnection
  ) async {
    do {
      tearDownConnection(id, after: try await connection.closed)
      connectionTeardowns.markEnded(id)
    } catch {
      ACPAgentTelemetry.logger(.sessionLifecycle).error(
        "The wait for the close of a connection was cancelled. Its row stays.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
    }
  }

  /// The teardown of each connection that ``bind(connection:)`` bound. See
  /// ``bind(connection:)``.
  nonisolated let connectionTeardowns = ConnectionTeardowns()

  /// Waits until the teardown of each bound connection ended: each one
  /// closed, its row is gone, and its sessions are free (ACPA-5d). Returns
  /// at once before the first ``bind(connection:)``.
  ///
  /// The wait is for the rows, not for the sessions: a closed connection
  /// does not close its sessions, and they go on (D68). A host that ends
  /// the process after its connections closed calls this, and then
  /// ``closeOpenSessions()``, so the history of each session is written and
  /// the MCP servers stop before the exit. A connection that is still open
  /// keeps this wait; a host that closed one connection of many waits with
  /// ``waitForTeardown(of:)``.
  ///
  /// The wait returns at once when its task is cancelled, also while a
  /// connection is open or a handler of a closed connection runs (card
  /// ^b4zf9hh).
  public nonisolated func waitForConnectionTeardown() async {
    await connectionTeardowns.waitForAll()
  }

  /// The end of the host process, in the one correct order: the orderly shutdown
  /// (``shutdown()``) first, then the close of the agent side of each connection that is still
  /// open, and then the wait until the connections are torn down (``waitForConnectionTeardown()``).
  ///
  /// The order matters. The teardown of a connection ends only after the work that its handlers
  /// deferred ended (`AgentSideConnection.closed`), and that work includes the wait for the end
  /// of each open prompt. A prompt whose `agents` call waits for a child ends only after the
  /// run grace (`inlineSettleGrace`), and then the call is complete and the child no longer
  /// restorable. So a wait first would let the open work finish before the pause. The shutdown
  /// needs no wait for the teardown: it closes every open session, also one that a connection
  /// still owns. It pauses the open tool calls and ends each open prompt as interrupted, and so
  /// it lets the deferred work end.
  ///
  /// The close comes after the pause, because a close cancels each inbound handler of the
  /// connection. It ends the teardown of a connection that the host did not close, and it rejects
  /// each request of the agent side that waits for a reply of the client with
  /// `ConnectionError.closed` (card ^b4zf9hh). A connection that the host closed before is not
  /// changed. The wait that follows returns when the teardown of each connection ended, or at
  /// once when the task is cancelled.
  ///
  /// A cancel of the call closes the open connections at once, also while ``shutdown()`` runs:
  /// a step of the shutdown that waits for a reply of the client then ends. So each open session
  /// is marked as interrupted first (``interruptOpenSessions()``): a question that the close
  /// ends gives the model no `cancel`, and its work stays restorable. The rest of the shutdown
  /// does not wait for a stop that has not ended (``shutdown()``), and the call returns.
  ///
  /// After the call, the host cannot use a connection that the agent closed. Over
  /// `InMemoryTransport`, the end of the host reads the end of its input: its `closed` gives
  /// `endOfInput`, and each later request on it fails with `ConnectionError.closed`. A host that
  /// keeps a window open after the shutdown binds a new connection to a new agent.
  public func shutdownAfterConnectionTeardown() async {
    beginShutdown()
    await interruptOpenSessions()
    await withTaskGroup(of: Void.self) { group in
      group.addTask { await self.shutdown() }
      // This child ends only at the cancel: the cancel of the call, or the cancel below when
      // the shutdown ended first.
      group.addTask { await CancellableWait.untilCancelled() }
      await group.next()
      group.cancelAll()
      await closeOpenConnections()
    }
    await waitForConnectionTeardown()
  }

  /// Closes the agent side of each bound connection whose teardown did not end. The close of a
  /// connection that already closed has no effect.
  private func closeOpenConnections() async {
    for connection in connectionTeardowns.openConnections() {
      await connection.close()
    }
  }

  /// Waits until the teardown of one bound connection ended: it closed,
  /// its row is gone, and its sessions are free. Returns at once for an id
  /// that ``bind(connection:)`` did not give, and when its task is cancelled.
  ///
  /// - Parameter id: The id of the connection.
  public nonisolated func waitForTeardown(of id: ConnectionId) async {
    await connectionTeardowns.waitForEnd(of: id)
  }

  /// Creates an agent for the dotfolder `name` and resolves the
  /// configured profile to a resident one (`config →
  /// ProfileDefinition → Router.resolve → resident profile`).
  ///
  /// The default `configuration` is the in-code layer-1 default: no selected
  /// profile and no profile file read. Such a profile is not available
  /// (``ProfileConfiguration/isUnavailable``), and the resolution throws.
  ///
  /// - Parameters:
  ///   - name: The dotfolder name the frontend chose. It
  ///     is also the fallback for the profile's name.
  ///   - router: The router that resolves the profile and owns its
  ///     residency.
  ///   - hooks: The hook objects of the agent. The caller gives the same
  ///     ``AgentHooks/dispatcher`` to `Router.init(hooks:)` of `router`,
  ///     because the router does not publish its dispatcher.
  ///   - configuration: The agent configuration whose `profile` section
  ///     is resolved.
  ///   - reporting: The UI-bindable resolution progress, or `nil` for a
  ///     fresh unobserved one.
  ///   - home: The home of the host (``home``). Each stack of each session
  ///     reads its user layer from it (``SettingsFolders``), and each
  ///     session takes its skills marketplace cache and the folder of its
  ///     machine state from it. Tests give a custom home in throwaway
  ///     folders, so they never touch the real home directory.
  ///   - mode: The tool mode of the host (``toolMode``). It has no default
  ///     value, so a host must select one. `validate(probe:)` refuses
  ///     `.open` in a sandboxed process. The `acp-agent` CLI gives
  ///     `.open`; an app in the App Sandbox gives `.sandboxed`.
  ///   - sandboxProbe: The probe that tells if the process is sandboxed.
  ///     The default reads the current process. A test gives
  ///     `.fixed(_:)`.
  ///   - openTestudoDownloadURL: The URL of the download page of
  ///     OpenTestudo, or `nil` (the default) for none — see
  ///     ``openTestudoDownloadURL``.
  ///   - agentName: The name of the agent, or `nil` (the default) for
  ///     none — see ``agentName``.
  ///   - environment: The environment of the host: the stacks read their
  ///     defaults layer from it, and the session tools read it
  ///     (``CatalogContext/environment``).
  ///     Defaults to the environment of the process.
  ///   - inlineSettleGrace: The settle period of each session that the
  ///     agent makes, in seconds, or `nil` (the default) for `tools.settleSeconds`
  ///     of `configuration`.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference, or `nil` (the default) for the login Keychain under
  ///     the service `name` — see ``secretStore``.
  ///   - modelStorage: The reader of the model storage of the `models`
  ///     endpoint, or `nil` (the default) for a `ModelStorage` over
  ///     ``AgentHome/modelCacheDirectory`` with the token of the environment.
  ///   - sessionShareHost: The share calls of the host (D208), or `nil` (the default) for a
  ///     host with no share: the share operations of the `sessions` tool then give
  ///     `SHARING_UNAVAILABLE`. With calls, the tool shares a session through a
  ///     ``HostSessionSharer`` over them, with the snapshot of ``snapshot(of:options:)``.
  ///   - importRoots: The folder of each source agent whose sessions the host can read (D209):
  ///     `~/.claude` for Claude Code and `~/.codex` for Codex, or the folders that an app in
  ///     the App Sandbox holds a bookmark for. None by default: each source is then in the
  ///     `unreadableSources` of the `externalSessions` query. The index of the external sessions
  ///     only reads these folders, and keeps its index files in
  ///     ``AgentHome/externalSessionIndexDirectory`` (``sessionImporter``).
  ///   - fallbackProfile: The fallback profile of each session load where no
  ///     layer sets `profile`, or where the name is unknown
  ///     (``SettingsStore/fallbackProfileName``). The default,
  ///     ``FallbackProfile/chooseAtLaunch``, makes the choice of
  ///     ``SettingsProfileMarketplaces/firstModelChoice(cwd:using:launch:stores:)``
  ///     with `router` as the fit source: the start of the marketplace of
  ///     the default profiles at launch, then the fit. A host that loaded its
  ///     start-up configuration with a choice gives ``FallbackProfile/chosen(_:)``,
  ///     so the agent makes no second choice.
  ///   - defaultProfileListing: The read of the default profiles that the
  ///     default marketplace states (``SettingsFolders/defaultProfileListing``),
  ///     or `nil` (the default) for ``MarketplacesDefaultProfileListing``. A
  ///     test gives a fake listing.
  ///   - marketplaceLaunch: The sync of the marketplaces at launch (``marketplaceLaunch``). The
  ///     agent runs it when it makes the choice of the fallback profile. The default is a
  ///     sync that shows no step.
  ///   - launchStores: The settings store, the marketplace registry and the marketplace
  ///     stores of the agent, when the host made them before the init to run the launch sync
  ///     over them (``ComposedAgent/compose(name:workingDirectory:home:mode:sandboxProbe:openTestudoDownloadURL:agentName:environment:modelSource:stubChunkGate:stubScript:secretStore:huggingFaceTokenProvider:modelStorage:sessionToolFactories:reporting:defaultProfileListing:marketplaceLaunch:profileFitSource:readableFolder:sessionShareHost:importRoots:modelLoader:ruleJudgeModel:)``).
  ///     They must have no fallback profile yet: the init gives it. `secretStore` is then not
  ///     read: the agent uses the secret store of these stores. The default, `nil`, makes the
  ///     stores in the init.
  ///   - agentConflictVersions: The source of the conflict versions of the agent registry of
  ///     each session (``CatalogContext/agentConflictVersions``) and of the scheduler of the
  ///     process (``ProcessSchedules``). The default is
  ///     `FileVersionConflictSource`, which adds one file presenter for each watched root. A
  ///     test agent gives a source that adds no presenter.
  ///   - readableFolder: Tells whether the process can read a working folder now with no
  ///     prompt (D207): an app in the App Sandbox gives the folders that it holds a bookmark
  ///     for. The reconcile of the transcript search index at launch reads only such folders.
  ///     The default, ``everyFolderIsReadable(_:)``, reads each folder, as the `acp-agent` CLI
  ///     can.
  ///   - folderWatcher: The one folder watcher of the host (``hostFolderWatcher``), or `nil` for
  ///     no watch. The default is ``HostFolderWatcher/shared``. A test gives a watcher over fake
  ///     folder events.
  ///   - scheduleSeams: The source of the hardware id of this Mac, the clock of the
  ///     scheduler of the process (``processSchedules``) and the display name of this Mac.
  ///     The default, ``ScheduleSeams/live``, reads the `IOPlatformUUID`, the clock of the
  ///     system and the computer name. A test gives a fixed hardware id, a clock that it
  ///     moves and a fixed name.
  ///   - ruleJudgeModel: The decision model of the judge of the rules (``ruleChecker``), or `nil` (the
  ///     default) for the decision slot of the resident profile. A test that is not about the
  ///     rules gives a judge with a fixed answer, so that no test depends on a real model
  ///     judge.
  ///   - sessionToolFactories: The session tool factories of the agent. The initializer composes
  ///     the start schema (``startComposition``) one time with the group of each factory, so a host
  ///     that knows its factories at the start composes one schema for the agent, not two. A
  ///     host that adds factories later uses ``registerSessionToolFactories(_:)``.
  /// - Throws: `ToolModeError.openModeInSandbox` when `mode` is `open`
  ///   and `sandboxProbe` tells that the process is sandboxed, before any
  ///   other work; `ProfileResolutionError` when the profile does not
  ///   resolve; an error of the schema builder of ``settingsEndpoint``;
  ///   `CancellationError` when the task is cancelled while
  ///   ``ruleRegistry`` loads or ``processRuleGate`` is made; the error of
  ///   the folder watch of the process rule book.
  public init(
    name: DotfolderName,
    router: Router,
    hooks: AgentHooks,
    configuration: AgentConfiguration = AgentConfiguration(),
    reporting: ResolutionProgress? = nil,
    home: AgentHome,
    mode: ToolMode,
    sandboxProbe: SandboxProbe = .live,
    openTestudoDownloadURL: URL? = nil,
    agentName: String? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    inlineSettleGrace: TimeInterval? = nil,
    secretStore: (any SecretStore)? = nil,
    modelStorage: (any ModelStorageSource)? = nil,
    sessionShareHost: SessionShareHost? = nil,
    importRoots: [ImportSourceAgent: URL] = [:],
    fallbackProfile: FallbackProfile = .chooseAtLaunch,
    defaultProfileListing: (any DefaultProfileListing)? = nil,
    marketplaceLaunch: MarketplaceLaunchSync = MarketplaceLaunchSync(),
    launchStores: LaunchStores? = nil,
    agentConflictVersions: any AgentConflictVersionSource = FileVersionConflictSource(),
    readableFolder: @escaping @Sendable (URL) -> Bool = RoutedACPAgent.everyFolderIsReadable,
    folderWatcher: FolderWatcher? = HostFolderWatcher.shared,
    scheduleSeams: ScheduleSeams = .live,
    ruleJudgeModel: (any DecisionModel)? = nil,
    sessionToolFactories: [SessionToolFactory] = []
  ) async throws {
    try mode.validate(probe: sandboxProbe)
    let settingsFolders = SettingsFolders(
      name: name, home: home, environment: environment,
      defaultProfileListing: defaultProfileListing)
    // The one dotfolder watch service over the folder watcher of the host: the settings store,
    // the library watches, the schedules, the rule registry and the registries of each session
    // watch their folders through it.
    let dotfolderWatch = folderWatcher.map(HostDotfolderWatch.service(over:))
    // The stores come before the choice: the launch sync of the choice runs over the marketplace
    // store of the agent, which reads the settings store.
    let stores =
      launchStores
      ?? LaunchStores(
        settingsFolders: settingsFolders, secretStore: secretStore, watchService: dotfolderWatch)
    let chosenProfileName: String?
    switch fallbackProfile {
    case .chosen(let name):
      chosenProfileName = name
    case .chooseAtLaunch:
      chosenProfileName = await SettingsProfileMarketplaces(settingsFolders: settingsFolders)
        .firstModelChoice(
          cwd: nil, using: router, launch: marketplaceLaunch, stores: stores.marketplaceStores)
    }
    stores.settingsStore.chooseFallbackProfileName(chosenProfileName)
    self.marketplaceLaunch = marketplaceLaunch
    self.toolMode = mode
    self.startComposition = try StartComposition(toolMode: mode, factories: sessionToolFactories)
    self.sessionToolFactories = sessionToolFactories
    self.sandboxProbe = sandboxProbe
    self.agentConflictVersions = agentConflictVersions
    self.openTestudoDownloadURL = openTestudoDownloadURL
    self.agentName = agentName
    self.name = name
    self.sessionDirectory = router.sessionDirectory
    // The result of each firing is the full last reply of its session, from the Router directory.
    let routerDirectory = router.sessionDirectory
    self.libraryWatches = LibraryWatches(watchService: dotfolderWatch)
    self.processSchedules = ProcessSchedules.make(
      settingsFolders: settingsFolders, directory: routerDirectory,
      lastReply: { try await routerDirectory.lastReply(of: $0) }, watchService: dotfolderWatch,
      conflictVersions: agentConflictVersions, seams: scheduleSeams)
    self.sessionUseRecorder = Self.makeSessionUseRecorder(directory: router.sessionDirectory)
    self.hooks = hooks
    self.sessionShareHost = sessionShareHost
    self.settingsFolders = settingsFolders
    self.environment = environment
    self.inlineSettleGrace =
      inlineSettleGrace ?? TimeInterval(configuration.tools.settleSeconds)
    self.secretStore = stores.settingsStore.secretStore
    self.settingsStore = stores.settingsStore
    self.settingsEndpoint = try SettingsGraph(store: settingsStore)
    self.mcpConnections = MCPSessionConnections(
      logger: ACPAgentTelemetry.logger(.mcpComposition),
      transports: MCPEditTransports.maker(settings: settingsStore, mode: toolMode))
    self.mcpServerRegistry = MCPServerRegistry(
      storage: SettingsMCPServerStorage(store: settingsStore),
      reservedNames: ToolCatalog.reservedMCPServerNames,
      connections: mcpConnections)
    self.mcpServersEndpoint = MCPServersGraph.endpoint(of: mcpServerRegistry)
    self.marketplaceRegistry = stores.marketplaceRegistry
    self.marketplaceStores = stores.marketplaceStores
    self.transcriptReader = RecordedSessionTranscriptReader(
      recordingRoots: Self.recordingRoots(known: knownRecordingRoots, store: settingsStore))
    // The sessions of one working directory share one key, so the
    // endpoint reads the key of each session, and the ACP session of each
    // Router session that owns the store, from the one map that the
    // `snapshots` capability of each session reads too.
    self.snapshotsEndpoint = SnapshotSessionKeys.shared.makeEndpoint(
      over: hooks.snapshotStore, directory: sessionDirectory)
    self.hostFolderWatcher = folderWatcher
    ruleRootWatches = await Self.watchRuleRootsTogether(
      settingsFolders: settingsFolders, folderWatcher: folderWatcher)
    let ruleRegistry = try await AgentTracing.withStartStage(.ruleBook) {
      try await Self.loadRuleRegistry(settingsFolders: settingsFolders, watchService: dotfolderWatch)
    }
    self.ruleRegistry = ruleRegistry
    self.folderWatchDoctor = FolderWatchDoctor(
      ruleRegistryDiagnostics: ruleRegistry.catalog().diagnostics)
    let progress: ResolutionProgress
    if let reporting {
      progress = reporting
    } else {
      progress = await ResolutionProgress()
    }
    let resident = try await AgentTracing.withStartStage(.residentProfile) {
      try await configuration.profile.resolveResident(router: router, reporting: progress)
    }
    residentProfile = resident
    let checker = Self.makeRuleChecker(profile: resident, judgeModel: ruleJudgeModel)
    ruleChecker = checker
    processRuleGate = try await AgentTracing.withStartStage(.ruleGate) {
      try await Self.makeProcessRuleGate(registry: ruleRegistry, checker: checker)
    }
    let searchIndex = TranscriptSearchIndex(
      folder: home.serverSessionSearchDirectory,
      embedder: ProfileEmbedding(embedder: residentProfile.embedding),
      modelID: residentProfile.embedding.chosen.stringValue,
      readableFolder: readableFolder)
    // The init of the index reads nothing. The load reads the stored catalog.
    await AgentTracing.withStartStage(.searchIndex) { await searchIndex.load() }
    transcriptSearchIndex = searchIndex
    transcriptSearchUpdates = TranscriptSearchUpdates(
      index: transcriptSearchIndex,
      summaryReader: Self.directorySummaryReader(router.sessionDirectory))
    // The importer writes the history of each new session with the writer of a fork, and gives
    // it to the search index (D209). Thus it is made after the search updates.
    // The index of the external sessions starts its build in its own tasks; the init reads
    // nothing (D212).
    let externalSessionIndex = ExternalSessionIndex(indexFolder: home.externalSessionIndexDirectory)
    await AgentTracing.withStartStage(.externalSessions) {
      await externalSessionIndex.replaceRoots(importRoots)
    }
    self.sessionImporter = AgentSessionImporter(
      index: externalSessionIndex, directory: router.sessionDirectory,
      historyStore: AgentImportedHistoryStore(
        name: settingsFolders.name, searchUpdates: transcriptSearchUpdates))
    // The probe of each load found the reasoning effort levels of the chat models of the
    // resident profile (D218). The record keeps them for the models endpoint, thus a profile
    // that is not loaded later gives the levels of its models after their first load.
    let effortLevels = ReasoningEffortLevelsRecord(fileURL: home.reasoningEffortLevelsFile)
    effortLevels.record(ReasoningEffortLevelsRecord.levels(of: residentProfile))
    modelsEndpoint = ModelsGraph(
      store: settingsStore,
      storage: modelStorage ?? ModelStorage(cacheDirectory: home.modelCacheDirectory),
      launched: configuration.profile,
      active: [
        .standard: residentProfile.standard.chosen, .flash: residentProfile.flash.chosen,
        .embedding: residentProfile.embedding.chosen, .decision: residentProfile.decision.chosen,
      ],
      fitEstimator: router,
      effortLevels: effortLevels)
    sessionsEndpoint = SessionsGraph.endpoint(of: router.sessionDirectory)
    giveSources(toSessionsEndpointOf: router.sessionDirectory)
    let directoryRoots = recordingRootsOfTheDirectory()
    await router.sessionDirectory.useRecordingRoots { await directoryRoots() }
    // The directory restores a recorded root session through the agent (ACPA-9).
    await router.sessionDirectory.use(launcher: AgentSessionLauncher(agent: self))
    // Empty Trash deletes the files of the agent of each deleted session through the agent
    // (card ^q293d42).
    await router.sessionDirectory.use(deletionHost: AgentSessionDeletionHost(agent: self))
    // The Pinned and Recent lists of this server are in a file of the state of this machine,
    // not in the recording of each session (D118 (e)).
    await router.sessionDirectory.use(
      usageStore: JSONFileSessionUsageStore(fileURL: home.sessionUsageFile))
    // The `sessions.recap` setting of the folder of each session turns its recap on or off
    // (D206). The directory asks at each turn end, so a change applies with no restart.
    let recapSettings = settingsStore
    await router.sessionDirectory.useRecapPolicy { workingDirectory in
      recapSettings.isSessionRecapOnNow(for: workingDirectory)
    }
    // Each of the nine lifecycle events of a session goes through the rule gate of its session,
    // and a tool call of the model is one of them (card ^bvb4ck3).
    hooks.dispatcher.register(RuleGateHook(agent: self))
    // The transcript search index follows each change of the directory, and reconciles the
    // folders of the project store in the background (D207, ^en1kt61).
    startTranscriptSearchUpdates(reading: router.sessionDirectory)
    // The scheduler starts after the directory has its launcher: a firing that was due while
    // the process was down fires in the first pass, through the launcher.
    let schedules = processSchedules
    await AgentTracing.withStartStage(.schedules) { await schedules?.start() }
  }

  // MARK: - The order rule

  /// Applies the order rule: a client MUST initialize before
  /// it makes a session request. A request that comes first gets an
  /// invalid-request error, so the agent never acts on capabilities
  /// that were not negotiated.
  ///
  /// The rule reads the connection of the request: each connection
  /// initializes for itself.
  ///
  /// - Parameters:
  ///   - method: The wire name of the session request.
  ///   - caller: The connection of the request.
  /// - Throws: `RequestError.initializeRequired(before:)`, a JSON-RPC
  ///   invalid-request error, when no `initialize` came first.
  func requireInitialized(before method: String, from caller: ConnectionId) throws {
    guard connections.clientCapabilities(of: caller) != nil else {
      ACPAgentTelemetry.logger(.session).warning(
        "A session request came before initialize. The agent refuses it.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.acpMethod: "\(method)"])
      throw RequestError.initializeRequired(before: method)
    }
  }

  // MARK: - Session baseline

  // `newSession` lives in `Agent/SessionSetup.swift`.

  // `listSessions` lives in `Agent/SessionList.swift`.

  // `resumeSession` lives in `Agent/SessionResume.swift`.

  // `closeSession` and `deleteSession` live in
  // `Agent/SessionLifecycle.swift`.

  // `forkSession` lives in `Agent/SessionFork.swift`.

  // `prompt` and `sessionCancel` live in `Agent/PromptExecution.swift`.

  // MARK: - Capability-gated

  // `setSessionConfigOption` lives in `Agent/ConfigOptions.swift`.
}

/// The wire names of the requests and the notifications this agent serves, as
/// the generated routing table spells them.
enum ACPMethod {
  /// `initialize`.
  static let initialize = "initialize"
  /// `session/new`.
  static let sessionNew = "session/new"
  /// `session/list`.
  static let sessionList = "session/list"
  /// `session/resume`.
  static let sessionResume = "session/resume"
  /// `session/close`.
  static let sessionClose = "session/close"
  /// `session/prompt`.
  static let sessionPrompt = "session/prompt"
  /// `session/cancel`, a notification.
  static let sessionCancel = "session/cancel"
  /// `session/delete`.
  static let sessionDelete = "session/delete"
  /// `session/set_config_option`.
  static let sessionSetConfigOption = "session/set_config_option"
  /// `session/fork` (unstable).
  static let sessionFork = "session/fork"
}
