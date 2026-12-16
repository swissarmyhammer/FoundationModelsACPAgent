import FoundationModelsACP
import FoundationModelsExtras

/// The subscriptions of the GraphQL tunnel (ACPA-13, ACP-5): the
/// `graphql-transport-ws` shape over `_sah/graphql/subscribe`. The server
/// answers when the subscription is live. A subscription that does not start is
/// the error of the request, with no notification. A document that the composer
/// refuses starts: its stream is one result with the errors.
///
/// The server sends each event of the stream of `sah` in `_sah/graphql/next`,
/// and ends the subscription with one `_sah/graphql/complete` or one
/// `_sah/graphql/error`. A subscription that the client stops with
/// `_sah/graphql/unsubscribe`, or whose connection closes, ends with no
/// message.
extension RoutedACPAgent {
  /// The `data.reason` of the refusal of a subscription id that is in use.
  private static let subscriptionIdInUseReason = "the subscription id is in use on this connection"

  /// Serves `_sah/graphql/subscribe`: subscribes on `sah`, waits until the
  /// subscription is live, and then answers. A task sends the notifications
  /// after that.
  ///
  /// The answer tells the client that each later change comes to it. Thus a
  /// client that must lose no change subscribes first, and reads after the
  /// answer.
  ///
  /// An unsubscribe, a close of the connection and a cancel of the request end
  /// a subscribe that waits. The stream that the endpoint can still give then
  /// is released, so no subscriber stays.
  ///
  /// - Parameters:
  ///   - request: The params of the call.
  ///   - caller: The connection of the call.
  /// - Returns: The response that tells that the subscription is live.
  /// - Throws: An invalid-params error when a subscription of the connection
  ///   already has the id of the call; the refusal of the call
  ///   (``refusal(_:)``); `requestCancelled` for a subscribe that ended before
  ///   it was live.
  nonisolated func startGraphQLSubscription(
    _ request: SAH.GraphQL.SubscribeRequest, from caller: ConnectionId
  ) async throws -> SAH.GraphQL.SubscribeResponse {
    let id = request.subscriptionId
    let subscriptions = graphQLSubscriptions
    let opening = subscriptions.open(id, of: caller) {
      do {
        return try await self.openGraphQLSubscription(request, from: caller)
      } catch {
        // A cancelled endpoint can give an error of its own, and the cancel is the reason.
        try Task.checkCancellation()
        throw error
      }
    }
    guard let opening else {
      throw RequestError(
        code: .invalidParams, message: RequestError.invalidParams.message,
        data: .object([
          "subscriptionId": .string(id.rawValue),
          "reason": .string(Self.subscriptionIdInUseReason),
        ]))
    }
    let release: @Sendable () -> Void = {
      subscriptions.finish(id, of: caller, generation: opening.generation)
    }
    do {
      let events = try await withTaskCancellationHandler {
        // The close of a connection cancels this request and waits for its end. So the cancel ends
        // the wait, also for an endpoint that does not read its own cancel.
        guard await CancellableWait.untilEnd(of: { _ = await opening.events.result }) else {
          throw CancellationError()
        }
        return try await opening.events.value
      } onCancel: {
        release()
        opening.events.cancel()
      }
      let isLive = subscriptions.run(id, of: caller, generation: opening.generation) {
        await self.runGraphQLSubscription(id, events: events, from: caller, release: release)
      }
      guard isLive else {
        throw CancellationError()
      }
    } catch {
      release()
      throw Self.refusal(error)
    }
    return SAH.GraphQL.SubscribeResponse()
  }

  /// Subscribes one call on `sah`, and returns when the subscription is live.
  ///
  /// The session of the call can close, and the call can end, while the
  /// endpoint subscribes. The stream is then released here, and its subscriber
  /// with it.
  ///
  /// - Parameters:
  ///   - request: The params of the call.
  ///   - caller: The connection of the call.
  /// - Returns: The stream of the responses of the live subscription.
  /// - Throws: `NOT_FOUND` for a connection that is closed and for a session
  ///   that the call cannot reach; an error of the endpoint;
  ///   `CancellationError` for a call that ended.
  private func openGraphQLSubscription(
    _ request: SAH.GraphQL.SubscribeRequest, from caller: ConnectionId
  ) async throws -> AsyncThrowingStream<String, Error> {
    guard let viewer = connections.viewer(of: caller) else {
      throw GraphQLTunnelError.connectionNotFound(caller)
    }
    let call = TunnelCall(
      query: request.query, variables: try GraphQLTunnelJSON.variables(from: request.variables),
      operationName: request.operationName, sessionId: request.sessionId)
    let events = try await subscribeOnStartComposition(call, viewer: viewer)
    try Task.checkCancellation()
    _ = try callGroups(of: request.sessionId)
    return events
  }

  /// The error of a subscribe request whose subscription did not become live.
  ///
  /// - Parameter error: The error of the subscribe.
  /// - Returns: `requestCancelled` for a subscribe that ended early. Else an
  ///   error with the GraphQL errors in `data.errors`, each with its code:
  ///   invalid-params for a coded error, and internal for a fault.
  private static func refusal(_ error: any Error) -> RequestError {
    guard !(error is CancellationError) else {
      return .requestCancelled
    }
    let coded = error as? any CodedError
    let standard: RequestError = coded == nil ? .internalError() : .invalidParams
    return RequestError(
      code: standard.code, message: coded?.message ?? standard.message,
      data: .object([
        "errors": .array(GraphQLTunnelJSON.result(failingWith: error).errors ?? [])
      ]))
  }

  /// Runs one live subscription: sends each event of its stream in
  /// `_sah/graphql/next`, then ends it with `complete` or `error`.
  ///
  /// `release` frees the subscription id before the last message, so the
  /// client can use the id again as soon as it reads the end. A cancelled
  /// subscription sends no end.
  ///
  /// - Parameters:
  ///   - id: The id of the subscription.
  ///   - events: The stream of the responses.
  ///   - caller: The connection of the subscription.
  ///   - release: Frees the subscription id.
  private func runGraphQLSubscription(
    _ id: SAH.GraphQL.SubscriptionId, events: AsyncThrowingStream<String, Error>,
    from caller: ConnectionId, release: @Sendable () -> Void
  ) async {
    let ending: GraphQLTunnelEnding
    do {
      for try await text in events {
        let next = SAH.GraphQL.NextNotification(
          subscriptionId: id, payload: try GraphQLTunnelJSON.result(fromResponse: text))
        try await GraphQLTunnelEnding.sendNext(
          next, through: connections.path(of: caller)?.connection)
      }
      ending = .complete(SAH.GraphQL.CompleteNotification(subscriptionId: id))
    } catch {
      let errors = GraphQLTunnelJSON.result(failingWith: error).errors ?? []
      ending = .error(SAH.GraphQL.ErrorNotification(subscriptionId: id, payload: errors))
    }
    release()
    guard !Task.isCancelled else {
      return
    }
    do {
      try await ending.send(through: connections.path(of: caller)?.connection)
    } catch {
      ACPAgentTelemetry.logger(.graphQLTunnel).debug(
        "The end of a subscription did not reach its client.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
    }
  }
}

/// The last message of a subscription: `complete` or `error`.
enum GraphQLTunnelEnding: Sendable {
  /// The subscription ended with no error.
  case complete(SAH.GraphQL.CompleteNotification)

  /// The subscription ended with errors.
  case error(SAH.GraphQL.ErrorNotification)

  /// Sends this end to the client.
  ///
  /// - Parameter connection: The connection of the subscription, or `nil`
  ///   when it closed.
  /// - Throws: `ConnectionError.closed` when the connection closed; an
  ///   error of the wire.
  func send(through connection: AgentSideConnection?) async throws {
    let open = try Self.require(connection)
    switch self {
    case .complete(let notification):
      try await open.sendExtensionNotification(SAH.GraphQL.Method.complete, notification)
    case .error(let notification):
      try await open.sendExtensionNotification(SAH.GraphQL.Method.error, notification)
    }
  }

  /// Sends one event of a subscription to the client.
  ///
  /// - Parameters:
  ///   - next: The event.
  ///   - connection: The connection of the subscription, or `nil` when it
  ///     closed.
  /// - Throws: `ConnectionError.closed` when the connection closed; an
  ///   error of the wire.
  static func sendNext(
    _ next: SAH.GraphQL.NextNotification, through connection: AgentSideConnection?
  ) async throws {
    try await require(connection).sendExtensionNotification(SAH.GraphQL.Method.next, next)
  }

  /// The connection of a subscription, when it is still open.
  ///
  /// - Parameter connection: The connection, or `nil` when it closed.
  /// - Returns: The connection.
  /// - Throws: `ConnectionError.closed` when it closed.
  private static func require(_ connection: AgentSideConnection?) throws -> AgentSideConnection {
    guard let connection else {
      throw ConnectionError.closed
    }
    return connection
  }
}
