import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL

/// The host of the GraphQL tunnel (ACPA-13, ACP-5, D55): the
/// `_sah/graphql/*` extension methods of each connection.
///
/// The agent has ONE endpoint, `sah` (step 5, card ^4gj3a0j): the start
/// schema (``StartComposition``), which the agent composes one time before a
/// session exists. A call names no endpoint. It names its session, or none:
///
/// - A call with a session reaches each group: the groups of the agent
///   itself and the groups of the registry of that session.
/// - A call with no session reaches the groups of the agent itself and each
///   server-scope group of a live session. A field of a session-folder group
///   gets the coded `SESSION_REQUIRED` of the composer.
///
/// Before the composer reads it, each document passes the guard of
/// ``GraphQLDocumentGuard``: the document limits and the inputs that end the
/// process inside the GraphQL library.
///
/// Each call gets the `GraphQLViewer` of its connection
/// (``ConnectionTable/viewer(of:)``), and the person mark of the viewer for
/// each group (``SettingsPersonWrite``). A call that cannot run gets a
/// GraphQL result with one coded error.
extension RoutedACPAgent {
  /// The handlers of the `_sah/graphql/*` methods for one connection. Each
  /// handler names `caller` on its call to the agent, so each call gets the
  /// viewer of its own connection.
  ///
  /// - Parameter caller: The connection that the handlers serve.
  /// - Returns: The handlers.
  nonisolated func graphQLTunnelHandlers(for caller: ConnectionId) -> ExtensionHandlers {
    var handlers = ExtensionHandlers()
    handlers.registerMethod(SAH.GraphQL.Method.execute, params: SAH.GraphQL.ExecuteRequest.self) {
      request in
      await self.executeGraphQL(request, from: caller)
    }
    handlers.registerMethod(SAH.GraphQL.Method.subscribe, params: SAH.GraphQL.SubscribeRequest.self)
    { request in
      try self.startGraphQLSubscription(request, from: caller)
    }
    handlers.registerNotification(
      SAH.GraphQL.Method.unsubscribe, params: SAH.GraphQL.UnsubscribeNotification.self
    ) { notification in
      self.graphQLSubscriptions.cancel(notification.subscriptionId, of: caller)
    }
    handlers.registerMethod(SAH.GraphQL.Method.endpoints, params: SAH.GraphQL.EndpointsRequest.self)
    { _ in
      SAH.GraphQL.EndpointsResponse(endpoints: await self.graphQLEndpointList())
    }
    return handlers
  }

  /// Serves `_sah/graphql/execute`: runs one query or mutation on `sah`, with
  /// the session and the viewer of the call.
  ///
  /// - Parameters:
  ///   - request: The params of the call.
  ///   - caller: The connection of the call.
  /// - Returns: The result of the endpoint, or a result with the coded
  ///   error of a call that cannot run.
  func executeGraphQL(
    _ request: SAH.GraphQL.ExecuteRequest, from caller: ConnectionId
  ) async -> SAH.GraphQL.ExecutionResult {
    guard let viewer = connections.viewer(of: caller) else {
      return GraphQLTunnelJSON.result(failingWith: GraphQLTunnelError.connectionNotFound(caller))
    }
    do {
      let call = TunnelCall(
        query: request.query, variables: try GraphQLTunnelJSON.variables(from: request.variables),
        operationName: request.operationName, sessionId: request.sessionId)
      return try GraphQLTunnelJSON.result(
        fromResponse: try await executeOnStartComposition(call, viewer: viewer))
    } catch {
      return GraphQLTunnelJSON.result(failingWith: error)
    }
  }

  /// The one endpoint that the tunnel reaches, `sah`, with its groups. It is
  /// the result of `_sah/graphql/endpoints` and the list in
  /// `_meta.sah.graphql` of `initialize`.
  ///
  /// - Returns: The entry of `sah`.
  func graphQLEndpointList() -> [SAH.GraphQL.Endpoint] {
    let endpoint = startComposition.endpoint
    return [
      SAH.GraphQL.Endpoint(
        name: endpoint.name, version: endpoint.version, schema: endpoint.schema,
        groups: endpoint.wireGroups.map { group in
          SAH.GraphQL.Group(
            name: group.name, scope: SAH.GraphQL.Scope(rawValue: group.scope.rawValue),
            owner: group.owner, version: group.version)
        })
    ]
  }
}

/// One call of the tunnel.
struct TunnelCall {
  /// The GraphQL document.
  let query: String

  /// The values of the variables of the document.
  let variables: [String: Map]

  /// The operation to run, or `nil` when the document has one operation.
  let operationName: String?

  /// The session of the call, or `nil`.
  let sessionId: SessionId?
}
