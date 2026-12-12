import FoundationModelsACP
import FoundationModelsACPClient

/// The GraphQL tunnel calls of a client: `_sah/graphql/execute` and
/// `_sah/graphql/subscribe` on the wire of the harness.
///
/// They are the one copy of each wire call. Each call runs on the one
/// endpoint `sah`, so a document selects its group, for example
/// `{ settings { cursor } }`.
extension AgentClientHarness {
  /// Sends one `_sah/graphql/execute` call on the wire of this harness.
  ///
  /// - Parameters:
  ///   - sessionId: The session of the call, or `nil` for no session.
  ///   - query: The GraphQL document.
  ///   - variables: The values of the variables of the document, or `nil`
  ///     (the default).
  ///   - operationName: The operation of the document to run, or `nil` (the
  ///     default) when the document has one operation.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  public func execute(
    sessionId: SessionId?, query: String, variables: JSONValue? = nil, operationName: String? = nil
  ) async throws -> SAH.GraphQL.ExecutionResult {
    try await connection.callExtensionMethod(
      SAH.GraphQL.Method.execute,
      SAH.GraphQL.ExecuteRequest(
        sessionId: sessionId, query: query, variables: variables, operationName: operationName),
      returning: SAH.GraphQL.ExecutionResult.self)
  }

  /// Sends one `_sah/graphql/subscribe` call on the wire of this harness.
  ///
  /// - Parameters:
  ///   - id: The id of the new subscription.
  ///   - sessionId: The session of the call, or `nil` for no session.
  ///   - query: The subscription document.
  ///   - variables: The values of the variables of the document, or `nil`
  ///     (the default).
  /// - Returns: The response of the call.
  /// - Throws: Whatever the wire throws.
  public func subscribe(
    id: SAH.GraphQL.SubscriptionId, sessionId: SessionId?, query: String,
    variables: JSONValue? = nil
  ) async throws -> SAH.GraphQL.SubscribeResponse {
    try await connection.callExtensionMethod(
      SAH.GraphQL.Method.subscribe,
      SAH.GraphQL.SubscribeRequest(
        subscriptionId: id, sessionId: sessionId, query: query, variables: variables),
      returning: SAH.GraphQL.SubscribeResponse.self)
  }
}
