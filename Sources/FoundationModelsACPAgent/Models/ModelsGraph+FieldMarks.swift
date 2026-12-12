import FoundationModelsExtras

extension ModelsGraph {
  /// The marks of the mutations of the endpoint (``EndpointChangeMarks``): each change of a
  /// profile file is a change of the profiles folder. A remove also deletes the file.
  public var fieldMarks: GraphQLFieldMarks {
    Self.endpointFieldMarks
  }

  /// The marks of the root fields of each `models` endpoint (``fieldMarks``). They read no
  /// store, so the schema-only group gives them too (``schemaOnlyGroup()``).
  static var endpointFieldMarks: GraphQLFieldMarks {
    EndpointChangeMarks.marks(
      tool: Self.endpointName,
      fields: [
        .init(name: "addProfile", verb: "add", noun: "profile", facts: [.change]),
        .init(name: "updateProfile", verb: "update", noun: "profile", facts: [.change]),
        .init(name: "saveProfile", verb: "save", noun: "profile", facts: [.change]),
        .init(name: "removeProfile", verb: "remove", noun: "profile", facts: [.change, .delete]),
      ])
  }
}
