import FoundationModelsExtras

/// The names and the aliases of the nouns of the `models` tool (D250, D251),
/// each written one time.
///
/// Each table has the names of the catalog contract
/// (`NounAliasTable.makeCatalog(singular:plural:)`): the verbs and the
/// parameters that the resolver of the tool reads. The `models` endpoint does
/// not read them: a GraphQL document is strict, thus an old name of a field
/// fails with a correction (``ModelsGraph/nameHints``).
enum ModelsNouns {
  /// The noun `profile`: one profile file of a layer.
  static let profile = NounAliasTable.makeCatalog(singular: "profile", plural: "profiles")

  /// The noun `model`: the model of one slot of the selected profile.
  static let model = NounAliasTable.makeCatalog(singular: "model", plural: "models")

  /// Each noun of the tool.
  static let all = [profile, model]
}
