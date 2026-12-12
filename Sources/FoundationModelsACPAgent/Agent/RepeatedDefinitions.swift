import GraphQL

/// The operations of a document that are the same operation.
///
/// GraphQL 4.4.0 ends the process in its validation for a document that has
/// one operation two times, because it keys a dictionary on the operation
/// (`GraphQLEngineTrapTests` runs such documents in a child process). The
/// hash of an operation is its identity, so only the equality of two
/// operations shows the repeat. So the agent refuses such a document before
/// each run (``GraphQLDocumentGuard``).
enum RepeatedDefinitions {
  /// `true` when two operations of a document are equal.
  ///
  /// Two equal operations have one kind and one name, so the check compares
  /// the operations of one kind and one name only.
  ///
  /// - Parameter document: The document.
  /// - Returns: `true` when the library would find one operation two times.
  static func repeatsAnOperation(in document: Document) -> Bool {
    let operations = document.definitions.compactMap { $0 as? OperationDefinition }
    let groups = Dictionary(grouping: operations) { operation in
      "\(operation.operation.rawValue) \(operation.name?.value ?? "")"
    }
    return groups.values.contains { group in
      group.indices.contains { index in
        group[(index + 1)...].contains { $0 == group[index] }
      }
    }
  }
}
