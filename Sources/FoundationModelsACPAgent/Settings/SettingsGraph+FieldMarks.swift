import FoundationModelsExtras

extension SettingsGraph {
  /// The marks of the mutations of the endpoint (``EndpointChangeMarks``): each edit of a setting
  /// is a change of the settings files or of the secret store.
  public var fieldMarks: GraphQLFieldMarks {
    Self.endpointFieldMarks
  }

  /// The marks of the root fields of each `settings` endpoint (``fieldMarks``). They read no
  /// store, so the schema-only group gives them too (``schemaOnlyGroup()``).
  static var endpointFieldMarks: GraphQLFieldMarks {
    EndpointChangeMarks.marks(
      tool: Self.endpointName,
      fields: [
        .init(name: "updateSetting", verb: "update", noun: "setting", facts: [.change]),
        .init(name: "clearSetting", verb: "clear", noun: "setting", facts: [.change]),
        .init(
          name: "setReasoningEffort", verb: "set", noun: "reasoning effort", facts: [.change]),
      ])
  }
}
