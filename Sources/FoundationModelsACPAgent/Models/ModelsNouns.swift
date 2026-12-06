import FoundationModelsExtras

/// The names and the aliases of the nouns of the `models` tool and the
/// `models` endpoint (D250, D251), each written one time.
///
/// Each table starts with the names of the catalog contract
/// (`NounAliasTable.makeCatalog(singular:plural:)`), and adds the older names
/// that callers use. A name that the schema does not have matches nothing:
/// the models are read-only, thus the endpoint has no `addModel`.
enum ModelsNouns {
  /// The noun `profile`: one profile file of a layer.
  ///
  /// `deleteProfile` is not an alias of `removeProfile`: it has its own
  /// arguments and its own type, thus it stays its own field, as
  /// `saveProfile` and `profileNotes` do.
  static let profile = {
    var table = NounAliasTable.makeCatalog(singular: "profile", plural: "profiles")
    table.rootFields["Query", default: [:]]["profiles", default: []] += [
      "modelProfiles", "presets",
    ]
    table.rootFields["Mutation", default: [:]]["removeProfile"] = []
    return table
  }()

  /// The noun `model`: the model of one slot of the selected profile.
  static let model = {
    var table = NounAliasTable.makeCatalog(singular: "model", plural: "models")
    table.rootFields["Query", default: [:]]["models", default: []] += ["slots"]
    return table
  }()

  /// Each noun of the endpoint.
  static let all = [profile, model]
}
