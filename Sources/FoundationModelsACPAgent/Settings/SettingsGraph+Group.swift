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
    GraphQLCatalogGroup(
      name: Self.endpointName,
      owner: AgentGroupOwner.name,
      scope: scope,
      form: .graph,
      sdl: schema,
      standardFields: GraphQLCatalogGroup.Fields(),
      extraFields: GraphQLCatalogGroup.Fields(
        query: Self.groupQueryFields, mutation: Self.groupMutationFields),
      nameHints: nameHints,
      feeds: GraphQLCatalogGroup.feeds(ofGroup: Self.endpointName),
      fieldMarks: fieldMarks,
      endpoint: { [self] _ in self })
  }
}
