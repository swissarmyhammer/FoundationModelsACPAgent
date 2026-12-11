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
    let isFileTool =
      work.endpoint == RuleFileArguments.filesName
      || operations.contains { $0.tool == RuleFileArguments.filesName }
    let field = reading(of: work.fieldArgumentsJSON, isFileTool: isFileTool, isUnresolved: false)
    let root = rootReading(of: work, field: field, isFileTool: isFileTool)
    let checked = field.isUnreadable || root.isUnreadable ? operations.map(Self.withEveryFact) : operations
    return await RuleGateFieldCheck(gate: gate).check(
      GraphQLFieldWork(
        endpoint: work.endpoint, field: work.field, operation: checked.first ?? work.operation,
        fieldArgumentsJSON: field.argumentsJSON, rootArgumentsJSON: root.argumentsJSON,
        viewer: work.viewer, groupPath: work.groupPath,
        otherOperations: Array(checked.dropFirst())))
  }

  /// The arguments that Rules reads for the root field of a field. A rule on a nested field
  /// reads the arguments of the field and of its root field, and the root field names the item
  /// (the path of `file(path:) { text }`), so the files of both are resolved. A root field has
  /// the same text in both places, and it keeps one reading, so that Rules sees it as one root
  /// field (it compares the two texts byte for byte).
  ///
  /// - Parameters:
  ///   - work: The field.
  ///   - field: The reading of the arguments of the field.
  ///   - isFileTool: `true` for a field of the files tool.
  /// - Returns: The reading of the arguments of the root field.
  private func rootReading(
    of work: GraphQLFieldWork, field: RuleFileArguments.Reading, isFileTool: Bool
  ) -> RuleFileArguments.Reading {
    if work.isRootField {
      return field
    }
    return reading(of: work.rootArgumentsJSON, isFileTool: isFileTool, isUnresolved: false)
  }

  /// Checks one mutation field with no operation. Its call is unresolved, so each key that can
  /// name a file names one.
  ///
  /// - Parameter work: The field and its arguments.
  /// - Returns: `nil` when the field runs, or the denial.
  func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
    let reading = reading(
      of: work.argumentsJSON, isFileTool: work.endpoint == RuleFileArguments.filesName,
      isUnresolved: true)
    return await RuleGateFieldCheck(gate: gate).checkUnresolved(
      GraphQLUnresolvedFieldWork(
        endpoint: work.endpoint, field: work.field, argumentsJSON: reading.argumentsJSON,
        viewer: work.viewer, groupPath: work.groupPath))
  }

  /// The arguments that Rules reads for a field of this session.
  private func reading(
    of argumentsJSON: String, isFileTool: Bool, isUnresolved: Bool
  ) -> RuleFileArguments.Reading {
    RuleFileArguments.reading(
      of: argumentsJSON, isFileTool: isFileTool, isUnresolved: isUnresolved,
      in: gate.book.context.workingFolder)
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

extension GraphQLFieldWork {
  /// `true` for a root field: its arguments and the arguments of its root field are the same
  /// text, byte for byte. Rules reads them as one root field only when the bytes are equal, so
  /// a check that changes the text of one of them changes the other one in the same way.
  var isRootField: Bool {
    rootArgumentsJSON.utf8.elementsEqual(fieldArgumentsJSON.utf8)
  }
}
