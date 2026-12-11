import GraphQL

/// The operation of a document that the engine runs for an `operationName`.
///
/// GraphQL 4.4.0 runs the operation with that name, or the only operation when
/// there is no name. Of two operations with one name it takes the last one,
/// and the root field selection of Extras takes the first one. So the agent
/// refuses a document in which a name does not name one operation
/// (``namesEachOperation(of:)``), and then each reader selects the same one.
///
/// Each check that reads a part of one operation, for example the default of a
/// variable, reads it from ``of(_:named:)``, and from no other operation of
/// the document.
enum SelectedOperation {
  /// `true` when each operation of a document has its own name: no two
  /// operations have one name, and an operation with no name is alone.
  ///
  /// - Parameter document: The document.
  /// - Returns: `true` when no name is ambiguous.
  static func namesEachOperation(of document: Document) -> Bool {
    let names = operations(of: document).map(\.name?.value)
    guard names.count > 1 else {
      return true
    }
    let given = names.compactMap { $0 }
    return given.count == names.count && Set(given).count == given.count
  }

  /// The operation that the engine runs.
  ///
  /// - Parameters:
  ///   - document: The document.
  ///   - operationName: The name of the operation, or `nil`.
  /// - Returns: The one operation with that name, or the only operation when
  ///   there is no name. `nil` when there is not exactly one.
  static func of(_ document: Document, named operationName: String?) -> OperationDefinition? {
    let all = operations(of: document)
    let matches = operationName.map { name in all.filter { $0.name?.value == name } } ?? all
    return matches.count == 1 ? matches.first : nil
  }

  /// The operations of a document.
  ///
  /// - Parameter document: The document.
  /// - Returns: The operations, in the order of the document.
  private static func operations(of document: Document) -> [OperationDefinition] {
    document.definitions.compactMap { $0 as? OperationDefinition }
  }
}
