import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The session of a sub-agent is a session (decision of the user): a client reads its timeline
/// and its files by its id through the GraphQL tunnel, as for each session, while its run goes on
/// and after the run ended. The app opens the tab of a sub-agent with these calls.
@Suite(.closesHarnesses) struct NestedSessionTunnelTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "NestedSessionTunnelTests"

  /// The name of the agent of the child run. It has the `agents` tool, so it starts its own child.
  private static let childAgent = "tunnel-child"

  /// The name of the agent of the child of the child.
  private static let leafAgent = "tunnel-leaf"

  /// The prompt of the root, which starts the child.
  private static let rootPrompt = "TUNNEL-ROOT-STARTS-A-CHILD"

  /// The prompt of the child, which starts the child of the child.
  private static let childPrompt = "TUNNEL-CHILD-STARTS-A-CHILD"

  /// The prompt of the child of the child.
  private static let grandchildPrompt = "TUNNEL-GRANDCHILD-RUNS"

  /// The first text of the child of the child. The model holds its run after it, while the test
  /// asks for it.
  private static let grandchildText = "the grandchild works"

  /// The page of the timeline of a session, as the app asks for it (`TimelineDocuments.fill`).
  private static let timelineQuery = """
    query Fill($sessionId: ID!) { snapshots { list(sessionId: $sessionId) { nextCursor } } }
    """

  /// A session with the sessions below it, as the session list gives them.
  fileprivate static let listQuery = """
    query($id: ID!) { sessions { show(id: $id) { id kind state isLive children {
      id kind state isLive parent { id } children { id kind state isLive parent { id } } } } } }
    """

  /// The first level of the files of a session, as the files library of the app lists them.
  private static let filesQuery = "{ files { list { items { path } } } }"

  /// The script: the root starts a child, the child starts its own child, and the model holds the
  /// run of that one after its first text until `hold` is released.
  private static func script(holding hold: ScriptedHold) -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: grandchildPrompt,
        play: [.textDelta(grandchildText), .holdUntilReleased(hold), .endPass]),
      .onPrompt(
        containing: childPrompt,
        play: [
          AgentsToolTests.startAgentCall(agent: leafAgent, prompt: grandchildPrompt), .endPass,
        ]),
      .onPrompt(
        containing: rootPrompt,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childPrompt), .endPass]),
      .endPass,
    ]
  }

  /// A root with a child and a child of the child, whose run the model holds.
  private struct Tree {
    /// The wired agent with its root session.
    let fixture: ScriptedPromptFixture

    /// The hold of the run of the child of the child.
    let hold: ScriptedHold

    /// The sessions nested in the root, in the order of their first update: the child, then the
    /// child of the child.
    let nested: [SessionId]

    /// Starts the tree, and waits for the first text of the child of the child.
    static func start() async throws -> Tree {
      let cwd = makeResolvedDirectory(label: "\(label)-repo")
      try AgentsToolTests.writeAgent(
        named: childAgent, in: cwd, tools: AgentsToolTests.agentsToolName)
      try AgentsToolTests.writeAgent(named: leafAgent, in: cwd)
      let hold = ScriptedHold()
      HarnessRegistry.runAtTheEndOfTheCurrentTest { hold.release() }
      let fixture = try await ScriptedPromptFixture.make(
        script: script(holding: hold), label: label, workingDirectory: cwd, inlineSettleGrace: 0)
      let root = fixture.sessionId
      _ = try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: rootPrompt))
      let updates = try await fixture.collector.wait(for: "the first text of the grandchild") {
        ScriptedPromptFixture.agentText(in: $0.filter { $0.sessionId != root })
          .contains(grandchildText)
      }
      var nested: [SessionId] = []
      for update in updates where update.sessionId != root && !nested.contains(update.sessionId) {
        nested.append(update.sessionId)
      }
      return Tree(fixture: fixture, hold: hold, nested: nested)
    }

    /// Lets the held run go, and waits until the runs ended and the agent retired their sessions.
    func finishTheRuns() async throws {
      hold.release()
      let root = fixture.sessionId
      _ = try await fixture.collector.wait(for: "the idle of the root after its children") {
        ScriptedPromptFixture.idleCount(in: $0.filter { $0.sessionId == root }) > 0
      }
      let agent = fixture.harness.agent
      for sessionId in nested {
        await TestWait.yieldUntil("the agent retired the nested session \(sessionId.rawValue)") {
          await !agent.isLive(sessionId)
        }
      }
    }

    /// The sessions below the root, as the session list gives them, each with its parent.
    func listed() async throws -> [Listed] {
      let result = try await fixture.harness.execute(
        sessionId: nil, query: NestedSessionTunnelTests.listQuery,
        variables: .object(["id": .string(fixture.sessionId.rawValue)]))
      try #require(result.errors == nil)
      let root = jsonObject(of: jsonObject(of: jsonObject(of: result.data)?["sessions"])?["show"])
      return Listed.all(below: root)
    }

    /// The errors of the timeline call and of the files call with one session.
    func errors(of sessionId: SessionId) async throws -> [JSONValue] {
      let timeline = try await fixture.harness.execute(
        sessionId: sessionId, query: timelineQuery,
        variables: .object(["sessionId": .string(sessionId.rawValue)]))
      let files = try await fixture.harness.execute(sessionId: sessionId, query: filesQuery)
      return (timeline.errors ?? []) + (files.errors ?? [])
    }
  }

  /// The timeline and the files of a child, and of a child of a child, answer by the id of the
  /// session while the runs go on.
  @Test func theTimelineAndTheFilesOfANestedSessionAnswerDuringItsRun() async throws {
    let tree = try await Tree.start()
    try #require(tree.nested.count == 2)

    for sessionId in tree.nested {
      #expect(try await tree.errors(of: sessionId) == [], "\(sessionId.rawValue)")
    }
  }

  /// They answer by the same id after the runs ended.
  @Test func theTimelineAndTheFilesOfANestedSessionAnswerAfterItsRun() async throws {
    let tree = try await Tree.start()
    try #require(tree.nested.count == 2)
    try await tree.finishTheRuns()

    for sessionId in tree.nested {
      #expect(try await tree.errors(of: sessionId) == [], "\(sessionId.rawValue)")
    }
  }

  /// A root that closed and is resumed again gives its sub-agent sessions back: a person opens an
  /// old session and its sub-agent. The children answer again by their ids, with their recorded
  /// timelines.
  @Test func theNestedSessionsOfAReopenedRootAnswerAgain() async throws {
    let tree = try await Tree.start()
    try #require(tree.nested.count == 2)
    try await tree.finishTheRuns()
    let (root, connection) = (tree.fixture.sessionId, tree.fixture.harness.connection)
    _ = try await connection.closeSession(CloseSessionRequest(sessionId: root))

    _ = try await connection.resumeSession(
      ResumeSessionRequest(cwd: AbsolutePath(rawValue: tree.fixture.cwd.path), sessionId: root))

    for sessionId in tree.nested {
      #expect(try await tree.errors(of: sessionId) == [], "\(sessionId.rawValue)")
    }
  }

  /// The session list that the app reads gives each sub-agent session under its parent, with
  /// its id, its parent and its state, while its run goes on and after it ended.
  @Test func theSessionListGivesANestedSessionUnderItsParent() async throws {
    let tree = try await Tree.start()
    try #require(tree.nested.count == 2)
    let (child, grandchild) = (tree.nested[0], tree.nested[1])

    let during = try await tree.listed()
    try await tree.finishTheRuns()
    let after = try await tree.listed()

    let working = Listed(id: child.rawValue, parent: tree.fixture.sessionId.rawValue, kind: "SUBAGENT", state: "WORKING", isLive: true)
    #expect(during.contains(working))
    #expect(during.contains(Listed(id: grandchild.rawValue, parent: child.rawValue, kind: "SUBAGENT", state: "WORKING", isLive: true)))
    #expect(after.contains(Listed(id: child.rawValue, parent: tree.fixture.sessionId.rawValue, kind: "SUBAGENT", state: "IDLE", isLive: false)))
    #expect(after.contains(Listed(id: grandchild.rawValue, parent: child.rawValue, kind: "SUBAGENT", state: "IDLE", isLive: false)))
  }

  /// A fork of a session answers by its new id at once, by the same lookup: the app opens the
  /// tab of a copy with these calls.
  @Test func theTimelineAndTheFilesOfAForkAnswerAtOnce() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("done"), .endPass], label: "\(Self.label)-fork")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: "first")

    let fork = try await fixture.harness.connection.forkSession(
      ForkSessionRequest(cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    let timeline = try await fixture.harness.execute(
      sessionId: fork.sessionId, query: Self.timelineQuery,
      variables: .object(["sessionId": .string(fork.sessionId.rawValue)]))
    let files = try await fixture.harness.execute(sessionId: fork.sessionId, query: Self.filesQuery)

    #expect(fork.sessionId != fixture.sessionId)
    #expect(timeline.errors == nil)
    #expect(files.errors == nil)
  }
}

/// One nested session of the session list.
private struct Listed: Equatable {
  /// The id of the session.
  let id: String

  /// The id of its parent.
  let parent: String

  /// Its kind.
  let kind: String

  /// Its work state.
  let state: String

  /// Whether the session is in memory.
  let isLive: Bool

  /// Each session in the `children` of a listed session, at each depth.
  ///
  /// - Parameter session: The fields of a listed session.
  /// - Returns: The sessions below it.
  static func all(below session: [String: JSONValue]?) -> [Listed] {
    guard case .array(let children)? = session?["children"] else { return [] }
    return children.flatMap { child -> [Listed] in
      guard let fields = jsonObject(of: child), case .string(let id)? = fields["id"],
        case .string(let parent)? = jsonObject(of: fields["parent"])?["id"],
        case .string(let kind)? = fields["kind"], case .string(let state)? = fields["state"],
        case .bool(let isLive)? = fields["isLive"]
      else { return [] }
      return [Listed(id: id, parent: parent, kind: kind, state: state, isLive: isLive)]
        + all(below: fields)
    }
  }
}

extension RoutedACPAgent {
  /// Whether the table of the live sessions holds a session.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: `true` while the session is in the table.
  func isLive(_ sessionId: SessionId) -> Bool {
    sessions[sessionId] != nil
  }
}
