import FoundationModelsACP
import FoundationModelsACPClient

/// The GraphQL tunnel calls of a client: `_sah/graphql/execute` and
/// `_sah/graphql/subscribe` on the wire of the harness.
///
/// They are the one copy of each wire call. A suite fixture calls them with
/// the name of its endpoint.
extension AgentClientHarness {
  /// Sends one `_sah/graphql/execute` call on the wire of this harness.
  ///
  /// - Parameters:
  ///   - endpoint: The name of the endpoint.
  ///   - sessionId: The session of the call, or `nil` for no session.
  ///   - query: The GraphQL document.
  ///   - variables: The values of the variables of the document, or `nil`
  ///     (the default).
  ///   - operationName: The operation of the document to run, or `nil`
  ///     (the default).
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  public func execute(
    endpoint: String, sessionId: SessionId?, query: String, variables: JSONValue? = nil,
    operationName: String? = nil
  ) async throws -> SAH.GraphQL.ExecutionResult {
    try await connection.callExtensionMethod(
      SAH.GraphQL.Method.execute,
      SAH.GraphQL.ExecuteRequest(
        endpoint: endpoint, sessionId: sessionId, query: query, variables: variables,
        operationName: operationName),
      returning: SAH.GraphQL.ExecutionResult.self)
  }

  /// Sends one `_sah/graphql/subscribe` call on the wire of this harness.
  ///
  /// - Parameters:
  ///   - id: The id of the new subscription.
  ///   - endpoint: The name of the endpoint.
  ///   - sessionId: The session of the call.
  ///   - query: The subscription document.
  ///   - variables: The values of the variables of the document, or `nil`
  ///     (the default).
  /// - Returns: The response of the call.
  /// - Throws: Whatever the wire throws.
  public func subscribe(
    id: SAH.GraphQL.SubscriptionId, endpoint: String, sessionId: SessionId, query: String,
    variables: JSONValue? = nil
  ) async throws -> SAH.GraphQL.SubscribeResponse {
    try await connection.callExtensionMethod(
      SAH.GraphQL.Method.subscribe,
      SAH.GraphQL.SubscribeRequest(
        subscriptionId: id, endpoint: endpoint, sessionId: sessionId, query: query,
        variables: variables),
      returning: SAH.GraphQL.SubscribeResponse.self)
  }
}
