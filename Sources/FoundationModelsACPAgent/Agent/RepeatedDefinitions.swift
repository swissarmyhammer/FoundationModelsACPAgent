import GraphQL

/// The names of the operations of a document.
///
/// GraphQL 4.4.0 ends the process in its validation for a document that has
/// one definition two times, because it keys a dictionary on the definition.
/// The composed endpoint `sah` validates a document before its gate reads it.
/// Also, of two operations with one name the engine takes the last one, and a
/// reader of the document can take the first one. So the agent refuses a
/// document in which a name does not name one operation, before each check
/// and each run (``OverlappingFields``).
enum RepeatedDefinitions {
  /// `true` when each operation of a document has its own name: no two
  /// operations have one name, and an operation with no name is alone.
  ///
  /// - Parameter document: The document.
  /// - Returns: `true` when no name is ambiguous.
  static func namesEachOperation(of document: Document) -> Bool {
    let names = document.definitions.compactMap { $0 as? OperationDefinition }.map(\.name?.value)
    guard names.count > 1 else {
      return true
    }
    let given = names.compactMap { $0 }
    return given.count == names.count && Set(given).count == given.count
  }
}
