import FoundationModelsExtras
import Operations

extension ModelsGraph {
  /// The marks of the mutations of the endpoint (card ^014r33j): each change of a profile file
  /// is a change of the profiles folder, with no network and no send. A remove also deletes the
  /// file. Each query and subscription field has a mark that allows each viewer, so the
  /// endpoint keeps its own rule of a viewer.
  ///
  /// A model may change a profile, as on main before 2026-12-09; a child run may not: the
  /// profiles are configuration of the user, and the engine refused a child run with `CHILD_RUN`
  /// (D193). The marks state the same, so the gate refuses the child run first.
  public var fieldMarks: GraphQLFieldMarks {
    Self.endpointFieldMarks
  }

  /// The marks of the root fields of each `models` endpoint (``fieldMarks``). They read no
  /// store, so the schema-only group gives them too (``schemaOnlyGroup()``).
  static var endpointFieldMarks: GraphQLFieldMarks {
    EndpointChangeMarks.marks(
      tool: Self.endpointName,
      fields: [
        .init(
          name: "addProfile", verb: "add", noun: "profile", facts: [.change], personOnly: false,
          parentOnly: true),
        .init(
          name: "updateProfile", verb: "update", noun: "profile", facts: [.change],
          personOnly: false, parentOnly: true),
        .init(
          name: "saveProfile", verb: "save", noun: "profile", facts: [.change], personOnly: false,
          parentOnly: true),
        .init(
          name: "removeProfile", verb: "remove", noun: "profile", facts: [.change, .delete],
          personOnly: false, parentOnly: true),
      ],
      reads: [
        "Query.diagnostics", "Query.profiles", "Query.profile", "Query.profileNotes",
        "Query.cursor", "Subscription.changes",
      ],
      operationReads: ["Query.models": Self.listModelsOperation])
  }

  /// The operation `list models` of the `models` tool, which the query `models` runs: the
  /// group check of Extras asks each operation that both a model and GraphQL reach to have the
  /// field that runs it.
  static let listModelsOperation = GraphQLFieldOperation(
    tool: endpointName,
    descriptor: OperationDescriptor.descriptors(
      of: [AnyOperation<ModelsToolContext>(ListModels.self)],
      resolver: OperationResolver(nouns: ModelsNouns.all)
    )[0])
}
