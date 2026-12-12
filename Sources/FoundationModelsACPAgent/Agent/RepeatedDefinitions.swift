import GraphQL

/// The operations of a document that are the same operation.
///
/// GraphQL 4.4.0 ends the process in its validation for a document that has
/// one operation two times, because it keys a dictionary on the operation
/// (`GraphQLEngineTrapTests` runs such documents in a child process). So the
/// agent refuses such a document before each run (``GraphQLDocumentGuard``).
enum RepeatedDefinitions {
  /// `true` when two operations of a document are equal.
  ///
  /// - Parameter document: The document.
  /// - Returns: `true` when the library would find one operation two times.
  static func repeatsAnOperation(in document: Document) -> Bool {
    let operations = document.definitions.compactMap { $0 as? OperationDefinition }
    return Set(operations).count != operations.count
  }
}
