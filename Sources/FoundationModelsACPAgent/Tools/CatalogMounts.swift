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
/// The group `skills` is not here yet (card ^z45pcx5). The session makes its one `skills` tool
/// before the registry (``SessionSkillsTool``), and the agent environment gets the same tool, so
/// a mount needs no second tool. But the group `skills` of Skills gives a type
/// `EmptyTrashPayload` with the field `missingIDs`, which the shared type of the Trash contract
/// of Extras and the group `agents` do not have. Two definitions of one type stop the composed
/// schema of each session. Skills or Extras must correct the type first.
struct CatalogMounts: Sendable {
  /// The noun tools with tool operations: `marketplaces`, `mcpServers` and `sessions`.
  var operationTools: [SessionOperationMount] = []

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
  ///   - parts: The catalog parts of the session: the `marketplaces`, `mcpServers` and
  ///     `sessions` tools, and the loaded agent registry.
  /// - Returns: The mounts.
  /// - Throws: The error of the schema build of the `agents` endpoint.
  static func make(context: CatalogContext, parts: ToolCatalog.CatalogParts) throws
    -> CatalogMounts
  {
    let nounTools: [(any GraphQLEndpointTool & OperationDescribing)?] = [
      parts.marketplaces, parts.mcpServers, parts.sessions,
    ]
    let agents = try parts.agentRegistry.agentsGraph()
    var groups = context.rulesTool?.graphQLGroups ?? []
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
    for group in groups {
      builder.withCapability(CatalogGroupCapability(group: group))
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
