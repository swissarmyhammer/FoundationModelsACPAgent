import FoundationModelsAgents
import FoundationModelsCodeContext
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRouter
import FoundationModelsRules
import FoundationModelsSkills
import Synchronization

/// The start schema of the one endpoint `sah` (step 5, card ^4gj3a0j; the coordinator's decision
/// on card ^s7rg5cv).
///
/// The agent composes it one time, before a session exists, from the schema-only group of each
/// package (``libraryGroups(toolMode:)``) and of each session tool factory
/// (``SessionToolFactory/schemaOnlyGroup``). Thus the schema does not change with the live
/// sessions, a call with no session that selects a field of a session-folder group gets the coded
/// `SESSION_REQUIRED` of the composer and not "unknown field", and the app sees the full schema
/// with no session. The host keeps no list of group names: each name comes from a group.
///
/// No group of this schema holds a store. The endpoint resolver of each group takes the live
/// group of the same name from the groups of the call (``CallGroups``), which the agent binds at
/// the call: the groups of the session of the call, and the groups of the agent itself. A group
/// that the call does not bind keeps its schema-only endpoint, which refuses the call with
/// `STORE_NOT_BOUND`.
struct StartComposition: Sendable {
  /// The groups of the schema, each with the endpoint resolver of ``bound(_:)``.
  let groups: [GraphQLCatalogGroup]

  /// The one endpoint `sah` over ``groups``. Its gate refuses each group: each call states its
  /// own gate (`ComposedGraphQLEndpoint.with(session:gate:)`).
  let endpoint: ComposedGraphQLEndpoint

  /// The gate of the composed endpoint when no call states one: the session has no group, so
  /// each group selection gets `UNKNOWN_GROUP`. A call never runs on it (it fails closed).
  private static let refusingGate = ComposedGraphQLGate(sessionGroups: [])

  /// Composes the start schema.
  ///
  /// - Parameters:
  ///   - toolMode: The tool mode of the agent: the `skills` group has `runScript` only in
  ///     ``FoundationModelsExtras/ToolMode/open``.
  ///   - factories: The session tool factories of the agent. Each factory with a schema-only
  ///     group adds that group.
  /// - Throws: An error of a schema builder, or a `GraphQLCompositionError` when the groups do
  ///   not compose one schema.
  init(toolMode: ToolMode, factories: [SessionToolFactory]) throws {
    let schemaOnly =
      try Self.libraryGroups(toolMode: toolMode) + factories.compactMap(\.schemaOnlyGroup)
    groups = schemaOnly.map(Self.bound(_:))
    endpoint = try ComposedGraphQLEndpoint(groups: groups, gate: Self.refusingGate)
  }

  /// The schema-only group of each package that the library links, and of the two groups of the
  /// agent itself (`settings` and `profiles`), and the `elicitations` group of the Router directory.
  ///
  /// - Parameter toolMode: The tool mode of the agent.
  /// - Returns: The groups, each with an endpoint that refuses each call.
  /// - Throws: An error of a schema builder.
  static func libraryGroups(toolMode: ToolMode) throws -> [GraphQLCatalogGroup] {
    try libraryGroupCache.withLock { cache in
      if let groups = cache[toolMode] {
        return groups
      }
      let groups = try makeLibraryGroups(toolMode: toolMode)
      cache[toolMode] = groups
      return groups
    }
  }

  /// The schema-only groups of ``libraryGroups(toolMode:)``, by tool mode. The GraphQL library
  /// never frees a schema that it builds, and each group builds one. A group is a value with no
  /// store and no session, so the agents of the process share the groups of a mode, and the
  /// memory of the process does not grow with each agent (card ^68jh0c1).
  private static let libraryGroupCache = Mutex<[ToolMode: [GraphQLCatalogGroup]]>([:])

  /// Builds the schema-only group of each package that the library links.
  ///
  /// - Parameter toolMode: The tool mode of the agent.
  /// - Returns: The groups.
  /// - Throws: An error of a schema builder.
  private static func makeLibraryGroups(toolMode: ToolMode) throws -> [GraphQLCatalogGroup] {
    [
      try AgentsGraph.schemaOnlyGroup(), try SchedulesGraph.schemaOnlyGroup(),
      try SkillsGraph.schemaOnlyGroup(mode: toolMode), try RulesGraph.schemaOnlyGroup(),
      try MarketplacesGraph.schemaOnlyGroup(), try CodeContextGraph.schemaOnlyGroup(),
      try FilesGraph.schemaOnlyGroup(), try SessionsGraph.schemaOnlyGroup(),
      try SnapshotsGraph.schemaOnlyGroup(), try MCPServersGraph.schemaOnlyGroup(),
      try GitGraph.schemaOnlyGroup(), try EnvironmentGraph.schemaOnlyGroup(),
      try SettingsGraph.schemaOnlyGroup(), try ModelsGraph.schemaOnlyGroup(),
      try ElicitationsGraph.schemaOnlyGroup(),
    ]
  }

  /// Gives a schema-only group the endpoint resolver of a call: the endpoint of the live group of
  /// the same name in ``CallGroups/current``, or the schema-only endpoint when the call binds no
  /// such group.
  ///
  /// - Parameter group: The schema-only group.
  /// - Returns: The group, with each other value the same.
  static func bound(_ group: GraphQLCatalogGroup) -> GraphQLCatalogGroup {
    let name = group.name
    return group.with { session in
      CallGroups.current?.group(named: name)?.endpoint(session) ?? group.endpoint(session)
    }
  }
}

/// The live groups that one call of the start composition reaches (step 5, card ^4gj3a0j): the
/// agent binds them at the call, in the task of the call, so that the endpoint resolver of each
/// group of ``StartComposition`` takes the store of that call. The composer resolves the endpoint
/// of each group in the task of the call, before any group runs.
struct CallGroups: Sendable {
  /// The groups of the current call, or `nil` outside a call.
  @TaskLocal static var current: CallGroups?

  /// The live groups, in the order of their precedence: the first group of a name wins.
  let groups: [GraphQLCatalogGroup]

  /// The live group of a name.
  ///
  /// - Parameter name: The name of the group.
  /// - Returns: The first group with the name, or `nil` when the call binds none.
  func group(named name: String) -> GraphQLCatalogGroup? {
    groups.first { group in group.name == name }
  }
}

/// A refusal of a change of the start schema of `sah` (step 5, card ^4gj3a0j).
enum StartCompositionError: CodedError, Hashable {
  /// A session tool factory came after the agent bound its first connection. A client read the
  /// schema at `initialize`, so the schema must not change.
  case registrationAfterFirstConnection

  /// The code of the refusal.
  var code: String {
    switch self {
    case .registrationAfterFirstConnection: "START_SCHEMA_CLOSED"
    }
  }

  /// What is wrong, and what the host can do.
  var message: String {
    switch self {
    case .registrationAfterFirstConnection:
      "A session tool factory came after the first connection, and the schema of sah does not change "
        + "after a client saw it. Register each factory before the agent serves a connection."
    }
  }
}
