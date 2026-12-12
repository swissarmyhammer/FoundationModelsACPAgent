import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter
import FoundationModelsRules
import GraphQL

/// One call on the start schema of the one endpoint `sah` (step 5, card ^4gj3a0j): the agent
/// binds the store of each group at the call, and gives the person mark of the call to each
/// group.
///
/// - A call WITH a session reaches each group: the groups of the agent itself, then the groups
///   of the registry of that session.
/// - A call with NO session reaches the groups of the agent itself and each server-scope group
///   of a live session. The composer refuses a selection of a session-folder group with the coded
///   `SESSION_REQUIRED`, from the scope of the group: the host keeps no list of names.
extension RoutedACPAgent {
  /// The groups of the agent itself, with the server scope: `settings`, `profiles`, `snapshots`,
  /// `mcpServers` and `sessions`. The agent holds one endpoint of each for all its sessions, and
  /// a call reaches them with or without a session.
  nonisolated var agentGraphQLGroups: [GraphQLCatalogGroup] {
    [
      settingsEndpoint.catalogGroup, modelsEndpoint.catalogGroup, snapshotsEndpoint.catalogGroup,
      mcpServersEndpoint.catalogGroup, sessionsEndpoint.catalogGroup,
    ]
  }

  /// Gives the endpoint of `directory` the values of the host that its calls read: the exporter,
  /// the searcher, the sharer and the host of the external sessions, the same values that the
  /// `sessions` tool of each session gets. Thus a call with no session has them before the first
  /// session exists.
  ///
  /// - Parameter directory: The session directory of the agent.
  nonisolated func giveSources(toSessionsEndpointOf directory: RouterSessionDirectory) {
    _ = SessionsGraph.endpoint(
      of: directory, exporter: AgentTranscriptExporter(agent: self),
      searcher: AgentTranscriptSearcher(agent: self), sharer: sessionSharer(),
      externalSessionHost: sessionImporter)
  }

  /// Runs one query or mutation document on the start schema of `sah`, with the viewer of the
  /// call, after the guard of the document (``requireRunnableDocument(of:)``). The person mark
  /// of the viewer (``SettingsPersonWrite``) applies to each group of the document.
  ///
  /// - Parameters:
  ///   - call: The document, its variables, its operation and its session.
  ///   - viewer: The viewer of the call.
  /// - Returns: The response as JSON text.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have, that is closed, or that
  ///   does not own its surface; the refusal of the document; a fault that is not a GraphQL error.
  func executeOnStartComposition(_ call: TunnelCall, viewer: GraphQLViewer) async throws -> String {
    let endpoint = startEndpoint(of: call.sessionId)
    let groups = CallGroups(groups: try callGroups(of: call.sessionId))
    try requireRunnableDocument(of: call)
    return try await CallGroups.$current.withValue(groups) {
      try await endpoint.execute(
        query: call.query, variables: call.variables, operationName: call.operationName,
        viewer: viewer)
    }
  }

  /// Starts one subscription document on the start schema of `sah`, with the viewer of the
  /// call, after the guard of the document (``requireRunnableDocument(of:)``). The composer
  /// resolves the group of the feed before this method returns, so the stream holds the store of
  /// the call.
  ///
  /// - Parameters:
  ///   - call: The document, its variables, its operation and its session.
  ///   - viewer: The viewer of the call.
  /// - Returns: The response of each event, as JSON text.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have, that is closed, or that
  ///   does not own its surface; the refusal of the document; a fault that is not a GraphQL error.
  func subscribeOnStartComposition(_ call: TunnelCall, viewer: GraphQLViewer) async throws
    -> AsyncThrowingStream<String, Error>
  {
    let endpoint = startEndpoint(of: call.sessionId)
    let groups = CallGroups(groups: try callGroups(of: call.sessionId))
    try requireRunnableDocument(of: call)
    return try await CallGroups.$current.withValue(groups) {
      try await endpoint.subscribe(
        query: call.query, variables: call.variables, operationName: call.operationName,
        viewer: viewer)
    }
  }

  /// Refuses a document that the tunnel must not run, before the composer reads it
  /// (``GraphQLDocumentGuard``): a document or a variable over a limit (``GraphQLDocumentLimits``),
  /// and the inputs that end the process inside the GraphQL library.
  ///
  /// - Parameter call: The document and its variables.
  /// - Throws: The `GraphQLFieldDenial` of ``GraphQLDocumentGuard``.
  private func requireRunnableDocument(of call: TunnelCall) throws {
    if let refusal = GraphQLDocumentGuard.refusal(
      of: call.query, variables: call.variables, on: startComposition.endpoint)
    {
      throw refusal
    }
  }

  /// The endpoint `sah` of one call: the start schema with the session of the call. The gate of
  /// the call has no check, and each group of the schema is open.
  ///
  /// - Parameter sessionId: The session of the call, or `nil`.
  /// - Returns: The endpoint.
  func startEndpoint(of sessionId: SessionId?) -> ComposedGraphQLEndpoint {
    let gate = ComposedGraphQLGate(
      checks: [], isChildRun: false, sessionGroups: nil, folderCheck: nil)
    return startComposition.endpoint.with(session: sessionId?.rawValue, gate: gate)
  }

  /// The live groups that one call binds (``CallGroups``), in the order of their precedence.
  ///
  /// - Parameter sessionId: The session of the call, or `nil`.
  /// - Returns: The groups of the agent itself, then the groups of the registry of the session;
  ///   with no session, the groups of the agent itself, then each server-scope group of each live
  ///   session, in the order of the session ids.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have, that is closed, or that
  ///   does not own its surface.
  func callGroups(of sessionId: SessionId?) throws -> [GraphQLCatalogGroup] {
    guard let sessionId else {
      let serverGroups =
        sessions
        .filter { !$0.value.isClosed && $0.value.ownsSurface }
        .sorted { $0.key.rawValue < $1.key.rawValue }
        .flatMap { $0.value.surface.registryGraphQLGroups }
        .filter { group in group.scope == .server }
      return agentGraphQLGroups + serverGroups
    }
    guard let session = sessions[sessionId], !session.isClosed, session.ownsSurface else {
      throw GraphQLTunnelError.sessionNotFound(sessionId)
    }
    return agentGraphQLGroups + session.surface.registryGraphQLGroups
  }
}

extension SessionSurface {
  /// The GraphQL groups of the registry of the root `runCode` of the session: the groups that the
  /// model tool `graphql` of the session composes, for example `files` and `rules`.
  var registryGraphQLGroups: [GraphQLCatalogGroup] {
    tools.lazy.compactMap { $0 as? MultiTool }.first?.currentRegistry.graphQLGroups ?? []
  }
}
