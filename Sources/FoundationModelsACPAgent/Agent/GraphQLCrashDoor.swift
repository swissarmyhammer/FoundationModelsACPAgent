import FoundationModelsExtras
import GraphQL

/// The crash door of the `settings` endpoint and of the `models` endpoint: the one call of
/// ``GraphQLDocumentDoor`` that each of them makes before its engine reads a document.
///
/// The door of Extras refuses a document that ends the process in the GraphQL library, and a
/// document over its ceiling. The agent keeps no limit and no check of its own. The composed
/// endpoint `sah` and the `graphql` tool of a session have their own door in Multitool.
enum GraphQLCrashDoor {
  /// The response that refuses a document, or `nil` when the engine may read it.
  ///
  /// - Parameters:
  ///   - query: The GraphQL document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - schema: The schema that runs the document.
  /// - Returns: The response as JSON text with sorted keys, or `nil` for a document that the
  ///   engine may read.
  /// - Throws: An error of the JSON encoder.
  static func refusal(
    ofDocument query: String, variables: [String: Map], operationName: String?,
    schema: GraphQLSchema
  ) throws -> String? {
    do {
      _ = try GraphQLDocumentDoor.admit(
        query, variables: variables, operationName: operationName, schema: schema)
      return nil
    } catch let refusal as GraphQLDocumentRefusal {
      return try GraphQLResponse(result: GraphQLResult(errors: [refusal.graphQLError]))
        .json(formattedWith: .sortedKeys)
    } catch is GraphQLError {
      // A document that only does not parse: the engine answers it with the parse error.
      return nil
    }
  }

  /// The stream that refuses a subscription document: one response, then the end.
  ///
  /// - Parameter response: The refusal of ``refusal(ofDocument:variables:operationName:schema:)``.
  /// - Returns: The stream.
  static func stream(refusing response: String) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
      continuation.yield(response)
      continuation.finish()
    }
  }
}
