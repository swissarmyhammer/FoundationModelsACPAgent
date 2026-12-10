import FoundationModelsExtras

/// The field marks of the mutations of an endpoint of the agent that a person changes through
/// the GraphQL tunnel (card ^014r33j).
///
/// A person's mutation gets the same rule checks as the call of a model. A mutation with no
/// mark gets each fact of an action, so the builtin rule `secrets-out` (network and send, with
/// no hint) is a candidate of each edit, and each edit waits for the judge. A mark gives the
/// declared facts of the field: a setting edit is a change, with no network and no send, so no
/// judge runs for it.
///
/// An endpoint with a table of marks must mark each root field: the gate refuses an external
/// viewer on a field with no mark. Each query and subscription field gets a mark with no
/// operation that allows each viewer, so the endpoint keeps its own rule of a viewer, as with
/// no table.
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

    /// `true` when only a person can make the change: a model's call is refused with
    /// `PERSON_ONLY` (Extras `safety-required`: each mutation states it). It states the behaviour
    /// of main before 2026-12-09 (/tmp/sah-shared/model-change-rule.md): no narrowing, no
    /// widening.
    let personOnly: Bool

    /// `true` when a child agent run cannot make the change: the gate refuses it with
    /// `CHILD_RUN`. It states the behaviour of main before 2026-12-09, as ``personOnly`` does.
    let parentOnly: Bool
  }

  /// The marks of the root fields of one endpoint: each mutation field gets one operation of
  /// the endpoint, with its facts, and each query and subscription field gets a mark with no
  /// operation. Each mark allows each viewer, and each mutation mark states its ``Field/personOnly``
  /// and ``Field/parentOnly``.
  ///
  /// - Parameters:
  ///   - tool: The name of the tool of the operations, the name of the endpoint.
  ///   - fields: The mutation fields.
  ///   - reads: The coordinates of the query and subscription fields with no operation, for
  ///     example `Query.setting`.
  ///   - operationReads: The query fields that do the work of one operation of a tool, by their
  ///     coordinates, for example `Query.models` and `list models`. The group check asks each
  ///     operation that a model and GraphQL both reach to have the field that runs it.
  /// - Returns: The marks, by the coordinate of each root field.
  static func marks(
    tool: String, fields: [Field], reads: [String],
    operationReads: [String: GraphQLFieldOperation]
  ) -> GraphQLFieldMarks {
    let readMarks =
      reads.map { ($0, GraphQLFieldMark(operation: nil)) }
      + operationReads.map { ($0.key, GraphQLFieldMark.query(operations: [$0.value])) }
    return GraphQLFieldMarks(
      Dictionary(
        uniqueKeysWithValues: readMarks + fields.map { field in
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
              parentOnly: field.parentOnly, personOnly: field.personOnly)
          )
        }))
  }
}
