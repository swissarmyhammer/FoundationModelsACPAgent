import FoundationModelsExtras

extension ModelsGraph {
  /// The marks of the mutations of the endpoint (card ^014r33j): each change of a profile file
  /// is a change of the profiles folder, with no network and no send. A remove also deletes the
  /// file. Each query and subscription field has a mark that allows each viewer, so the
  /// endpoint keeps its own rule of a viewer.
  public var fieldMarks: GraphQLFieldMarks {
    EndpointChangeMarks.marks(
      tool: Self.endpointName,
      fields: [
        .init(name: "addProfile", verb: "add", noun: "profile", facts: [.change]),
        .init(name: "updateProfile", verb: "update", noun: "profile", facts: [.change]),
        .init(name: "saveProfile", verb: "save", noun: "profile", facts: [.change]),
        .init(name: "removeProfile", verb: "remove", noun: "profile", facts: [.change, .delete]),
      ],
      reads: [
        "Query.diagnostics", "Query.profiles", "Query.profile", "Query.profileNotes",
        "Query.models", "Query.cursor", "Subscription.changes",
      ])
  }
}
