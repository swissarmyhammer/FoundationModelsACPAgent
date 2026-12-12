import FoundationModelsExtras

extension SettingsGraph {
  /// The marks of the mutations of the endpoint (card ^014r33j): each edit of a setting is a
  /// change of the settings files or of the secret store, with no network and no send. A web
  /// API key that an edit stores goes to the secret store; the edit sends it to no address.
  /// Each query and subscription field has a mark that allows each viewer, so the endpoint keeps
  /// its own rule of an untrusted client.
  ///
  /// A model and a child run may run each mutation, as on main before 2026-12-09 (D100 (a); D218
  /// for the effort of the own session): the rule gate checks each one, and the engine refuses a
  /// child run's change of `profile`, `tools.marketplaces` and a template that a later load
  /// applies with `CHILD_RUN` (D193), as before. A secret value never passes (D100 (d)).
  public var fieldMarks: GraphQLFieldMarks {
    Self.endpointFieldMarks
  }

  /// The marks of the root fields of each `settings` endpoint (``fieldMarks``). They read no
  /// store, so the schema-only group gives them too (``schemaOnlyGroup()``).
  static var endpointFieldMarks: GraphQLFieldMarks {
    EndpointChangeMarks.marks(
      tool: Self.endpointName,
      fields: [
        .init(
          name: "updateSetting", verb: "update", noun: "setting", facts: [.change],
          personOnly: false, parentOnly: false),
        .init(
          name: "clearSetting", verb: "clear", noun: "setting", facts: [.change],
          personOnly: false, parentOnly: false),
        .init(
          name: "setReasoningEffort", verb: "set", noun: "reasoning effort", facts: [.change],
          personOnly: false, parentOnly: false),
      ],
      reads: [
        "Query.sections", "Query.setting", "Query.problems", "Query.cursor",
        "Query.reasoningEffort", "Subscription.changes",
      ],
      operationReads: [:])
  }
}
