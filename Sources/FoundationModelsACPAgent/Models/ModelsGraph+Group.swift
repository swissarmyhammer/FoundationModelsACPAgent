import FoundationModelsExtras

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
    GraphQLCatalogGroup(
      name: Self.groupName,
      owner: AgentGroupOwner.name,
      noun: ModelsNouns.profile,
      scope: scope,
      form: .catalog,
      sdl: schema,
      standardFields: GraphQLCatalogGroup.standardFields(
        of: ModelsNouns.profile, columns: Self.profileColumns),
      declaredExtraFields: Self.declaredExtraGroupFields,
      nameHints: nameHints,
      feeds: GraphQLCatalogGroup.feeds(ofGroup: Self.groupName),
      fieldMarks: fieldMarks,
      endpoint: { [self] _ in self })
  }
}
