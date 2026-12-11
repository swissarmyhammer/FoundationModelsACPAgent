import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsKanban
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The seam that gives the tools of each session (`SessionToolFactory`), and
/// the `kanban` tool that the `acp-agent` executable mounts through it.
@Suite(.closesHarnesses) struct SessionToolFactoryTests {
  /// A factory runs once for each session, with the working directory of the
  /// session, the name of the agent, and a tag that differs for each
  /// session.
  @Test
  func aFactoryRunsOnceForEachSessionWithItsContext() async throws {
    let agent = try await Self.makeAgent(label: "factory-context")
    let seen = WatchedValue<[SessionToolContext]>([])
    try await agent.registerSessionToolFactories([
      SessionToolFactory(schemaOnlyGroup: nil) { context in
        seen.update { $0.append(context) }
        return []
      }
    ])
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let first = makeResolvedDirectory(label: "factory-context-first")
    let second = makeResolvedDirectory(label: "factory-context-second")

    _ = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: first))
    _ = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: second))

    let contexts = seen.value
    #expect(contexts.map { $0.workingDirectory.path } == [first.path, second.path])
    #expect(contexts.allSatisfy { $0.agentName == AgentClientHarness.dotfolderName })
    #expect(Set(contexts.map(\.sessionTag)).count == contexts.count)
    #expect(contexts.allSatisfy { $0.sessionTag.count == SessionToolContext.sessionTagLength })
  }

  /// A factory that throws fails `session/new`.
  @Test
  func aFactoryThatThrowsFailsTheNewSession() async throws {
    let agent = try await Self.makeAgent(label: "factory-throws")
    try await agent.registerSessionToolFactories([
      SessionToolFactory(schemaOnlyGroup: nil) { _ in throw FactoryFailure() }
    ])
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())

    await #expect(throws: (any Error).self) {
      _ = try await harness.connection.newSession(
        AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: "factory-throws")))
    }
  }

  /// The `kanban` group is always on (card ^zrrkt8x): the factory makes the mount of the
  /// `kanban` tool for each session, also from a file that still has `tools.kanban: false`
  /// (the loader ignores that key with a warning).
  @Test func theKanbanFactoryAlwaysMakesItsMount() async throws {
    let context = SessionToolContext(
      workingDirectory: makeResolvedDirectory(label: "kanban-always"),
      agentName: AgentClientHarness.dotfolderName, sessionTag: "always01",
      tools: ToolsConfiguration())

    let mounts = try await KanbanOperationTool.sessionToolFactory.make(context)

    #expect(mounts.map(\.noun) == [KanbanOperationTool.noun])
    await Self.close(mounts)
  }

  /// The mount of the `kanban` tool has a close: the close of its board view. A view that is
  /// never closed keeps its board watched (Kanban `KanbanGraph.close()`).
  @Test func theKanbanMountHasTheCloseOfItsView() async throws {
    let context = SessionToolContext(
      workingDirectory: makeResolvedDirectory(label: "kanban-close"),
      agentName: AgentClientHarness.dotfolderName, sessionTag: "closes01",
      tools: ToolsConfiguration())

    let mounts = try await KanbanOperationTool.sessionToolFactory.make(context)

    #expect(mounts.allSatisfy { $0.close != nil })
    await Self.close(mounts)
  }

  /// Closes each mount that a test made with no session, so its board is not watched after
  /// the test.
  ///
  /// - Parameter mounts: The mounts.
  private static func close(_ mounts: [SessionOperationMount]) async {
    for mount in mounts {
      await mount.close?()
    }
  }

  /// The close of a session awaits the close of each mount of its factories one time.
  @Test func theCloseOfASessionClosesEachMountOfItsFactories() async throws {
    let agent = try await Self.makeAgent(label: "mount-close")
    let closes = WatchedValue(0)
    let kanban = try KanbanOperationTool.sessionToolFactory
    try await agent.registerSessionToolFactories([
      SessionToolFactory(schemaOnlyGroup: kanban.schemaOnlyGroup) { context in
        try await kanban.make(context).map { mount in
          SessionOperationMount(noun: mount.noun, tool: mount.tool) {
            await mount.close?()
            closes.update { $0 += 1 }
          }
        }
      }
    ])
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let sessionId = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: "mount-close"))
    ).sessionId

    _ = try await harness.connection.closeSession(CloseSessionRequest(sessionId: sessionId))

    #expect(closes.value == 1)
  }

  /// The close of a session with a board closes its board view, so the folders of the board are
  /// not watched after the close (Kanban `KanbanGraph.close()`; a board that no view holds stops
  /// its watches).
  @Test func theCloseOfASessionEndsTheWatchesOfItsBoard() async throws {
    let fixture = try await KanbanFixture.make(label: "board-close", sessions: 1)
    _ = try await fixture.modelWrite("a task", in: fixture.sessions[0])

    _ = try await fixture.device.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessions[0]))

    let board = fixture.folder.appendingPathComponent(".kanban", isDirectory: true)
    let kept = HarnessRegistry.watchedFolders(under: [board])
    #expect(kept.isEmpty, "\(HarnessRegistry.describe(kept))")
  }

  /// The title of the task that a `runCode` snippet adds.
  private static let runCodeTaskTitle = "added in runCode"

  /// A session of an agent with the public factory of the `kanban` tool
  /// runs the `kanban` group of `tools.graphql` in `runCode`, and the task
  /// that the call adds is on the board of ``HostKanban/shared`` for the
  /// folder of the session. Each kanban operation is GraphQL only (Kanban
  /// 54dd0cf5). A host such as Testudo gives the factory in this way.
  @Test
  func aRunCodeSnippetAddsATaskThroughThePublicFactory() async throws {
    let code = """
      return await tools.graphql(
        'mutation { kanban { add(input: { title: "\(Self.runCodeTaskTitle)" }) { title } } }');
      """
    let fixture = try await ScriptedPromptFixture.make(
      script: try ScriptedPromptFixture.makeToolPromptScript(code: code),
      label: "SessionToolFactoryTests-run-code",
      sessionToolFactories: [try KanbanOperationTool.sessionToolFactory])

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture, text: "add the task")
    await fixture.close()

    let graph = try await HostKanban.shared.session(
      workingDirectory: fixture.cwd, actor: "SessionToolFactoryTests reader")
    let answer = try await graph.execute(
      query: "{ tasks { items { title } } }", variables: [:], operationName: nil,
      viewer: nil)
    await graph.close()
    // The snippet gives no priority, and the gate of `sah` refuses that add. It fails closed.
    withKnownIssue("An add with no priority gets GATE_CANNOT_CHECK on sah (card ^yw97563)") {
      #expect(answer.contains(Self.runCodeTaskTitle), "\(answer)")
    }
  }

  /// The endpoint of the tunnel of the executable composition has the group
  /// `kanban`.
  @Test
  func theTunnelHasTheKanbanGroup() async throws {
    let fixture = try await KanbanFixture.make(label: "kanban-endpoint", sessions: 1)

    let list = try await fixture.device.connection.callExtensionMethod(
      SAH.GraphQL.Method.endpoints, SAH.GraphQL.EndpointsRequest(),
      returning: SAH.GraphQL.EndpointsResponse.self)

    #expect(list.endpoints.flatMap(\.groups).map(\.name).contains(KanbanOperationTool.noun))
  }

  /// The model writes with the actor of its session; a tunnel write of a
  /// `userDevice` connection that claimed a person records that person.
  @Test
  func theModelRecordsTheAgentAndTheTunnelRecordsTheClaimedPerson() async throws {
    let fixture = try await KanbanFixture.make(label: "kanban-actors", sessions: 1)
    let session = fixture.sessions[0]

    _ = try await fixture.modelWrite("first", in: session)
    _ = try await fixture.tunnelWrite("second", in: session)

    let history = try await fixture.history(in: session)
    #expect(history.count == 2)
    let modelActor = try #require(history.last?.actor)
    let personActor = try #require(history.first?.actor)
    #expect(modelActor.contains(fixture.agentName.lowercased()))
    #expect(personActor != modelActor)
    #expect(personActor.contains("abc"))
  }

  /// Two sessions in one folder write, and `undoChange(input: {})` in the
  /// first session reverses only the change of the first session.
  @Test
  func anUndoInOneSessionDoesNotReverseTheChangeOfAnotherSession() async throws {
    let fixture = try await KanbanFixture.make(label: "kanban-undo", sessions: 2)
    let (first, second) = (fixture.sessions[0], fixture.sessions[1])
    _ = try await fixture.modelWrite("from first", in: first)
    _ = try await fixture.modelWrite("from second", in: second)

    let before = try await fixture.history(in: first)
    #expect(Set(before.map(\.actor)).count == before.count, "the two sessions share one actor")

    _ = try await fixture.modelExecute("mutation { undoChange(input: {}) { txn } }", in: first)

    let history = try await fixture.history(in: first)
    let undone = history.filter { $0.undone }
    #expect(undone.count == 1)
    let firstActor = try await fixture.actorOfOldestWrite(in: first)
    #expect(undone.first?.actor == firstActor)
  }

  /// A closed session lets the view of the board go. The factory holds
  /// nothing: only the tool of the session holds the graph (the cycles of
  /// `e9dfc6a` kept an object of a closed session alive). The one GraphQL
  /// endpoint `sah` of the session holds the group of each graph only while
  /// the session is open (Multitool 838ee7b9, card ^jyf8f0x), so the closed
  /// session also lets the `agents` endpoint of its agent registry go.
  ///
  /// The agent keeps the entry of a closed session, and the `agents` mount of
  /// that entry holds the graphs. So the case hands the agent back
  /// (``HarnessRegistry/letGo(of:)``), and the agent goes at the end of its
  /// scope. Then nothing else may hold the graph: no task of a package that
  /// outlives the shutdown.
  @Test(arguments: [KanbanOperationTool.noun, AgentsGraph.endpointName])
  func aClosedSessionReleasesTheGraphOfAGroup(endpointName: String) async throws {
    let watch: WeakReferenceWatch<AnyObject>
    do {
      let fixture = try await KanbanFixture.make(label: "graph-release", sessions: 1)
      let endpoints =
        await fixture.agent.sessions[fixture.sessions[0]]?.surface.graphQLEndpoints ?? []
      let graph = try #require(endpoints.first { $0.name == endpointName }) as AnyObject
      watch = WeakReferenceWatch(watching: graph)
      _ = try await fixture.device.connection.closeSession(
        CloseSessionRequest(sessionId: fixture.sessions[0]))
      await fixture.device.close()
      // After the shutdown each task of the agent ended, so the check reads the reference one
      // time: a release that does not come fails the case and never makes it wait.
      await fixture.agent.shutdown()
      HarnessRegistry.current?.letGo(of: fixture.agent)
    }
    #expect(!watch.isHeld, "something still holds the graph of the closed session")
  }

  /// The entry of a closed session stays in the table, and its surface keeps no GraphQL endpoint:
  /// the endpoints of the registry mounts and the close of each mount hold the graph of a group.
  @Test
  func theSurfaceOfAClosedSessionKeepsNoEndpoint() async throws {
    let fixture = try await KanbanFixture.make(label: "closed-endpoints", sessions: 1)
    _ = try await fixture.device.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessions[0]))

    let endpoints = await fixture.agent.sessions[fixture.sessions[0]]?.surface.graphQLEndpoints
    #expect(endpoints?.map(\.name) == [])
  }

  /// The tag of a session is recorded with it, and read back: the recorded
  /// tag first, and the start of the id for a session with no record.
  @Test
  func theTagOfASessionIsRecordedAndReadBack() throws {
    let root = makeResolvedDirectory(label: "SessionToolFactoryTests-tag-store")
    let recorded = SessionId(rawValue: "01M6RW6ZN35W68ZBBMDQSCMJYS")
    let unrecorded = SessionId(rawValue: "01M6RW73DVDTTTJTNC5VF5GZDG")

    try SessionTagStore.record("ABCD1234", for: recorded, in: root)

    #expect(SessionTagStore.tag(of: recorded, in: root) == "ABCD1234")
    #expect(
      SessionTagStore.tag(of: unrecorded, in: root)
        == String(unrecorded.rawValue.prefix(SessionToolContext.sessionTagLength)))
  }

  /// A tag file that cannot be read is an I/O fault, not a programmer error:
  /// the store logs it and gives the tag from the id, and does not crash.
  @Test
  func anUnreadableTagFileGivesTheTagFromTheId() throws {
    let root = makeResolvedDirectory(label: "SessionToolFactoryTests-tag-unreadable")
    let session = SessionId(rawValue: "01M6RW6ZN35W68ZBBMDQSCMJYS")
    // A folder in the place of the file makes the read fail.
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(session.rawValue, isDirectory: true)
        .appendingPathComponent(SessionTagStore.fileName, isDirectory: true),
      withIntermediateDirectories: true)

    #expect(
      SessionTagStore.tag(of: session, in: root)
        == String(session.rawValue.prefix(SessionToolContext.sessionTagLength)))
  }

  /// Makes a stub agent with the executable factory of the `kanban` tool,
  /// or with none.
  static func makeAgent(label: String) async throws -> RoutedACPAgent {
    try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "SessionToolFactoryTests-\(label)-cache"))
  }
}

/// A failure of a test factory.
private struct FactoryFailure: Error {}

/// One agent with the executable factory of the `kanban` tool, one
/// `userDevice` connection that claimed a person, and some sessions in one
/// folder.
struct KanbanFixture {
  /// The connection that claimed a person.
  let device: AgentClientHarness

  /// The agent.
  let agent: RoutedACPAgent

  /// The sessions, all in one folder.
  let sessions: [SessionId]

  /// The working folder of each session.
  let folder: URL

  /// The name of the agent.
  var agentName: String { AgentClientHarness.dotfolderName }

  /// Makes the fixture.
  static func make(label: String, sessions count: Int) async throws -> KanbanFixture {
    let agent = try await SessionToolFactoryTests.makeAgent(label: label)
    try await agent.registerSessionToolFactories([try KanbanOperationTool.sessionToolFactory])
    let claimed = GraphQLActor(id: "icloud/ABC", name: "Pat Person")
    let plain = AgentClientHarness.makeInitializeRequest()
    let claiming = InitializeRequest(
      info: plain.info, protocolVersion: plain.protocolVersion, capabilities: plain.capabilities,
      meta: .object([GraphQLActor.initializeMetaKey: try claimed.metaValue(as: JSONValue.self)]))
    let device = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await device.connection.initialize(claiming)
    let folder = makeResolvedDirectory(label: "SessionToolFactoryTests-\(label)-folder")
    let ids = try await openSessions(count, on: device, in: folder)
    return KanbanFixture(device: device, agent: agent, sessions: ids, folder: folder)
  }

  /// Opens `count` sessions in one folder, one after the other.
  ///
  /// - Parameters:
  ///   - count: The count of sessions.
  ///   - harness: The harness whose client opens them.
  ///   - folder: The working directory of each session.
  /// - Returns: The ids, in the order of the calls.
  /// - Throws: Whatever the wire throws.
  private static func openSessions(
    _ count: Int, on harness: AgentClientHarness, in folder: URL
  ) async throws -> [SessionId] {
    guard count > 0 else { return [] }
    let earlier = try await openSessions(count - 1, on: harness, in: folder)
    let latest = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: folder)
    ).sessionId
    return earlier + [latest]
  }

  /// Runs a document on the endpoint of a session with no viewer, inside the
  /// `ToolContext` of a model run of that session (``ModelRun/run(in:_:)``):
  /// the way of a tool call of the model. The door of the `kanban` endpoint
  /// refuses a mutation that has no viewer and no `ToolContext` (Kanban ab243fab).
  func modelExecute(_ query: String, in session: SessionId) async throws -> String {
    let endpoints = await agent.sessions[session]?.surface.graphQLEndpoints ?? []
    let endpoint = try #require(endpoints.first { $0.name == "kanban" })
    return try await ModelRun.run(in: session) {
      try await endpoint.execute(query: query, variables: [:], operationName: nil, viewer: nil)
    }
  }

  /// Adds a task as the model.
  func modelWrite(_ title: String, in session: SessionId) async throws -> String {
    try await modelExecute(Self.addTask(title), in: session)
  }

  /// Adds a task through the tunnel call of the device connection. The add gives a priority:
  /// with none, the gate of `sah` refuses the call (card ^yw97563).
  func tunnelWrite(_ title: String, in session: SessionId) async throws -> SAH.GraphQL.ExecutionResult {
    try await device.execute(
      sessionId: session,
      query: "mutation { kanban { add(input: { title: \"\(title)\", priority: \"normal\" }) "
        + "{ title } } }")
  }

  /// The query that reads the history of the board with the actor of each
  /// change.
  private static let historyQuery = "{ board { history { items { txn undone actor { id } } } } }"

  /// One change of the history.
  struct Entry {
    let undone: Bool
    let actor: String
  }

  /// The history of the board, newest first.
  func history(in session: SessionId) async throws -> [Entry] {
    let text = try await modelExecute(Self.historyQuery, in: session)
    let root = try #require(
      try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    let board = (root["data"] as? [String: Any])?["board"] as? [String: Any]
    let changes = (board?["history"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
    return changes.map { change in
      Entry(
        undone: change["undone"] as? Bool ?? false,
        actor: ((change["actor"] as? [String: Any])?["id"] as? String) ?? "")
    }
  }

  /// The actor of the oldest change that is not an undo: the first write.
  func actorOfOldestWrite(in session: SessionId) async throws -> String {
    let entries = try await history(in: session)
    return try #require(entries.last?.actor)
  }

  /// The document that adds one task.
  private static func addTask(_ title: String) -> String {
    "mutation { addTask(input: { title: \"\(title)\" }) { title } }"
  }
}
