import FoundationModelsExtras

/// The group `settings` of the one endpoint `sah` (step 5, card ^4gj3a0j; the names of the
/// contract of 2026-12-10, card ^n4dje4q).
///
/// Each field of the group delegates to a root field of this endpoint, thus the endpoint, its
/// resolvers and its golden do not change. The group is no catalog: a setting is a key of the
/// settings files, which a person does not add or trash, so its form is `graph`. The data changes,
/// so the group has the feed `settingsChanged` and `cursor`.
extension SettingsGraph {
  /// The fields of the group in `Query`, by the name in the group, with the root field of the
  /// endpoint. By the naming rule, a field on the noun `setting` drops the noun (`setting` →
  /// `show`); `problems` is the standard `diagnostics`; a field on another noun keeps its name.
  static let groupQueryFields = [
    GraphQLCatalogGroup.Standard.show: "setting",
    GraphQLCatalogGroup.Standard.diagnostics: "problems",
    "sections": "sections",
    "reasoningEffort": "reasoningEffort",
    GraphQLCatalogGroup.Standard.cursor: GraphQLCatalogGroup.Standard.cursor,
  ]

  /// The fields of the group in `Mutation`, by the name in the group, with the root field of the
  /// endpoint: `updateSetting` → `update` and `clearSetting` → `clear` drop the noun `setting`;
  /// `setReasoningEffort` is on another noun and keeps its name.
  static let groupMutationFields = [
    GraphQLCatalogGroup.Standard.update: "updateSetting",
    "clear": "clearSetting",
    "setReasoningEffort": "setReasoningEffort",
  ]

  /// The group of this endpoint, with its marks (``fieldMarks``).
  ///
  /// The group gives this endpoint for each session: the settings have the server scope, and a
  /// call reads the folder of its session from its own arguments.
  public var catalogGroup: GraphQLCatalogGroup {
    Self.group(sdl: schema, endpoint: { [self] _ in self })
  }

  /// The group of the endpoint with no store (step 5, card ^4gj3a0j): the same schema, field
  /// marks, fields, feeds and name hints as ``catalogGroup``. The agent composes the start schema
  /// of `sah` from it before a session exists. It opens no store, starts no task and reads no
  /// file. Its endpoint answers the schema and refuses each call with `STORE_NOT_BOUND`: the agent
  /// binds its own endpoint at the call (``StartComposition``).
  ///
  /// - Returns: The group.
  /// - Throws: An error of the schema builder.
  public static func schemaOnlyGroup() throws -> GraphQLCatalogGroup {
    let sdl = try SettingsGraphAPI.schemaText()
    let endpoint = SchemaOnlyGraphQLEndpoint(
      name: endpointName, version: schemaVersion, scope: endpointScope, schema: sdl,
      fieldMarks: endpointFieldMarks, nameHints: endpointNameHints)
    return group(sdl: sdl, endpoint: { _ in endpoint })
  }

  /// Makes the group. The live group and the schema-only group come from here.
  ///
  /// - Parameters:
  ///   - sdl: The schema of the endpoint.
  ///   - endpoint: Gives the endpoint for the id of a session, or for `nil`.
  /// - Returns: The group.
  private static func group(
    sdl: String, endpoint: @escaping @Sendable (String?) -> any GraphQLEndpoint
  ) -> GraphQLCatalogGroup {
    GraphQLCatalogGroup(
      name: endpointName,
      owner: AgentGroupOwner.name,
      scope: endpointScope,
      form: .graph,
      sdl: sdl,
      standardFields: GraphQLCatalogGroup.Fields(),
      extraFields: GraphQLCatalogGroup.Fields(
        query: groupQueryFields, mutation: groupMutationFields),
      nameHints: endpointNameHints,
      feeds: GraphQLCatalogGroup.feeds(ofGroup: endpointName),
      fieldMarks: endpointFieldMarks,
      endpoint: endpoint)
  }
}
