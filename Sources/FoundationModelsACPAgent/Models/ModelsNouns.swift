import FoundationModelsExtras

/// The names and the aliases of the nouns of the `models` endpoint (D250, D251),
/// each written one time.
///
/// Each table has the names of the catalog contract
/// (`NounAliasTable.makeCatalog(singular:plural:)`). The group `profiles` reads the names of its
/// fields from them (``ModelsGraph/groupName``). A GraphQL document is strict, thus an old name of
/// a field fails with a correction (``ModelsGraph/nameHints``).
enum ModelsNouns {
  /// The noun `profile`: one profile file of a layer.
  static let profile = NounAliasTable.makeCatalog(singular: "profile", plural: "profiles")

  /// The noun `model`: the model of one slot of the selected profile.
  static let model = NounAliasTable.makeCatalog(singular: "model", plural: "models")

  /// Each noun of the tool.
  static let all = [profile, model]
}
