import FoundationModels
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRules

/// The catalog nouns that the registry of a session mounts beside its capabilities (card
/// ^hc9q8th), so that the one GraphQL endpoint `sah` of the model tool `graphql` has the group of
/// each catalog package.
///
/// - A noun tool with tool operations goes in as an operation tool (``operationTools``): the
///   registry gives each tool operation of it a verb of `runCode` and a search entry, and the
///   tool gives its group. Each package declares the exposure of each operation, so an operation
///   that is GraphQL only gets no verb.
/// - A group with no noun tool in the registry goes in as a group only (``groups``,
///   ``CatalogGroupCapability``): `rules`, `profiles`, `marketplaces`, `agents` and `schedules`.
///
/// The same instances are the top-level tools of the session, so the model, a snippet, the
/// group and the tunnel read one endpoint of each noun.
///
/// The `skills` tool is the one tool of the session (``SessionSkillsTool``, card ^z45pcx5): the
/// session makes it before the registry, and the agent environment gets the same tool. A second
/// `skills` tool would give a second endpoint with its own change log.
struct CatalogMounts: Sendable {
  /// The noun tools with tool operations: `mcpServers`, `skills` and `sessions`.
  var operationTools: [SessionOperationMount] = []

  /// The groups with no noun tool in the registry: `rules`, `profiles`, `marketplaces`, `agents`
  /// and `schedules`.
  var groups: [GraphQLCatalogGroup] = []

  /// The tools that the registry mounts as direct-only tools (`Builder.withDirectOnlyTool(_:)`):
  /// the model calls them directly, and they are no verb of `runCode`: `agents`.
  var directOnlyTools: [any OperationDescribing] = []

  /// The mounts of a session.
  ///
  /// The group of `agents` has the endpoint of the folder of the session, the one endpoint of
  /// its agent registry (`AgentRegistry.agentsGraph()`). Each group gives that one endpoint for
  /// each session id (`GraphQLCatalogGroup.with(endpoint:)`), because the registry serves one
  /// session.
  ///
  /// - Parameters:
  ///   - context: The session: its `rules` operations and the `schedules` endpoint of the
  ///     process.
  ///   - parts: The catalog parts of the session: the `marketplaces` endpoint, the
  ///     `mcpServers`, `skills` and `sessions` tools, and the loaded agent registry.
  /// - Returns: The mounts.
  /// - Throws: The error of the schema build of the `agents` endpoint.
  static func make(context: CatalogGroupContext, parts: ToolCatalog.CatalogParts) throws
    -> CatalogMounts
  {
    try make(
      context: context,
      nounTools: [parts.mcpServers, parts.skillsTool.tool, parts.sessions],
      marketplaces: parts.marketplaces, agentRegistry: parts.agentRegistry)
  }

  /// The mounts of a session over its noun tools and its agent registry: the work of
  /// ``make(context:parts:)``. The `doctor` command gives the tools that it makes with no model
  /// (``ToolCatalog/doctorGroups(context:)``).
  ///
  /// - Parameters:
  ///   - context: The session: its `rules` operations and the `schedules` endpoint of the
  ///     process.
  ///   - nounTools: The `mcpServers`, `skills` and `sessions` tools, or `nil` for a tool that
  ///     the session does not have.
  ///   - marketplaces: The `marketplaces` endpoint of the folder of the session, or `nil` for
  ///     none. It has no model tool (Marketplaces step 5): its group is a group only.
  ///   - agentRegistry: The loaded agent registry.
  /// - Returns: The mounts.
  /// - Throws: The error of the schema build of the `agents` endpoint.
  static func make(
    context: CatalogGroupContext,
    nounTools: [(any GraphQLEndpointTool & OperationDescribing)?],
    marketplaces: MarketplacesGraph?,
    agentRegistry: AgentRegistry
  ) throws -> CatalogMounts {
    let agents = try agentRegistry.agentsGraph()
    var groups = context.rulesTool?.graphQLGroups ?? []
    if let marketplaces {
      groups.append(marketplaces.catalogGroup)
    }
    if let models = context.modelsEndpoint {
      groups.append(models.catalogGroup)
    }
    groups.append(agents.catalogGroup.with(endpoint: { _ in agents }))
    if let schedules = context.schedulesGraph {
      groups.append(schedules.catalogGroup.with(endpoint: { _ in schedules }))
    }
    return CatalogMounts(
      operationTools: nounTools.compactMap { $0 }.map {
        SessionOperationMount(noun: $0.name, tool: $0)
      },
      groups: groups)
  }

  /// Queues each mount in `builder`.
  ///
  /// - Parameter builder: The builder of the registry of the session.
  func queue(in builder: MultiTool.Builder) {
    Self.queue(operationTools, in: builder)
    for tool in directOnlyTools {
      builder.withDirectOnlyTool(tool)
    }
    // A direct-only tool owns its noun in `runCode` (`tools.agents.<verb>`), so the group of the
    // same name is only a GraphQL group. Each other group owns its noun, so no registration can
    // take it.
    let ownedNouns = Set(directOnlyTools.map(\.name))
    for group in groups {
      if ownedNouns.contains(group.name) {
        builder.withGraphQLGroup(group)
      } else {
        builder.withCapability(CatalogGroupCapability(group: group))
      }
    }
  }

  /// Queues each operation tool of `mounts` under its noun: the one mount of an operation tool of
  /// the host in the registry of a session, for the session operation tools and for the noun
  /// tools of the catalog.
  ///
  /// - Parameters:
  ///   - mounts: The tools and their nouns.
  ///   - builder: The builder of the registry of the session.
  static func queue(_ mounts: [SessionOperationMount], in builder: MultiTool.Builder) {
    for mount in mounts {
      builder.withOperationTool(noun: mount.noun, tool: mount.tool)
    }
  }
}

/// A capability that gives one GraphQL catalog group to the registry and no tool: the group of a
/// noun whose tool is not in the registry (card ^hc9q8th). It owns the noun of the group, so no
/// other registration can take it, and it renders no verb.
struct CatalogGroupCapability: Capability {
  /// The group.
  let group: GraphQLCatalogGroup

  /// The noun: the name of the group.
  var noun: String { group.name }

  /// No tool: the group has no verb of `runCode`.
  var tools: [any FoundationModels.Tool] { [] }

  /// The one group.
  var graphQLGroups: [GraphQLCatalogGroup] { [group] }
}
