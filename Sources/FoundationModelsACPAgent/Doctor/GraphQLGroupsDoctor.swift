import Foundation
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRules

/// The rows of the one GraphQL endpoint `sah` of a working directory, for the `doctor` command
/// (card ^ae15rp3, Part C): the doctor builds the groups of the working directory
/// (``ToolCatalog/doctorGroups(context:)``) and gives them to Multitool's
/// `ComposedGraphQLDoctor`. The rows are a pass for each group, an error when the groups do not
/// compose one schema, and a warning for each group whose part did not build.
public struct GraphQLGroupsDoctor: Doctorable {
  /// Builds the groups of the working directory and the groups that it leaves out.
  private let buildGroups: @Sendable () async -> ToolCatalog.DoctorGroups

  /// What this component is called in the doctor report.
  public let doctorName = ComposedGraphQLDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = ComposedGraphQLDoctor.category

  /// Makes the component.
  ///
  /// - Parameter context: The parts of the working directory that the groups need, with no model.
  public init(context: CatalogGroupContext) {
    buildGroups = { await ToolCatalog.doctorGroups(context: context) }
  }

  /// Makes the component over a build of the groups that the caller gives. A test gives groups
  /// that clash, or groups that the build left out.
  ///
  /// - Parameter buildGroups: Builds the groups and the left-out groups.
  init(buildingGroupsWith buildGroups: @escaping @Sendable () async -> ToolCatalog.DoctorGroups) {
    self.buildGroups = buildGroups
  }

  /// Builds the groups and gives the rows of `ComposedGraphQLDoctor`.
  ///
  /// - Returns: The findings.
  public func runHealthChecks() async -> [HealthCheck] {
    let built = await buildGroups()
    return ComposedGraphQLDoctor.healthChecks(groups: built.groups, leftOutGroups: built.leftOut)
  }
}

extension ToolCatalog {
  /// The groups of the one GraphQL endpoint `sah` that the `doctor` command builds, and the
  /// groups that it leaves out.
  public struct DoctorGroups: Sendable {
    /// The groups that the doctor built.
    public let groups: [GraphQLCatalogGroup]

    /// Each group that the doctor left out, with the reason.
    public let leftOut: [LeftOutGraphQLGroup]

    /// Makes the result of a build.
    ///
    /// - Parameters:
    ///   - groups: The groups that the doctor built.
    ///   - leftOut: Each group that the doctor left out, with the reason.
    init(groups: [GraphQLCatalogGroup], leftOut: [LeftOutGraphQLGroup]) {
      self.groups = groups
      self.leftOut = leftOut
    }
  }

  /// Builds the groups of the one GraphQL endpoint `sah` of a working directory, with no model,
  /// no network and no MCP connect.
  ///
  /// The build is the build of a session (``makeRegistry(context:catalog:)``,
  /// ``CatalogMounts``) over the parts that need no model:
  /// - the configuration of `context` with no MCP server, no shell and no code context, so no
  ///   connect and no child process starts;
  /// - the marketplaces endpoint over a store that does not start, so it reads no remote;
  /// - the `skills` tool with no selection model, the `mcpServers` tool over the settings of the
  ///   folders, the `rules` tool over the rule book of the working directory with a checker
  ///   that has no judge, and the loaded agent registry.
  ///
  /// A group that needs a part of a running agent (sessions, snapshots, schedules) is in the
  /// result only when `context` gives that part, and the kanban group only when `context` gives
  /// its tool: the doctor opens no task board, because an open makes the board of the folder. The
  /// doctor does not report such a group, because no user can correct its absence. A part that
  /// does not build is left out with its error. The build then stops each part that it started.
  ///
  /// - Parameter context: The parts of the working directory.
  /// - Returns: The groups and the groups left out.
  public static func doctorGroups(context: CatalogGroupContext) async -> DoctorGroups {
    var context = context
    context.configuration.tools.mcp = .enabled(servers: [])
    context.configuration.tools.shell = .disabled
    context.configuration.tools.codeContext = .disabled
    var started = StartedSessionParts()
    var leftOut: [LeftOutGraphQLGroup] = []
    func part<Part>(_ name: String, _ make: () async throws -> Part) async -> Part? {
      do {
        return try await make()
      } catch {
        leftOut.append(LeftOutGraphQLGroup(name: name, reason: error.localizedDescription))
        return nil
      }
    }
    let lease = MarketplaceLease(
      of: context.configuration.tools.marketplaces, workingDirectory: context.workingDirectory,
      cacheDirectory: context.settingsFolders.home.skillsMarketplaceCacheDirectory,
      environment: context.environment,
      fetchTimeout: context.configuration.tools.marketplaceFetchTimeout)
    let skills = makeSkillsSource(context: context, marketplaces: lease, sessionAgent: nil)
    started.add(skills)
    let marketplaces = await part(MarketplacesGraph.endpointName) {
      // The doctor reads the schema only: the store of the lease keeps no facts and watches none.
      try MarketplacesGraph(store: lease.store, watchService: HostDotfolderWatch.shared)
    }
    let skillsTool = await part(SkillOutputProtection.skillsToolName) {
      try await AgentEnvironment.makeSkillsTool(
        skills: skills.registry, sandboxProbe: context.sandboxProbe)
    }
    let mcpServers = await part(mcpServersToolName) {
      try makeMCPServersTool(context: context) ?? MCPServersTool(registry: doctorMCPServerRegistry(context))
    }
    let sessions = await part("sessions") { try makeSessionsTool(context: context) }
    if context.rulesTool == nil {
      context.rulesTool = await part(RulesTool.toolName) {
        try await doctorRulesTool(context: context, started: &started)
      }
    }
    let registry = await part(agentsToolName) {
      try await AgentsComposition.loadedAgentRegistry(context: context, marketplaces: lease)
    }
    started.agentRegistry = registry
    var groups: [GraphQLCatalogGroup] = []
    if let registry {
      let built = await part(ComposedGraphQLEndpoint.oneEndpointName) {
        let catalog = try CatalogMounts.make(
          context: context, nounTools: [mcpServers, skillsTool, sessions ?? nil],
          marketplaces: marketplaces, agentRegistry: registry)
        return try await makeRegistry(groupContext: context, catalog: catalog, codeContext: { _ in nil })
      }
      if let built {
        started.add(built)
        groups = built.registry.graphQLGroups
      }
    }
    await started.stop()
    return DoctorGroups(groups: groups, leftOut: leftOut)
  }

  /// The MCP server registry of the doctor: the `tools.mcp` lists of the settings of the folders,
  /// with no secret writer.
  ///
  /// - Parameter context: The parts of the working directory.
  /// - Returns: The registry.
  private static func doctorMCPServerRegistry(_ context: CatalogGroupContext) -> MCPServerRegistry {
    MCPServerRegistry(
      storage: SettingsMCPServerStorage(
        store: SettingsStore(settingsFolders: context.settingsFolders), secrets: nil),
      reservedNames: reservedMCPServerNames, secrets: nil)
  }

  /// The `rules` tool of the doctor: the rule book of the working directory, with a checker that
  /// has no judge and no embedder. The doctor reads the schema of the group, and runs no check.
  ///
  /// - Parameters:
  ///   - context: The parts of the working directory.
  ///   - started: The parts to stop: the book joins it.
  /// - Returns: The tool.
  /// - Throws: The error of the load of the registry, of the book or of the tool.
  private static func doctorRulesTool(
    context: CatalogGroupContext, started: inout StartedSessionParts
  ) async throws -> RulesTool {
    let registry = try await RoutedACPAgent.loadRuleRegistry(
      settingsFolders: context.settingsFolders, watchService: context.dotfolderWatch)
    let book = try await registry.ruleBook(
      for: RuleBookContext(
        sessionKey: RuleFolderWatchDoctor.ruleBookKey, workingFolder: context.workingDirectory,
        agent: nil))
    started.ruleBook = book
    return try RulesTool(
      book: book, checker: RuleChecker(judge: nil, embedder: nil, audit: .lifetimeOfChecker))
  }
}
