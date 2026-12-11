import Foundation
import FoundationModelsExtras
import FoundationModelsRules

/// The rule check of a GraphQL field, which gives the rule gate the files of the field with each
/// symbolic link resolved (``RuleFileArguments``).
///
/// It is the field check of each way to a marked field: the model tool `graphql`,
/// `tools.graphql` inside a snippet, the tunnel and the `settings` tool.
struct RuleFileFieldCheck: GraphQLFieldCheck {
  /// The rule gate of the call.
  let gate: RuleGate

  /// Checks one field with an operation. A field whose files cannot be read has each fact of an
  /// operation.
  ///
  /// - Parameter work: The field, its operation and its arguments.
  /// - Returns: `nil` when the field runs, or the denial.
  func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    let operations = work.operations
    let isFileCall =
      work.endpoint == RuleFileArguments.filesName
      || operations.contains { $0.tool == RuleFileArguments.filesName }
    let reading = reading(of: work.argumentsJSON, isFileCall: isFileCall)
    let checked = reading.isUnreadable ? operations.map(Self.withEveryFact) : operations
    return await RuleGateFieldCheck(gate: gate).check(
      GraphQLFieldWork(
        endpoint: work.endpoint, field: work.field, operation: checked.first ?? work.operation,
        argumentsJSON: reading.argumentsJSON, viewer: work.viewer, groupPath: work.groupPath,
        otherOperations: Array(checked.dropFirst())))
  }

  /// Checks one mutation field with no operation. Its call is unresolved, so each key that can
  /// name a file names one.
  ///
  /// - Parameter work: The field and its arguments.
  /// - Returns: `nil` when the field runs, or the denial.
  func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
    let reading = reading(of: work.argumentsJSON, isFileCall: true)
    return await RuleGateFieldCheck(gate: gate).checkUnresolved(
      GraphQLUnresolvedFieldWork(
        endpoint: work.endpoint, field: work.field, argumentsJSON: reading.argumentsJSON,
        viewer: work.viewer, groupPath: work.groupPath))
  }

  /// The arguments that Rules reads for a field of this session.
  private func reading(of argumentsJSON: String, isFileCall: Bool) -> RuleFileArguments.Reading {
    RuleFileArguments.reading(
      of: argumentsJSON, isFileCall: isFileCall, in: gate.book.context.workingFolder)
  }

  /// `operation` with each fact of an operation, so that no `actions` hint takes a rule out.
  ///
  /// - Parameter operation: The operation of a field.
  /// - Returns: The operation.
  private static func withEveryFact(_ operation: GraphQLFieldOperation) -> GraphQLFieldOperation {
    GraphQLFieldOperation(
      tool: operation.tool,
      descriptor: OperationDescriptor(
        verb: "", noun: "", opString: operation.op, description: "", parameters: [],
        facts: OperationFact.allCases, appParameters: operation.appParameters),
      renamedParameters: operation.renamedParameters)
  }
}
