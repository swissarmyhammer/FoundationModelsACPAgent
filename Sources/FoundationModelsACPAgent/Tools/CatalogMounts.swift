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
///   ``CatalogGroupCapability``).
///
/// The same instances are the top-level tools of the session, so the model, a snippet, the
/// group and the tunnel read one endpoint of each noun.
///
/// The group `skills` is not here yet: the `skills` tool of the session, which holds the one
/// `skills` endpoint, comes from `AgentEnvironment.make`, and the environment needs the built
/// registry for the tools of its runs. A second `skills` tool would give a second endpoint with
/// its own change log.
struct CatalogMounts: Sendable {
  /// One noun tool of the registry, under its noun.
  struct OperationMount: Sendable {
    /// The noun, which is the name of the tool.
    let noun: String

    /// The noun tool.
    let tool: any OperationDescribing
  }

  /// The noun tools with tool operations: `marketplaces` and `mcpServers`.
  var operationTools: [OperationMount] = []

  /// The groups with no noun tool in the registry: `rules`, `agents` and `schedules`.
  var groups: [GraphQLCatalogGroup] = []

  /// The mounts of a session.
  ///
  /// The group of `agents` has the endpoint of the folder of the session, the one endpoint of
  /// its agent registry (`AgentRegistry.agentsGraph()`). Each group gives that one endpoint for
  /// each session id (`GraphQLCatalogGroup.with(endpoint:)`), because the registry serves one
  /// session.
  ///
  /// - Parameters:
  ///   - context: The session: its `rules` tool and the `schedules` endpoint of the process.
  ///   - marketplaces: The `marketplaces` tool of the session, or `nil` for none.
  ///   - mcpServers: The `mcpServers` tool of the session, or `nil` for none.
  ///   - agentRegistry: The loaded agent registry of the session.
  /// - Returns: The mounts.
  /// - Throws: The error of the schema build of the `agents` endpoint.
  static func make(
    context: CatalogContext, marketplaces: MarketplacesTool?, mcpServers: MCPServersTool?,
    agentRegistry: AgentRegistry
  ) throws -> CatalogMounts {
    let nounTools: [(any OperationDescribing)?] = [marketplaces, mcpServers]
    let agents = try agentRegistry.agentsGraph()
    var groups = context.rulesTool?.graphQLGroups ?? []
    groups.append(agents.catalogGroup.with(endpoint: { _ in agents }))
    if let schedules = context.schedulesGraph {
      groups.append(schedules.catalogGroup.with(endpoint: { _ in schedules }))
    }
    return CatalogMounts(
      operationTools: nounTools.compactMap { $0 }.map { OperationMount(noun: $0.name, tool: $0) },
      groups: groups)
  }

  /// Queues each mount in `builder`.
  ///
  /// - Parameter builder: The builder of the registry of the session.
  func queue(in builder: MultiTool.Builder) {
    for mount in operationTools {
      builder.withOperationTool(noun: mount.noun, tool: mount.tool)
    }
    for group in groups {
      builder.withCapability(CatalogGroupCapability(group: group))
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
