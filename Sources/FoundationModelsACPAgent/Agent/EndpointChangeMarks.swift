import FoundationModelsExtras

/// The marks of the mutations of an endpoint of the agent, which the pinned `GraphQLGate` of
/// Extras reads: it refuses with `UNMARKED_MUTATION` each mutation field that has no mark with an
/// operation, also when the gate has no check. A mark here carries no rule: it names the
/// operation of the field and its facts, and it says nothing about a caller.
///
/// This file goes with the pin of Extras that has no gate: then each endpoint gives
/// `GraphQLFieldMarks.none`.
enum EndpointChangeMarks {
  /// One mutation field and the operation that does its work.
  struct Field {
    /// The name of the root field of `Mutation`, for example `updateSetting`.
    let name: String

    /// The verb of the operation, for example `update`.
    let verb: String

    /// The noun of the operation, for example `setting`.
    let noun: String

    /// What the operation does.
    let facts: [OperationFact]
  }

  /// The marks of the mutation fields of one endpoint.
  ///
  /// - Parameters:
  ///   - tool: The name of the tool of the operations, the name of the endpoint.
  ///   - fields: The mutation fields.
  /// - Returns: The marks, by the coordinate of each mutation field.
  static func marks(tool: String, fields: [Field]) -> GraphQLFieldMarks {
    GraphQLFieldMarks(
      Dictionary(
        uniqueKeysWithValues: fields.map { field in
          (
            "Mutation.\(field.name)",
            GraphQLFieldMark(
              operations: [
                GraphQLFieldOperation(
                  tool: tool,
                  descriptor: OperationDescriptor(
                    verb: field.verb, noun: field.noun, opString: "\(field.verb) \(field.noun)",
                    description: "The mutation \(field.name) of the endpoint \(tool).",
                    parameters: [], isReadOnly: false, facts: field.facts))
              ],
              parentOnly: false, personOnly: false)
          )
        }))
  }
}
