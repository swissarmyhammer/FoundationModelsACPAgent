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
///   of the registry of that session. A nested session, the session of a sub-agent, has the
///   registry of its root, also after its run ended, while that root is open.
/// - A call with NO session reaches the groups of the agent itself and each server-scope group
///   of a live session. The composer refuses a selection of a session-folder group with the coded
///   `SESSION_REQUIRED`, from the scope of the group: the host keeps no list of names.
extension RoutedACPAgent {
  /// The groups of the agent itself, with the server scope: `settings`, `profiles`, `snapshots`,
  /// `mcpServers`, `sessions` and `elicitations`. The agent holds one endpoint of each for all its
  /// sessions, and a call reaches them with or without a session. The `elicitations` group is
  /// the group of the session directory of Router (`elicitationsCatalogGroup`): the host mounts
  /// it and adds no check of the caller.
  ///
  /// - Throws: An error of the schema builder of the `elicitations` group.
  nonisolated var agentGraphQLGroups: [GraphQLCatalogGroup] {
    get throws {
      [
        settingsEndpoint.catalogGroup, modelsEndpoint.catalogGroup, snapshotsEndpoint.catalogGroup,
        mcpServersEndpoint.catalogGroup, sessionsEndpoint.catalogGroup,
        try sessionDirectory.elicitationsCatalogGroup,
      ]
    }
  }

  /// Gives the endpoint of `directory` the values of the host that its calls read: the exporter,
  /// the searcher, the sharer, the host of the external sessions, the source of the messages and the host of the reasoning
  /// effort, the same values that the
  /// `sessions` tool of each session gets. Thus a call with no session has them before the first
  /// session exists.
  ///
  /// - Parameter directory: The session directory of the agent.
  nonisolated func giveSources(toSessionsEndpointOf directory: RouterSessionDirectory) {
    _ = SessionsGraph.endpoint(
      of: directory, exporter: AgentTranscriptExporter(agent: self),
      searcher: AgentTranscriptSearcher(agent: self), sharer: sessionSharer(),
      externalSessionHost: sessionImporter,
      messageSource: AgentTranscriptMessageSource(agent: self),
      reasoningEffortHost: AgentReasoningEffortHost(agent: self))
  }

  /// Runs one query or mutation document on the start schema of `sah`, with the viewer of the
  /// call. The composer admits the document through ``GraphQLDocumentDoor``. The person mark
  /// of the viewer (``SettingsPersonWrite``) applies to each group of the document.
  ///
  /// - Parameters:
  ///   - call: The document, its variables, its operation and its session.
  ///   - viewer: The viewer of the call.
  /// - Returns: The response as JSON text.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have or that is closed
  ///   (``callGroups(of:)``); a fault that is not a GraphQL error.
  func executeOnStartComposition(_ call: TunnelCall, viewer: GraphQLViewer) async throws -> String {
    let endpoint = startEndpoint(of: call.sessionId)
    let groups = CallGroups(groups: try await recordedCallGroups(of: call.sessionId))
    return try await CallGroups.$current.withValue(groups) {
      try await endpoint.execute(
        query: call.query, variables: call.variables, operationName: call.operationName,
        viewer: viewer)
    }
  }

  /// Starts one subscription document on the start schema of `sah`, with the viewer of the
  /// call. The composer admits the document through ``GraphQLDocumentDoor`` and
  /// resolves the group of the feed before this method returns, so the stream holds the store of
  /// the call.
  ///
  /// - Parameters:
  ///   - call: The document, its variables, its operation and its session.
  ///   - viewer: The viewer of the call.
  /// - Returns: The response of each event, as JSON text.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have or that is closed
  ///   (``callGroups(of:)``); a fault that is not a GraphQL error.
  func subscribeOnStartComposition(_ call: TunnelCall, viewer: GraphQLViewer) async throws
    -> AsyncThrowingStream<String, Error>
  {
    let endpoint = startEndpoint(of: call.sessionId)
    let groups = CallGroups(groups: try await recordedCallGroups(of: call.sessionId))
    return try await CallGroups.$current.withValue(groups) {
      try await endpoint.subscribe(
        query: call.query, variables: call.variables, operationName: call.operationName,
        viewer: viewer)
    }
  }

  /// The endpoint `sah` of one call: the start schema with the session of the call. The gate of
  /// the call has no check, and each group of the schema is open.
  ///
  /// - Parameter sessionId: The session of the call, or `nil`.
  /// - Returns: The endpoint.
  func startEndpoint(of sessionId: SessionId?) -> ComposedGraphQLEndpoint {
    let gate = ComposedGraphQLGate(sessionGroups: nil)
    return startComposition.endpoint.with(session: sessionId?.rawValue, gate: gate)
  }

  /// The live groups that one call binds (``CallGroups``), in the order of their precedence.
  ///
  /// - Parameter sessionId: The session of the call, or `nil`.
  /// - Returns: The groups of the agent itself, then the groups of the registry of the session;
  ///   with no session, the groups of the agent itself, then each server-scope group of each live
  ///   session, in the order of the session ids.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have or that is closed. A nested
  ///   session answers with the surface of its root, also after its run ended, while that root is
  ///   open.
  func callGroups(of sessionId: SessionId?) throws -> [GraphQLCatalogGroup] {
    guard let sessionId else {
      let serverGroups =
        sessions
        .filter { !$0.value.isClosed && $0.value.ownsSurface }
        .sorted { $0.key.rawValue < $1.key.rawValue }
        .flatMap { $0.value.surface.registryGraphQLGroups }
        .filter { group in group.scope == .server }
      return try agentGraphQLGroups + serverGroups
    }
    guard let session = surfaceSession(of: sessionId) else {
      throw GraphQLTunnelError.sessionNotFound(sessionId)
    }
    return try agentGraphQLGroups + session.surface.registryGraphQLGroups
  }

  /// The live session whose surface answers a call for `sessionId`: the session itself, also a
  /// nested one, which has the surface of its root; or, for a nested session whose run ended,
  /// its root (``retiredNestedSessions``).
  ///
  /// - Parameter sessionId: The session of the call.
  /// - Returns: The session, or `nil` when the session and its root are closed or unknown.
  private func surfaceSession(of sessionId: SessionId) -> ActiveSession? {
    if let session = sessions[sessionId], !session.isClosed {
      return session
    }
    guard let root = retiredNestedSessions[sessionId], let session = sessions[root],
      !session.isClosed
    else {
      return nil
    }
    return session
  }

  /// The groups of ``callGroups(of:)``, also for a nested session that the agent does not hold in
  /// memory: the session of a sub-agent of a root that closed and is open again. The session
  /// directory has its record with its parent. The first call for such a session finds its open
  /// root, and keeps it as a retired nested session of that root, with the snapshot key of the
  /// root, so the session answers as one whose run ended in this process.
  ///
  /// - Parameter sessionId: The session of the call, or `nil`.
  /// - Returns: The groups.
  /// - Throws: `NOT_FOUND` for a session that the agent does not have, and whose recorded root
  ///   is not open.
  func recordedCallGroups(of sessionId: SessionId?) async throws -> [GraphQLCatalogGroup] {
    if let sessionId, surfaceSession(of: sessionId) == nil,
      let root = await openRoot(ofRecorded: sessionId), let entry = sessions[root]
    {
      retiredNestedSessions[sessionId] = root
      SnapshotSessionKeys.shared.record(
        SnapshotSessionKeys.shared.sessionKey(of: root.rawValue)
          ?? AgentHome.projectKey(of: entry.workingDirectory),
        for: sessionId)
    }
    return try callGroups(of: sessionId)
  }

  /// The open session above a recorded nested session: the first session of its chain of parents
  /// in the session directory that the table holds open.
  ///
  /// - Parameter sessionId: The nested session.
  /// - Returns: The open session, or `nil` when the directory has no record of `sessionId`, when
  ///   the session is not nested, or when no session above it is open.
  private func openRoot(ofRecorded sessionId: SessionId) async -> SessionId? {
    var seen: Set<ULID> = []
    var current = ULID(ulidString: sessionId.rawValue)
    while let id = current, seen.insert(id).inserted,
      let parent = try? await sessionDirectory.summary(of: id)?.parentID
    {
      let parentId = SessionId(rawValue: parent.description)
      if let entry = sessions[parentId], !entry.isClosed {
        return parentId
      }
      current = parent
    }
    return nil
  }

  /// Forgets each retired nested session of a root that leaves the table, and its snapshot key.
  ///
  /// - Parameter root: The root session.
  func forgetRetiredSessions(of root: SessionId) {
    for (sessionId, itsRoot) in retiredNestedSessions where itsRoot == root {
      SnapshotSessionKeys.shared.forget(sessionId)
      retiredNestedSessions[sessionId] = nil
    }
  }
}

extension SessionSurface {
  /// The GraphQL groups of the registry of the root `runCode` of the session: the groups that the
  /// model tool `graphql` of the session composes, for example `files` and `rules`.
  var registryGraphQLGroups: [GraphQLCatalogGroup] {
    tools.lazy.compactMap { $0 as? MultiTool }.first?.currentRegistry.graphQLGroups ?? []
  }
}
