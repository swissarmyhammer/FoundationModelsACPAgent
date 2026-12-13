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

/// What each builder call of the tool catalog needs: the resolved profile,
/// the other parts of a session with a model, and the parts that the
/// catalog groups need with no model (``groups``, a ``CatalogGroupContext``):
/// the session working directory and its roots, the decoded configuration,
/// the client's per-session MCP servers, the settings folders, the tool
/// mode and the environment of the host. Each property of ``groups`` is
/// also a property of this context.
///
/// The name is `CatalogContext` because Router's `Hosting/` substrate owns
/// the name `ToolContext`.
public struct CatalogContext: Sendable {
  /// The resolved profile the catalog draws its models from.
  ///
  /// Held strongly on purpose: each `RoutedModel` holds
  /// its owning profile weakly, and `makeSession` traps when the profile
  /// was released before the call.
  public let profile: LanguageModelProfile

  /// The settle period of a session that no configuration gave, in seconds: the default of
  /// `tools.settleSeconds` (``ToolsConfiguration/defaultSettleSeconds``). Extras states no
  /// default, so the host states it. The agent takes the value of the configuration; this
  /// default serves the callers that build a surface with no configuration.
  public static let defaultInlineSettleGrace = TimeInterval(ToolsConfiguration.defaultSettleSeconds)

  /// The most corrective retries of a wrong call of a model: no cap. Each wrong call gets its
  /// corrective, because no measurement gives a reason for a cap (card `^kkq0vwz`). Each session,
  /// each restored session and each agent run of this agent gets it.
  public static let correctiveRetryCap: Int? = nil

  /// The receiver of the person notices of this session (``SessionPersonNoticeSink``): a model's
  /// change of an item shows to the person as a notice in the session (D78 (c)). The agent runs of
  /// the session post to it too.
  public let personNoticeSink: any PersonNoticeSink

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

  /// The links that let the agent runs of the surface end for good and restore after a restart
  /// (``AgentRunHost``), or `nil` for a catalog that has no agent.
  public let agentRunHost: AgentRunHost?

  /// The ``CatalogGroupContext/modelsEndpoint`` of ``groups``.
  public var modelsEndpoint: ModelsGraph? { groups.modelsEndpoint }

  /// The parts of the session that the catalog groups need, with no model
  /// (``CatalogGroupContext``).
  public var groups: CatalogGroupContext

  /// The ``CatalogGroupContext/workingDirectory`` of ``groups``.
  public var workingDirectory: URL { groups.workingDirectory }

  /// The ``CatalogGroupContext/additionalRoots`` of ``groups``.
  public var additionalRoots: [URL] { groups.additionalRoots }

  /// The ``CatalogGroupContext/configuration`` of ``groups``.
  public var configuration: AgentConfiguration { groups.configuration }

  /// The ``CatalogGroupContext/clientMCPServers`` of ``groups``.
  public var clientMCPServers: [FoundationModelsACP.MCPServer] { groups.clientMCPServers }

  /// The ``CatalogGroupContext/settingsFolders`` of ``groups``.
  public var settingsFolders: SettingsFolders { groups.settingsFolders }

  /// The ``CatalogGroupContext/toolMode`` of ``groups``.
  public var toolMode: ToolMode { groups.toolMode }

  /// The ``CatalogGroupContext/sandboxProbe`` of ``groups``.
  public var sandboxProbe: SandboxProbe { groups.sandboxProbe }

  /// The ``CatalogGroupContext/environment`` of ``groups``.
  public var environment: [String: String] { groups.environment }

  /// The ``CatalogGroupContext/userPresence`` of ``groups``.
  public var userPresence: UserPresence { groups.userPresence }

  /// The ``CatalogGroupContext/snapshotStore`` of ``groups``.
  public var snapshotStore: SnapshotStore? { groups.snapshotStore }

  /// The ``CatalogGroupContext/settingsEndpoint`` of ``groups``.
  public var settingsEndpoint: SettingsGraph? { groups.settingsEndpoint }

  /// The ``CatalogGroupContext/sessionOperationTools`` of ``groups``.
  public var sessionOperationTools: [SessionOperationMount] { groups.sessionOperationTools }

  /// The ``CatalogGroupContext/sessionDirectory`` of ``groups``.
  public var sessionDirectory: (any SessionDirectory)? { groups.sessionDirectory }

  /// The ``CatalogGroupContext/transcriptExporter`` of ``groups``.
  public var transcriptExporter: (any SessionTranscriptExporter)? { groups.transcriptExporter }

  /// The ``CatalogGroupContext/reasoningEffortHost`` of ``groups``.
  public var reasoningEffortHost: (any SessionReasoningEffortHost)? { groups.reasoningEffortHost }

  /// The ``CatalogGroupContext/transcriptMessageSource`` of ``groups``.
  public var transcriptMessageSource: (any SessionTranscriptMessageSource)? {
    groups.transcriptMessageSource
  }

  /// The ``CatalogGroupContext/transcriptSearcher`` of ``groups``.
  public var transcriptSearcher: (any SessionQuerySearcher)? { groups.transcriptSearcher }

  /// The ``CatalogGroupContext/sessionSharer`` of ``groups``.
  public var sessionSharer: (any SessionSharer)? { groups.sessionSharer }

  /// The ``CatalogGroupContext/externalSessionHost`` of ``groups``.
  public var externalSessionHost: (any ExternalSessionHost)? { groups.externalSessionHost }

  /// The ``CatalogGroupContext/folderWatcher`` of ``groups``.
  public var folderWatcher: FolderWatcher? { groups.folderWatcher }

  /// The ``CatalogGroupContext/dotfolderWatch`` of ``groups``.
  public var dotfolderWatch: DotfolderWatchService? { groups.dotfolderWatch }

  /// The ``CatalogGroupContext/mcpServerRegistry`` of ``groups``.
  public var mcpServerRegistry: MCPServerRegistry? { groups.mcpServerRegistry }

  /// The ``CatalogGroupContext/marketplaceStores`` of ``groups``.
  var marketplaceStores: MarketplaceStoreTable? { groups.marketplaceStores }

  /// The ``CatalogGroupContext/agentConflictVersions`` of ``groups``.
  public var agentConflictVersions: any AgentConflictVersionSource { groups.agentConflictVersions }

  /// The ``CatalogGroupContext/ruleGate`` of ``groups``.
  var ruleGate: RuleGate? {
    get { groups.ruleGate }
    set { groups.ruleGate = newValue }
  }

  /// The ``CatalogGroupContext/rulesTool`` of ``groups``.
  var rulesTool: RulesTool? {
    get { groups.rulesTool }
    set { groups.rulesTool = newValue }
  }

  /// The ``CatalogGroupContext/schedulesGraph`` of ``groups``.
  var schedulesGraph: SchedulesGraph? {
    get { groups.schedulesGraph }
    set { groups.schedulesGraph = newValue }
  }

  /// The ``CatalogGroupContext/mcpHTTPConfiguration`` of ``groups``.
  var mcpHTTPConfiguration: MCPComposition.HTTPConfiguration {
    get { groups.mcpHTTPConfiguration }
    set { groups.mcpHTTPConfiguration = newValue }
  }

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
  ///   - externalSessionHost: The host of the external sessions of other agents, or `nil` (the
  ///     default) for none (``externalSessionHost``).
  ///   - folderWatcher: The one folder watcher of the host, or `nil` (the default) for no
  ///     watch (``folderWatcher``).
  ///   - modelsEndpoint: The `models` endpoint of the agent, or `nil` (the
  ///     default) for no `profiles` group (``modelsEndpoint``).
  ///   - mcpServerRegistry: The MCP server registry of the agent, or `nil`
  ///     (the default) for no `mcpServers` tool (``mcpServerRegistry``).
  ///   - marketplaceStores: The marketplace stores of the agent, or `nil` (the
  ///     default) for none (``marketplaceStores``).
  ///   - agentConflictVersions: The source of the conflict versions of the
  ///     agent registry (``agentConflictVersions``). The default is
  ///     `FileVersionConflictSource`.
  ///   - personNoticeSink: The receiver of the person notices of the session
  ///     (``personNoticeSink``). It has no default: a host that forgot it would show no notice.
  ///     A catalog with no person states `DroppingPersonNoticeSink()`.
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
    transcriptMessageSource: (any SessionTranscriptMessageSource)? = nil,
    reasoningEffortHost: (any SessionReasoningEffortHost)? = nil,
    transcriptSearcher: (any SessionQuerySearcher)? = nil,
    sessionSharer: (any SessionSharer)? = nil,
    externalSessionHost: (any ExternalSessionHost)? = nil,
    folderWatcher: FolderWatcher? = nil,
    modelsEndpoint: ModelsGraph? = nil,
    mcpServerRegistry: MCPServerRegistry? = nil,
    marketplaceStores: MarketplaceStoreTable? = nil,
    agentConflictVersions: any AgentConflictVersionSource = FileVersionConflictSource(),
    personNoticeSink: any PersonNoticeSink
  ) {
    groups = CatalogGroupContext(
      workingDirectory: workingDirectory,
      additionalRoots: additionalRoots,
      configuration: configuration,
      clientMCPServers: clientMCPServers,
      settingsFolders: settingsFolders,
      mode: mode,
      sandboxProbe: sandboxProbe,
      environment: environment,
      userPresence: userPresence,
      snapshotStore: snapshotStore,
      settingsEndpoint: settingsEndpoint,
      modelsEndpoint: modelsEndpoint,
      sessionOperationTools: sessionOperationTools,
      sessionDirectory: sessionDirectory,
      transcriptExporter: transcriptExporter,
      transcriptMessageSource: transcriptMessageSource,
      reasoningEffortHost: reasoningEffortHost,
      transcriptSearcher: transcriptSearcher,
      sessionSharer: sessionSharer,
      externalSessionHost: externalSessionHost,
      folderWatcher: folderWatcher,
      mcpServerRegistry: mcpServerRegistry,
      marketplaceStores: marketplaceStores,
      agentConflictVersions: agentConflictVersions)
    self.profile = profile
    self.personNoticeSink = personNoticeSink
    self.inlineSettleGrace = inlineSettleGrace
    self.agentRunHost = agentRunHost
  }
}
