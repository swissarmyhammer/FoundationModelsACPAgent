import FolderWatch
import Foundation
import FoundationModelsACP
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsHooks
import FoundationModelsRouter
import FoundationModelsRules

/// What the catalog groups of a session need, with no model: the session working directory and
/// its roots, the decoded configuration, the settings folders, the tool mode, the environment,
/// and the parts of the host that the catalog tools and their GraphQL groups read (card
/// ^ae15rp3, Part C).
///
/// ``CatalogContext`` holds one, beside the resolved profile and the other parts of a session
/// with a model. The `doctor` command makes one alone: it builds the groups of a working
/// directory with no model and no network (``ToolCatalog/doctorGroups(context:)``).
public struct CatalogGroupContext: Sendable {
  /// The session working directory: the base a relative path resolves
  /// against, and the root set's first and mandatory member.
  public let workingDirectory: URL

  /// The session's additional roots, in order. Together
  /// with ``workingDirectory`` they are the root set that confines the
  /// files verbs.
  public let additionalRoots: [URL]

  /// The decoded configuration whose sections decide which capabilities
  /// the catalog constructs, and with which options. A capability that
  /// the configuration does not mention is on.
  public var configuration: AgentConfiguration

  /// The client-supplied per-session MCP servers, in wire
  /// order — the `mcpServers` of `session/new` or `session/resume`.
  ///
  /// Session scope only: this list is never persisted, because the
  /// `headers` of an http entry carry bearer tokens and the `index.md` of
  /// each session folder is committed with the transcripts.
  /// `session/resume` supplies the list again.
  public let clientMCPServers: [FoundationModelsACP.MCPServer]

  /// The settings folders that the `skills` and `agents` dotfolder stacks
  /// of the session come from (``ToolCatalog/makeSkillsSource(context:)``,
  /// ``AgentsComposition/makeAgentRegistry(context:marketplaces:)``). The
  /// session composition of the agent gives the settings folders of the
  /// agent. Their ``SettingsFolders/home`` gives each folder of the session
  /// outside the project: the user layers, the skills marketplace cache,
  /// and the shell store of the project
  /// (``AgentHome/shellStoreDirectory(of:)``).
  public let settingsFolders: SettingsFolders

  /// The tool mode of the host (``RoutedACPAgent/toolMode``, ACPA-19b).
  ///
  /// In ``ToolMode/sandboxed`` the catalog registers no tool that starts a
  /// child process: no shell, no stdio MCP server and no code context
  /// (``ToolCatalog/makeRegistry(context:catalog:)``). In ``ToolMode/open`` it
  /// registers each tool that the configuration turns on.
  public let toolMode: ToolMode

  /// The probe that tells if the process is sandboxed. The Multitool
  /// builder checks ``toolMode`` against it before it registers a tool.
  public let sandboxProbe: SandboxProbe

  /// The environment of the host: the session composition of the agent
  /// gives `RoutedACPAgent.environment` (task ^b2kb6j1).
  ///
  /// The web capability reads its API keys from it (task ^ba231ka). The
  /// keys of `tools.web.apiKeys` are put in over it, so a configured key
  /// wins. The skills marketplace store reads its seed folder from it.
  /// The `skills` and `agents` dotfolder stacks read the environment of
  /// ``settingsFolders``.
  ///
  /// Three session tools read the process environment and not this one,
  /// because Multitool takes no environment for them: the
  /// `tools.environment` verbs, each shell command, and each stdio MCP
  /// server (``ToolCatalog/makeRegistry(context:catalog:)``,
  /// ``MCPComposition``).
  public let environment: [String: String]

  /// Whether a user can answer the questions of the sessions of this
  /// surface: the same value as the Router session
  /// (``RoutedACPAgent/userPresence``). Each MCP server of the surface
  /// gets it (``MCPComposition``): a headless server advertises no
  /// elicitation capability and cancels each `elicitation/create` with the
  /// reason "no user is present".
  public let userPresence: UserPresence

  /// The snapshot store of the agent (``AgentHooks/snapshotStore``), or
  /// `nil` for a catalog that has no agent. With a store, the Multitool
  /// registry of the session mounts the `snapshots` capability over it
  /// (``ToolCatalog/makeRegistry(context:catalog:)``).
  public let snapshotStore: SnapshotStore?

  /// The one `settings` endpoint of the agent over its settings store
  /// (``RoutedACPAgent/settingsEndpoint``), or `nil` for a catalog that has
  /// no agent. With an endpoint, the Multitool registry of the session gets
  /// a ``SettingsTool`` over this same instance and over
  /// ``workingDirectory``, under the noun `settings`
  /// (``ToolCatalog/settingsTool(in:)``).
  public let settingsEndpoint: SettingsGraph?

  /// The `models` endpoint of the agent (``RoutedACPAgent/modelsEndpoint``), or `nil` for a
  /// catalog that has no agent. With an endpoint, the registry mounts its group `profiles` and
  /// no tool (``CatalogMounts``): a model reads the group with `graphql`.
  public let modelsEndpoint: ModelsGraph?

  /// The tools that the host made for this session, which the Multitool
  /// registry mounts each under its noun (``SessionOperationMount``), after
  /// the `settings` tool. Empty for a catalog that has no such tool.
  public let sessionOperationTools: [SessionOperationMount]

  /// The session directory of the agent (``RoutedACPAgent/sessionDirectory``),
  /// or `nil` for a catalog that has no agent. With a directory, the session
  /// gets a top-level `sessions` tool over it, which also gives the
  /// `sessions` GraphQL endpoint (ACPA-9, D118).
  public let sessionDirectory: (any SessionDirectory)?

  /// The exporter of the transcripts of the sessions of the agent (D202), or `nil` for a catalog
  /// that has no agent. The `sessions` tool gives it to the `export session` operation and to the
  /// `export` field of the `sessions` endpoint. With no exporter, both give `MISSING_EXPORTER`.
  public let transcriptExporter: (any SessionTranscriptExporter)?

  /// The source of the messages of the transcripts of the sessions of the agent, or `nil` for a
  /// catalog that has no agent. The `sessions` tool gives it to the `read session` operation and
  /// to the `messages` field of the `sessions` endpoint. With no source, `read session` names
  /// `export session`.
  public let transcriptMessageSource: (any SessionTranscriptMessageSource)?

  /// The host of the reasoning effort of the sessions of the agent, or `nil` for a catalog that
  /// has no agent. The `sessions` tool gives it to the `reasoningEffort` of `edit session` and to
  /// the `reasoningEffort` field of the `sessions` endpoint. With no host, a set gives
  /// `REASONING_EFFORT_UNAVAILABLE`.
  public let reasoningEffortHost: (any SessionReasoningEffortHost)?

  /// The searcher of the transcripts of the sessions of the agent (D207), or `nil` for a catalog
  /// that has no agent. The `sessions` tool gives it to the `search sessions` operation and to the
  /// `searchSessions` field of the `sessions` endpoint. It takes the query of the metadata
  /// registry (`SessionQuerySearcher`) and gives the `total` of a page. With no searcher, both
  /// give `MISSING_SEARCHER`.
  public let transcriptSearcher: (any SessionQuerySearcher)?

  /// The sharer of the sessions of the agent (D208), or `nil` for a catalog whose host gives no
  /// share calls. The `sessions` tool gives it to the `share session`, `update share` and `stop
  /// sharing` operations and to the `sessions` endpoint. With no sharer, they give
  /// `SHARING_UNAVAILABLE`.
  public let sessionSharer: (any SessionSharer)?

  /// The host of the external sessions of other agents (D212), or `nil` for a catalog with no
  /// host. The `sessions` tool gives it to its `read external session` operation and to the
  /// external session fields of the `sessions` endpoint and group. With no host, they give `EXTERNAL_SESSIONS_UNAVAILABLE`.
  public let externalSessionHost: (any ExternalSessionHost)?

  /// The one folder watcher of the host, which each part of the session that watches folders
  /// gets (the change feed of the `files` capability, and through ``dotfolderWatch`` the skills
  /// and the agents registries of the session), or `nil` for no watch: then a change of a folder
  /// reaches a part only at its next read.
  public let folderWatcher: FolderWatcher?

  /// The dotfolder watch service over ``folderWatcher`` (``HostDotfolderWatch/service(over:)``),
  /// which the skills and the agents registries of the session get, or `nil` for no watch.
  public var dotfolderWatch: DotfolderWatchService? {
    folderWatcher.map(HostDotfolderWatch.service(over:))
  }

  /// The MCP server registry of the agent (``RoutedACPAgent/mcpServerRegistry``),
  /// or `nil` for no `mcpServers` tool. The tool adds, edits, removes and
  /// turns on or off one server of `tools.mcp` at a time.
  public let mcpServerRegistry: MCPServerRegistry?

  /// The marketplace stores of the agent, or `nil` for a catalog that has no
  /// agent. With a table, the skills, the agents and the `marketplaces` group of
  /// the session use the store of its working directory. With no table, the
  /// session reads the list of its configuration, and has no `marketplaces` group.
  let marketplaceStores: MarketplaceStoreTable?

  /// The source of the conflict versions of the agent registry of the
  /// session (``AgentsComposition/makeAgentRegistry(context:marketplaces:)``).
  ///
  /// The default source, `FileVersionConflictSource`, adds one
  /// `NSFileCoordinator` file presenter for each watched root of the
  /// registry. Each coordinated read of the process takes more time for
  /// each presenter of the process. A host that makes many sessions in one
  /// process, for example a test run, gives a source that adds no presenter.
  public let agentConflictVersions: any AgentConflictVersionSource

  /// The rule gate of the session, or `nil` for a catalog with no gate.
  /// With a gate, the registry checks each call inside a `runCode` snippet
  /// with it (``ToolCatalog/makeRegistry(context:catalog:)``), and the surface holds
  /// it (``SessionSurface/ruleGate``). The session composition sets it.
  var ruleGate: RuleGate?

  /// The `rules` operations of the session over its rule book, or `nil` for a
  /// catalog with no rules. They are no model tool (card ^4gj3a0j). The
  /// registry gives their group `rules` to the one GraphQL endpoint `sah` of
  /// the session (card ^hc9q8th), and the tunnel reaches that group.
  /// The session composition sets it with
  /// ``ruleGate``.
  var rulesTool: RulesTool?

  /// The `schedules` endpoint of the process, or `nil` for a host with no
  /// scheduler. The registry gives its group `schedules` to the one GraphQL
  /// endpoint `sah` of the session (card ^hc9q8th).
  var schedulesGraph: SchedulesGraph?

  /// Changes the session configuration of each http MCP server of the session
  /// (``MCPComposition/HTTPConfiguration``). The host changes nothing; a test gives the
  /// configuration of an in-process server.
  var mcpHTTPConfiguration: MCPComposition.HTTPConfiguration = { $0 }

  /// Makes the context of the catalog groups.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - additionalRoots: The session's additional roots, in order.
  ///     Defaults to none.
  ///   - configuration: The decoded configuration.
  ///   - clientMCPServers: The client-supplied per-session MCP servers,
  ///     in wire order. Defaults to none.
  ///   - settingsFolders: The settings folders that the `skills` and
  ///     `agents` stacks come from (``settingsFolders``).
  ///   - mode: The tool mode of the host (``toolMode``). It has no default
  ///     value, so each caller selects one.
  ///   - sandboxProbe: The probe that tells if the process is sandboxed
  ///     (``sandboxProbe``). The default reads the current process.
  ///   - environment: The environment of the host, which the session tools
  ///     read (``environment``). Defaults to the environment of the
  ///     process, for a caller that composes a catalog with no host.
  ///   - userPresence: Whether a user can answer the questions of the
  ///     sessions (``userPresence``). Defaults to `.interactive`.
  ///   - snapshotStore: The snapshot store of the agent, or `nil` (the
  ///     default) for no `snapshots` capability (``snapshotStore``).
  ///   - settingsEndpoint: The one `settings` endpoint of the agent, or
  ///     `nil` (the default) for no `settings` tool (``settingsEndpoint``).
  ///   - modelsEndpoint: The one `models` endpoint of the agent, or `nil` (the default) for no
  ///     `profiles` group (``modelsEndpoint``).
  ///   - sessionOperationTools: The tools of the host for this session, by
  ///     noun. Empty by default (``sessionOperationTools``).
  ///   - sessionDirectory: The session directory of the agent, or `nil`
  ///     (the default) for no `sessions` tool (``sessionDirectory``).
  ///   - transcriptExporter: The exporter of the transcripts of the
  ///     sessions, or `nil` (the default) for none (``transcriptExporter``).
  ///   - transcriptSearcher: The searcher of the transcripts of the
  ///     sessions, or `nil` (the default) for none (``transcriptSearcher``).
  ///   - sessionSharer: The sharer of the sessions, or `nil` (the default) for none
  ///     (``sessionSharer``).
  ///   - externalSessionHost: The host of the external sessions of other agents, or `nil` (the
  ///     default) for none (``externalSessionHost``).
  ///   - folderWatcher: The one folder watcher of the host, or `nil` (the default) for no
  ///     watch (``folderWatcher``).
  ///   - mcpServerRegistry: The MCP server registry of the agent, or `nil`
  ///     (the default) for no `mcpServers` tool (``mcpServerRegistry``).
  ///   - marketplaceStores: The marketplace stores of the agent, or `nil` (the
  ///     default) for none (``marketplaceStores``).
  ///   - agentConflictVersions: The source of the conflict versions of the
  ///     agent registry (``agentConflictVersions``). The default is
  ///     `FileVersionConflictSource`.
  public init(
    workingDirectory: URL,
    additionalRoots: [URL] = [],
    configuration: AgentConfiguration,
    clientMCPServers: [FoundationModelsACP.MCPServer] = [],
    settingsFolders: SettingsFolders,
    mode: ToolMode,
    sandboxProbe: SandboxProbe = .live,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    userPresence: UserPresence = .interactive,
    snapshotStore: SnapshotStore? = nil,
    settingsEndpoint: SettingsGraph? = nil,
    modelsEndpoint: ModelsGraph? = nil,
    sessionOperationTools: [SessionOperationMount] = [],
    sessionDirectory: (any SessionDirectory)? = nil,
    transcriptExporter: (any SessionTranscriptExporter)? = nil,
    transcriptMessageSource: (any SessionTranscriptMessageSource)? = nil,
    reasoningEffortHost: (any SessionReasoningEffortHost)? = nil,
    transcriptSearcher: (any SessionQuerySearcher)? = nil,
    sessionSharer: (any SessionSharer)? = nil,
    externalSessionHost: (any ExternalSessionHost)? = nil,
    folderWatcher: FolderWatcher? = nil,
    mcpServerRegistry: MCPServerRegistry? = nil,
    marketplaceStores: MarketplaceStoreTable? = nil,
    agentConflictVersions: any AgentConflictVersionSource = FileVersionConflictSource()
  ) {
    self.workingDirectory = workingDirectory
    self.additionalRoots = additionalRoots
    self.configuration = configuration
    self.clientMCPServers = clientMCPServers
    self.settingsFolders = settingsFolders
    self.toolMode = mode
    self.sandboxProbe = sandboxProbe
    self.environment = environment
    self.userPresence = userPresence
    self.snapshotStore = snapshotStore
    self.settingsEndpoint = settingsEndpoint
    self.modelsEndpoint = modelsEndpoint
    self.sessionOperationTools = sessionOperationTools
    self.sessionDirectory = sessionDirectory
    self.transcriptExporter = transcriptExporter
    self.transcriptMessageSource = transcriptMessageSource
    self.reasoningEffortHost = reasoningEffortHost
    self.transcriptSearcher = transcriptSearcher
    self.sessionSharer = sessionSharer
    self.externalSessionHost = externalSessionHost
    self.folderWatcher = folderWatcher
    self.mcpServerRegistry = mcpServerRegistry
    self.marketplaceStores = marketplaceStores
    self.agentConflictVersions = agentConflictVersions
  }
}
