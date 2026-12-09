import FoundationModelsExtras

extension SettingsGraph {
  /// The marks of the mutations of the endpoint (card ^014r33j): each edit of a setting is a
  /// change of the settings files or of the secret store, with no network and no send. A web
  /// API key that an edit stores goes to the secret store; the edit sends it to no address.
  /// Each query and subscription field has a mark that allows each viewer, so the endpoint keeps
  /// its own rule of an untrusted client.
  public var fieldMarks: GraphQLFieldMarks {
    EndpointChangeMarks.marks(
      tool: Self.endpointName,
      fields: [
        .init(name: "updateSetting", verb: "update", noun: "setting", facts: [.change]),
        .init(name: "clearSetting", verb: "clear", noun: "setting", facts: [.change]),
        .init(
          name: "setReasoningEffort", verb: "set", noun: "reasoning effort", facts: [.change]),
      ],
      reads: [
        "Query.sections", "Query.setting", "Query.problems", "Query.cursor",
        "Query.reasoningEffort", "Subscription.changes",
      ])
  }
}
