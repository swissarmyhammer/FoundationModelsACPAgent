import FoundationModelsExtras
import GraphQL

/// The group `profiles` of the one endpoint `sah`, over the `models` endpoint (step 5, card
/// ^4gj3a0j; the names of the contract of 2026-12-10, card ^6c6gtmb).
///
/// Each field of the group delegates to a root field of this endpoint, thus the endpoint, its
/// resolvers and its golden do not change. A profile is an item of a catalog: a person adds, saves
/// and removes a profile file. The noun has findings and no Trash, so its standard fields are
/// `list`, `show`, `diagnostics`, `cursor`, `add`, `update` and `remove`; `remove` deletes the
/// file. The feed is `profilesChanged`.
extension ModelsGraph {
  /// The name of the group.
  static let groupName = ModelsNouns.profile.plural

  /// The columns of the noun `profile` in the group: its findings. The noun has no Trash.
  static let profileColumns: Set<GraphQLCatalogColumn> = [.diagnostics]

  /// The declared fields of the group that are not standard (the naming rule):
  /// `saveProfile` is a verb on the noun `profile`, so its name in the group is `save`;
  /// `profileNotes` and `models` are not a verb and a noun, so each keeps the name of its root
  /// field.
  static let declaredExtraGroupFields = [
    GraphQLCatalogGroup.ExtraField(
      root: .mutation, packageField: "saveProfile", verb: "save",
      noun: ModelsNouns.profile.singular),
    GraphQLCatalogGroup.ExtraField(root: .query, packageField: "profileNotes"),
    GraphQLCatalogGroup.ExtraField(root: .query, packageField: "models"),
  ]

  /// The group of this endpoint, with its marks (``fieldMarks``).
  ///
  /// The group gives this endpoint for each session: the profiles have the server scope.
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
  /// - Throws: The error of the schema builder.
  public static func schemaOnlyGroup() throws -> GraphQLCatalogGroup {
    let sdl = printSchema(schema: try ModelsGraphAPI.builtSchema.get().schema)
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
      name: groupName,
      owner: AgentGroupOwner.name,
      noun: ModelsNouns.profile,
      scope: endpointScope,
      form: .catalog,
      sdl: sdl,
      standardFields: GraphQLCatalogGroup.standardFields(
        of: ModelsNouns.profile, columns: profileColumns),
      declaredExtraFields: declaredExtraGroupFields,
      nameHints: endpointNameHints,
      feeds: GraphQLCatalogGroup.feeds(ofGroup: groupName),
      fieldMarks: endpointFieldMarks,
      endpoint: endpoint)
  }
}
