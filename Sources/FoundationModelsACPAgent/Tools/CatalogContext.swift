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

/// What each builder call of the tool catalog needs: the
/// session working directory, the session's additional roots, the decoded
/// configuration, the resolved profile, the client's per-session MCP
/// servers, the settings folders of the host, the tool mode of the host,
/// and the environment of the host.
///
/// The name is `CatalogContext` because Router's `Hosting/` substrate owns
/// the name `ToolContext`.
public struct CatalogContext: Sendable {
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
  public let configuration: AgentConfiguration

  /// The resolved profile the catalog draws its models from.
  ///
  /// Held strongly on purpose: each `RoutedModel` holds
  /// its owning profile weakly, and `makeSession` traps when the profile
  /// was released before the call.
  public let profile: LanguageModelProfile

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

  /// The settle period of each session that this agent makes: the
  /// settle period of the Router session, `ToolMount.defaultInlineSettleGrace`.
  public static let defaultInlineSettleGrace: TimeInterval = ToolMount.defaultInlineSettleGrace

  /// The settle period of the sessions of this surface, in seconds: how
  /// long a background call, for example `start agent`, waits for its own
  /// work before it gives the pending envelope.
  ///
  /// This is the one source of the value. The surface gives it to
  /// `AgentEnvironment.make(inlineSettleGrace:)`, thus to the session of
  /// each agent run, and keeps it as ``SessionSurface/inlineSettleGrace``.
  /// The root session takes it from there through
  /// `RoutedLLM.makeBudgetedSession(...inlineSettleGrace:)`.
  public let inlineSettleGrace: TimeInterval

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

  /// The links that let the agent runs of the surface end for good and restore after a restart
  /// (``AgentRunHost``), or `nil` for a catalog that has no agent.
  public let agentRunHost: AgentRunHost?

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
  /// host. The `sessions` tool gives it to the `list external sessions`, `read external session`
  /// and `continue external session` operations and to the external session fields of the
  /// `sessions` endpoint. With no host, they give `EXTERNAL_SESSIONS_UNAVAILABLE`.
  public let externalSessionHost: (any ExternalSessionHost)?

  /// The sessions of each client now (the connection table of the agent),
  /// or `nil` for a catalog that has no agent. The `sessions` tool and the
  /// `snapshots` capability give it to their endpoints, which check the
  /// access of an external client at each event of a subscription: a client
  /// that lost a session by a take gets no more of its changes.
  public let sessionAccessSource: (any SessionAccessSource)?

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

  /// The `models` endpoint of the agent (``RoutedACPAgent/modelsEndpoint``),
  /// or `nil` for a catalog that has no agent. With an endpoint, the session
  /// gets a top-level `models` tool over it.
  public let modelsEndpoint: ModelsGraph?

  /// The MCP server registry of the agent (``RoutedACPAgent/mcpServerRegistry``),
  /// or `nil` for no `mcpServers` tool. The tool adds, edits, removes and
  /// turns on or off one server of `tools.mcp` at a time.
  public let mcpServerRegistry: MCPServerRegistry?

  /// The marketplace stores of the agent, or `nil` for a catalog that has no
  /// agent. With a table, the skills, the agents and the `marketplaces` tool of
  /// the session use the store of its working directory. With no table, the
  /// session reads the list of its configuration, and has no `marketplaces` tool.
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

  /// The `rules` tool of the session over its rule book, or `nil` for a
  /// catalog with no rules. The registry gives its group `rules` to the one
  /// GraphQL endpoint `sah` of the session (card ^hc9q8th). The session
  /// composition sets it with ``ruleGate``.
  var rulesTool: RulesTool?

  /// The `schedules` endpoint of the process, or `nil` for a host with no
  /// scheduler. The registry gives its group `schedules` to the one GraphQL
  /// endpoint `sah` of the session (card ^hc9q8th).
  var schedulesGraph: SchedulesGraph?

  /// The time that the connect of one MCP server of the session can take, or `nil` for no limit
  /// (``MCPComposition/connectTimeLimit``). Only a test changes it.
  var mcpConnectTimeLimit: Duration? = MCPComposition.connectTimeLimit

  /// Makes a catalog context.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - additionalRoots: The session's additional roots, in order.
  ///     Defaults to none.
  ///   - configuration: The decoded configuration.
  ///   - profile: The resolved profile, retained by this context.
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
  ///   - inlineSettleGrace: The settle period of the sessions of the
  ///     surface, in seconds. Defaults to ``defaultInlineSettleGrace``.
  ///   - userPresence: Whether a user can answer the questions of the
  ///     sessions (``userPresence``). Defaults to `.interactive`.
  ///   - snapshotStore: The snapshot store of the agent, or `nil` (the
  ///     default) for no `snapshots` capability (``snapshotStore``).
  ///   - settingsEndpoint: The one `settings` endpoint of the agent, or
  ///     `nil` (the default) for no `settings` tool (``settingsEndpoint``).
  ///   - agentRunHost: The links of the agent runs to the host, or `nil` (the default) for runs
  ///     that mark nothing and cannot restore (``agentRunHost``).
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
  ///   - folderWatcher: The one folder watcher of the host, or `nil` (the default) for no
  ///     watch (``folderWatcher``).
  ///   - sessionAccessSource: The sessions of each client now, or `nil` (the
  ///     default) for no access check of a subscription (``sessionAccessSource``).
  ///   - modelsEndpoint: The `models` endpoint of the agent, or `nil` (the
  ///     default) for no `models` tool (``modelsEndpoint``).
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
    profile: LanguageModelProfile,
    clientMCPServers: [FoundationModelsACP.MCPServer] = [],
    settingsFolders: SettingsFolders,
    mode: ToolMode,
    sandboxProbe: SandboxProbe = .live,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    inlineSettleGrace: TimeInterval = CatalogContext.defaultInlineSettleGrace,
    userPresence: UserPresence = .interactive,
    snapshotStore: SnapshotStore? = nil,
    settingsEndpoint: SettingsGraph? = nil,
    agentRunHost: AgentRunHost? = nil,
    sessionOperationTools: [SessionOperationMount] = [],
    sessionDirectory: (any SessionDirectory)? = nil,
    transcriptExporter: (any SessionTranscriptExporter)? = nil,
    transcriptSearcher: (any SessionQuerySearcher)? = nil,
    sessionSharer: (any SessionSharer)? = nil,
    externalSessionHost: (any ExternalSessionHost)? = nil,
    sessionAccessSource: (any SessionAccessSource)? = nil,
    folderWatcher: FolderWatcher? = nil,
    modelsEndpoint: ModelsGraph? = nil,
    mcpServerRegistry: MCPServerRegistry? = nil,
    marketplaceStores: MarketplaceStoreTable? = nil,
    agentConflictVersions: any AgentConflictVersionSource = FileVersionConflictSource()
  ) {
    self.agentConflictVersions = agentConflictVersions
    self.marketplaceStores = marketplaceStores
    self.modelsEndpoint = modelsEndpoint
    self.mcpServerRegistry = mcpServerRegistry
    self.sessionOperationTools = sessionOperationTools
    self.sessionDirectory = sessionDirectory
    self.sessionAccessSource = sessionAccessSource
    self.folderWatcher = folderWatcher
    self.transcriptExporter = transcriptExporter
    self.transcriptSearcher = transcriptSearcher
    self.sessionSharer = sessionSharer
    self.externalSessionHost = externalSessionHost
    self.agentRunHost = agentRunHost
    self.snapshotStore = snapshotStore
    self.settingsEndpoint = settingsEndpoint
    self.workingDirectory = workingDirectory
    self.additionalRoots = additionalRoots
    self.configuration = configuration
    self.profile = profile
    self.clientMCPServers = clientMCPServers
    self.settingsFolders = settingsFolders
    self.toolMode = mode
    self.sandboxProbe = sandboxProbe
    self.environment = environment
    self.inlineSettleGrace = inlineSettleGrace
    self.userPresence = userPresence
  }
}
