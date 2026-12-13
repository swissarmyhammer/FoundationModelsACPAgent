import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Logging
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// A hot resume: a `session/resume` of a root that is live in this process. A second connection
/// takes the whole live tree (the root and its sub-agent sessions) and the work goes on. Nothing
/// is torn down: the open prompt stays open, the running child stays running, and a pending
/// question of the child is asked once, on the new owner.
@Suite(.closesHarnesses) struct HotResumeTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "HotResumeTests"

  /// The agent that the root session starts.
  private static let childAgent = "worker"

  /// The marker of the prompt of the root session.
  private static let rootMarker = "HOT-RESUME-ROOT"

  /// The marker of the prompt of the child.
  private static let childMarker = "HOT-RESUME-CHILD"

  /// The text that the child plays before it waits.
  private static let childText = "HOT-RESUME-CHILD-TEXT"

  /// The time that the child of a live tree waits after its first update, before it plays its
  /// text. A setup that returns at the first update of the child, and not at its text, then
  /// resumes a child whose history holds no text.
  private static let childTextDelay = Duration.milliseconds(300)

  /// The text that the child plays after the wait.
  private static let childTextAfter = "HOT-RESUME-CHILD-TEXT-AFTER"

  /// The message of the question of the child.
  private static let question = "Which colour do you want?"

  /// The seconds that a test waits for the sync after the response. A sync that does not come
  /// in this time ends the read, and the test fails on its own check.
  private static let syncWaitSeconds = 20

  /// The name of the one field of the question.
  private static let answerField = "answer"

  /// The answer that the user gives.
  private static let answer = "blue"

  /// The number of requests that one question makes at the client.
  private static let requestsOfOneQuestion = 1

  /// The text of the first live update that the child sends while the resume waits.
  private static let windowFirstText = "HOT-RESUME-WINDOW-FIRST"

  /// The text of the second live update that the child sends while the resume waits.
  private static let windowSecondText = "HOT-RESUME-WINDOW-SECOND"

  /// The text that marks the first frame of the replay: the announcement of the child.
  private static let announcementMarker = "subagent_update"

  /// The number of times that each live update of the window reaches the new connection.
  private static let deliveriesOfOneUpdate = 1

  /// The text of an update of the root that the agent records before the take, and sends after
  /// it.
  private static let recordedBeforeTheTakeText = "HOT-RESUME-RECORDED-BEFORE-THE-TAKE"

  /// The number of sends that wait in the gate of the test before the take.
  private static let sendsBeforeTheTake = 1

  /// The title of the permission request of the child.
  private static let permissionTitle = "Run the build?"

  /// The number of requests that reach the new connection while the first frame of the replay
  /// waits, when the agent obeys the rules.
  private static let requestsWhileTheReplayWaits = 0

  /// The capabilities of a client that answers `url` mode only, so it cannot answer the `form`
  /// question of the child.
  private static let urlOnlyCapabilities = ClientCapabilities(
    elicitation: ElicitationCapabilities(url: ElicitationUrlCapabilities()))

  /// The number of decline records that the relay writes for one question that it declines.
  private static let declineRecordsOfOneQuestion = 1

  /// The agent that the child starts: the grandchild.
  private static let leafAgent = "leaf"

  /// The marker of the prompt of the grandchild.
  private static let leafMarker = "HOT-RESUME-LEAF"

  /// The text that the grandchild plays before it waits.
  private static let leafText = "HOT-RESUME-LEAF-TEXT"

  /// The name of the secret reference that the project configuration of a gated tree holds.
  private static let gatedReference = "web-tavily"

  /// The value that the gate of a gated tree gives for its reference.
  private static let gatedSecret = "hot-resume-gate-value"

  /// The project configuration of a gated tree: one secret reference, so each merge of the
  /// configuration reads the gate (``SecretStoreGate``).
  private static let gatedConfigYAML =
    "tools:\n  web:\n    apiKeys:\n      tavily: keychain:\(gatedReference)\n"

  /// The live tree of one test: a root with an open prompt and a running child.
  private struct LiveTree {
    /// The first agent and its first connection.
    let fixture: ScriptedPromptFixture

    /// The task of the open prompt of the root.
    let prompt: Task<PromptResponse, any Error>

    /// The hold that keeps the child running. Release it to let the child end.
    let hold: ScriptedHold

    /// The id of the child session.
    let childId: SessionId

    /// The id of the root session.
    var rootId: SessionId { fixture.sessionId }

    /// The resume request of the root, with a replay from the start.
    var replayRequest: ResumeSessionRequest {
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: rootId,
        replayFrom: .start(ReplayFromStart()))
    }
  }

  /// A live tree whose child sends two live updates when the test releases a second hold: the
  /// window between the take of a resume and the end of its replay.
  private struct WindowTree {
    /// The live tree. Its hold keeps the child running after the two updates.
    let tree: LiveTree

    /// The hold that keeps back the two live updates of the child.
    let window: ScriptedHold
  }

  /// A live tree whose child starts a grandchild when the test releases a window hold. The secret
  /// store of the agent is a gate, so the test can stop a merge of the configuration.
  private struct GatedTree {
    /// The live tree. Its hold keeps the grandchild running.
    let tree: LiveTree

    /// The hold that keeps back the start of the grandchild.
    let window: ScriptedHold

    /// The secret store of the agent.
    let gate: SecretStoreGate
  }

  /// A live tree whose first connection can keep back the first frame of the replay of a later
  /// resume on the same connection.
  private struct HeldReplayTree {
    /// The live tree. Its hold keeps the child running.
    let tree: LiveTree

    /// The agent end of the first connection. It starts disarmed, so the frames of the setup go
    /// through.
    let holder: FrameHoldingTransport
  }

  /// The kind of a question that a child asks.
  enum QuestionKind: CaseIterable, Sendable {
    /// An `elicitation/create`.
    case elicitation

    /// A `session/request_permission`.
    case permission

    /// The step of the child script that asks the question.
    var step: ScriptedPassStep {
      switch self {
      case .elicitation:
        .elicit(message: HotResumeTests.question)
      case .permission:
        .permission(title: HotResumeTests.permissionTitle)
      }
    }

    /// The wire method of the request that asks the question.
    var method: String {
      switch self {
      case .elicitation:
        ElicitationWireRecorder.createMethod
      case .permission:
        ElicitationWireRecorder.permissionMethod
      }
    }
  }

  /// The wire of a hot resume across the window between the take and the replay.
  private struct WindowWire<Observed: Sendable> {
    /// The trace of the resume, with the wire sequence number of each event.
    let trace: [SequencedTraceEvent]

    /// The second connection.
    let second: AgentClientHarness

    /// The model of the resumed root on the second connection.
    let root: SessionModel

    /// What the wait in the window saw while the first frame of the replay waited.
    let observed: Observed
  }

  /// The wire of a hot resume whose child asks a question in the window between the take and the
  /// replay.
  private struct QuestionWindowWire {
    /// The trace of the resume, with the wire sequence number of each event. It holds the agent
    /// requests that came up to the end of the read.
    let trace: [SequencedTraceEvent]

    /// The number of agent requests that reached the new connection while the first frame of the
    /// replay waited.
    let requestsWhileTheReplayWaits: Int

    /// The second connection.
    let second: AgentClientHarness

    /// The model of the resumed root on the second connection.
    let root: SessionModel
  }

  /// The error of a setup step that a test makes fail on purpose.
  private struct SetupFailure: Error {}

  // MARK: - Fixtures

  /// Makes the fixture of a root whose prompt starts the child, with the given steps of the
  /// child.
  ///
  /// - Parameters:
  ///   - childSteps: The steps that the child plays.
  ///   - wire: The transport pair of the first connection.
  ///   - tapsWire: Whether a `WireTap` stands on the client end of the first connection.
  /// - Returns: The fixture.
  /// - Throws: Whatever the fixture throws.
  private static func makeTreeFixture(
    childSteps: [ScriptedPassStep], wire: HarnessWire = .makeInMemory(), tapsWire: Bool = false
  ) async throws -> ScriptedPromptFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    try AgentsToolTests.writeAgent(named: childAgent, in: cwd)
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: childMarker, play: childSteps),
      .onPrompt(
        containing: rootMarker,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childMarker), .endPass]),
      .endPass,
    ]
    return try await ScriptedPromptFixture.make(
      script: script, label: label, workingDirectory: cwd, tapsWire: tapsWire, wire: wire,
      resolvesRequests: true)
  }

  /// Starts a root with an open prompt and a child that runs and waits on a hold.
  ///
  /// The child plays its text ``childTextDelay`` after its first update, as a slow setup of the
  /// child does. The call returns when the first connection holds the text of the child
  /// (``waitForTheTextOfTheChild(of:)``), so the history of the child holds the text at a resume.
  ///
  /// - Parameter tapsWire: Whether a `WireTap` stands on the client end of the first connection.
  /// - Returns: The live tree.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func startLiveTree(tapsWire: Bool = false) async throws -> LiveTree {
    let hold = ScriptedHold()
    let textHold = ScriptedHold()
    let fixture = try await makeTreeFixture(
      childSteps: [
        .holdUntilReleased(textHold), .textDelta(childText), .holdUntilReleased(hold), .endPass,
      ], tapsWire: tapsWire)
    return try await openPrompt(of: fixture, hold: hold) { tree in
      async let lateText: Void = release(textHold, after: childTextDelay)
      try await waitForTheTextOfTheChild(of: tree)
      await lateText
    }
  }

  /// Releases a hold after a delay. A cancelled sleep releases the hold at once.
  ///
  /// - Parameters:
  ///   - hold: The hold.
  ///   - delay: The time before the release.
  private static func release(_ hold: ScriptedHold, after delay: Duration) async {
    try? await Task.sleep(for: delay)
    hold.release()
  }

  /// Starts a root with an open prompt and a child that plays its text, waits on the window hold,
  /// then sends two live updates, and then waits on the hold of the tree. The call returns when
  /// the first connection holds the text of the child (``waitForTheTextOfTheChild(of:)``).
  ///
  /// - Returns: The tree and its window hold.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func startWindowTree() async throws -> WindowTree {
    let window = ScriptedHold()
    let hold = ScriptedHold()
    let fixture = try await makeTreeFixture(childSteps: [
      .textDelta(childText), .holdUntilReleased(window), .textDelta(windowFirstText),
      .textDelta(windowSecondText), .holdUntilReleased(hold), .endPass,
    ])
    let tree = try await openPrompt(
      of: fixture, hold: hold, settledBy: waitForTheTextOfTheChild(of:))
    return WindowTree(tree: tree, window: window)
  }

  /// Starts a root with an open prompt and a child that plays its text, waits on the window hold,
  /// then asks one question, and then plays its next text. The call returns when the first
  /// connection holds the text of the child (``waitForTheTextOfTheChild(of:)``).
  ///
  /// - Parameter kind: The kind of the question.
  /// - Returns: The tree and its window hold.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func startQuestionWindowTree(asking kind: QuestionKind) async throws -> WindowTree
  {
    let window = ScriptedHold()
    let fixture = try await makeTreeFixture(childSteps: [
      .textDelta(childText), .holdUntilReleased(window), kind.step, .textDelta(childTextAfter),
      .endPass,
    ])
    let tree = try await openPrompt(
      of: fixture, hold: ScriptedHold(), settledBy: waitForTheTextOfTheChild(of:))
    return WindowTree(tree: tree, window: window)
  }

  /// Starts a root with an open prompt and a child that asks one question.
  ///
  /// - Returns: The live tree. Its hold is not used.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func startAskingTree() async throws -> LiveTree {
    let fixture = try await makeTreeFixture(
      childSteps: [.elicit(message: question), .textDelta(childTextAfter), .endPass])
    return try await openPrompt(of: fixture, hold: ScriptedHold()) { _ in
      let recorder = try #require(fixture.harness.elicitations)
      _ = try await recorder.waitForCreates(count: requestsOfOneQuestion)
    }
  }

  /// Starts a root with an open prompt and a child that plays its text, waits on the window
  /// hold, and then starts a grandchild. The grandchild plays its text and waits on the hold of
  /// the tree. The project configuration holds a secret reference, and the secret store of the
  /// agent is a gate. The call returns when the first connection holds the text of the child, so
  /// no update of the tree is on its way then.
  ///
  /// - Returns: The tree, its window hold and its gate.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func startGatedTree() async throws -> GatedTree {
    let window = ScriptedHold()
    let hold = ScriptedHold()
    let gate = SecretStoreGate(giving: gatedSecret)
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    try AgentsToolTests.writeAgent(
      named: childAgent, in: cwd, tools: AgentsToolTests.agentsToolName)
    try AgentsToolTests.writeAgent(named: leafAgent, in: cwd)
    let script: [ScriptedPassStep] = [
      .onPrompt(
        containing: leafMarker, play: [.textDelta(leafText), .holdUntilReleased(hold), .endPass]),
      .onPrompt(
        containing: childMarker,
        play: [
          .textDelta(childText), .holdUntilReleased(window),
          AgentsToolTests.startAgentCall(agent: leafAgent, prompt: leafMarker), .endPass,
        ]),
      .onPrompt(
        containing: rootMarker,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childMarker), .endPass]),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: label, workingDirectory: cwd, projectConfigYAML: gatedConfigYAML,
      secretStore: gate,
      resolvesRequests: true)
    let tree = try await openPrompt(
      of: fixture, hold: hold, settledBy: waitForTheTextOfTheChild(of:))
    return GatedTree(tree: tree, window: window, gate: gate)
  }

  /// Starts a root with an open prompt and a child that plays its text and waits on the hold of
  /// the tree. The agent end of the first connection is a disarmed frame holder that keeps the
  /// first announcement after ``FrameHoldingTransport/arm()``. The call returns when the first
  /// connection holds the text of the child, so no update of the tree is on its way then.
  ///
  /// - Returns: The tree and the agent end of its first connection.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func startHeldReplayTree() async throws -> HeldReplayTree {
    let hold = ScriptedHold()
    let wire = HarnessWire.makeInMemory()
    let holder = FrameHoldingTransport(
      wrapping: wire.agentEnd, holdingFirstFrameContaining: announcementMarker, armed: false)
    let fixture = try await makeTreeFixture(
      childSteps: [.textDelta(childText), .holdUntilReleased(hold), .endPass],
      wire: wire.replacingAgentEnd(with: holder))
    let tree = try await openPrompt(
      of: fixture, hold: hold, settledBy: waitForTheTextOfTheChild(of:))
    return HeldReplayTree(tree: tree, holder: holder)
  }

  /// Sends the prompt of the root, waits until the client holds an update of the child, and then
  /// runs `settle` on the tree.
  ///
  /// The returned tree keeps the prompt task open. The test cancels it with
  /// `defer { tree.prompt.cancel() }`, so the task stops on each exit path of the test.
  ///
  /// - Parameters:
  ///   - fixture: The first agent and its connection.
  ///   - hold: The hold of the child script.
  ///   - settle: The last step of the setup, for example a wait for the text of the child.
  /// - Returns: The live tree.
  /// - Throws: Whatever the wait or `settle` throws. The prompt task gets a cancel then, so no
  ///   prompt stays after a setup that fails.
  private static func openPrompt(
    of fixture: ScriptedPromptFixture, hold: ScriptedHold,
    settledBy settle: (LiveTree) async throws -> Void
  ) async throws -> LiveTree {
    let root = fixture.sessionId
    let prompt = Task {
      try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: rootMarker))
    }
    do {
      let updates = try await fixture.collector.wait(for: "an update of the child") { updates in
        updates.contains { $0.sessionId != root }
      }
      let child = try #require(updates.first { $0.sessionId != root }?.sessionId)
      let tree = LiveTree(fixture: fixture, prompt: prompt, hold: hold, childId: child)
      try await settle(tree)
      return tree
    } catch {
      prompt.cancel()
      throw error
    }
  }

  /// Waits until the first connection holds ``childText`` on the stream of the child of a tree.
  ///
  /// The first update of the child can come before the child plays its text. A resume at that
  /// time finds no text in the history of the child, so its replay holds no history of the
  /// child. When the first connection holds the text, the agent recorded it, and no update of
  /// the tree is on its way.
  ///
  /// - Parameter tree: The live tree.
  /// - Throws: Whatever the wait throws.
  private static func waitForTheTextOfTheChild(of tree: LiveTree) async throws {
    let child = tree.childId
    _ = try await tree.fixture.collector.wait(for: "the text of the child") { updates in
      ScriptedPromptFixture.agentText(in: updates.filter { $0.sessionId == child })
        .contains(childText)
    }
  }

  /// Opens a second connection to the agent of the tree, and completes its `initialize`.
  ///
  /// - Parameters:
  ///   - tree: The live tree.
  ///   - wire: The wire of the second connection.
  ///   - capabilities: The capabilities that the second connection sends in `initialize`.
  /// - Returns: The harness of the second connection.
  /// - Throws: Whatever the handshake throws.
  private static func openSecondConnection(
    to tree: LiveTree, over wire: HarnessWire = .makeInMemory(),
    capabilities: ClientCapabilities = ACPClient.advertisedCapabilities
  ) async throws -> AgentClientHarness {
    let second = await AgentClientHarness.makeRecording(
      agent: tree.fixture.harness.agent, wire: wire, resolvesRequests: true)
    _ = try await second.client.initialize(
      AgentClientHarness.makeInitializeRequest(capabilities: capabilities))
    return second
  }

  /// Resumes the root on a second connection and reads its wire up to the snapshot of the child
  /// that follows the response. The read ends after ``syncWaitSeconds`` when the snapshot does
  /// not come. When the request throws, the read gets a cancel at once.
  ///
  /// The fixture session is the resumed root, so the trace keeps its events.
  ///
  /// - Parameters:
  ///   - tree: The live tree.
  ///   - second: The second connection.
  /// - Returns: The trace, in wire order.
  /// - Throws: Whatever the request throws.
  private static func resumeTrace(
    of tree: LiveTree, on second: AgentClientHarness
  ) async throws -> [WireTraceEvent] {
    let child = tree.childId
    // The validator does not read the id of the request.
    let request = WireTraceEvent.resumeRequest(id: .number(1), sessionId: tree.rootId)
    return try await second.connection.subscribeToAllSessions().readResumeTrace(
      startingWith: [request],
      settledBy: { $0.isStateUpdate(of: child) },
      timeout: .seconds(syncWaitSeconds)
    ) {
      _ = try await second.connection.resumeSession(tree.replayRequest)
    }
  }

  /// Resumes the root on a second connection, and lets the child act after the take and before
  /// the replay is out. The first frame of the replay waits in the transport of the second
  /// connection. While it waits, the helper releases the window hold of the child, and runs
  /// `wait` until what the child does in the window is settled. Then the frame goes. No clock
  /// decides the order. The read of the wire ends at the `state_update` of the child after the
  /// response.
  ///
  /// - Parameters:
  ///   - windowTree: The tree and its window hold.
  ///   - wait: The wait in the window. It gets the second connection, and gives what it saw
  ///     while the first frame of the replay waited.
  /// - Returns: The wire of the resume.
  /// - Throws: Whatever the request or a wait throws.
  private static func resumeAcrossTheWindow<Observed: Sendable>(
    of windowTree: WindowTree,
    waitingInTheWindow wait: (AgentClientHarness) async throws -> Observed
  ) async throws -> WindowWire<Observed> {
    let tree = windowTree.tree
    let wire = HarnessWire.makeInMemory()
    let holder = FrameHoldingTransport(
      wrapping: wire.agentEnd, holdingFirstFrameContaining: announcementMarker)
    let second = try await openSecondConnection(
      to: tree, over: wire.replacingAgentEnd(with: holder))
    let child = tree.childId
    var observed: Observed?
    var root: SessionModel?
    let trace = try await second.connection.subscribeToAllSessions().readSequencedResumeTrace(
      startingWith: [WireTraceEvent.resumeRequest(id: .number(1), sessionId: tree.rootId)],
      settledBy: { $0.isStateUpdate(of: child) },
      timeout: .seconds(syncWaitSeconds)
    ) {
      defer { holder.release() }
      let resume = Task { try await second.client.resumeSession(tree.replayRequest) }
      defer { resume.cancel() }
      await holder.waitUntilHolding()
      windowTree.window.release()
      observed = try await wait(second)
      holder.release()
      root = try await resume.value
    }
    return WindowWire(
      trace: trace, second: second, root: try #require(root), observed: try #require(observed))
  }

  /// Resumes the root across the window (``resumeAcrossTheWindow(of:waitingInTheWindow:)``), and
  /// lets the child send its two live updates in the window. The wait in the window ends when
  /// the agent recorded the second update. The projector of the child sends one update at a
  /// time, so the send of the first update is done then.
  ///
  /// - Parameter windowTree: The tree and its window hold.
  /// - Returns: The trace in wire order, and the harness of the second connection.
  /// - Throws: Whatever the request or a wait throws.
  private static func resumeTraceAcrossTheWindow(
    of windowTree: WindowTree
  ) async throws -> (trace: [WireTraceEvent], second: AgentClientHarness) {
    let child = windowTree.tree.childId
    let agent = windowTree.tree.fixture.harness.agent
    let window = try await resumeAcrossTheWindow(of: windowTree) { _ in
      try await waitUntilRecorded(windowSecondText, of: child, in: agent)
    }
    return (window.trace.map(\.event), window.second)
  }

  /// Resumes the root across the window (``resumeAcrossTheWindow(of:waitingInTheWindow:)``), and
  /// lets the child ask its question in the window. The wait in the window ends when the
  /// question is settled (``waitUntilSettled(questionOf:on:)``). The trace then gets the agent
  /// requests of the new connection, in wire order.
  ///
  /// - Parameter windowTree: The tree and its window hold.
  /// - Returns: The wire of the resume.
  /// - Throws: Whatever the request or a wait throws.
  private static func resumeAcrossAQuestionWindow(
    of windowTree: WindowTree
  ) async throws -> QuestionWindowWire {
    let tree = windowTree.tree
    let relay = try #require(
      await tree.fixture.harness.agent.sessions[tree.childId]?.projector.relay)
    let window = try await resumeAcrossTheWindow(of: windowTree) { second in
      let recorder = try #require(second.elicitations)
      try await waitUntilSettled(questionOf: relay, on: recorder)
      return await recorder.agentRequests.count
    }
    let recorder = try #require(window.second.elicitations)
    let requests = try await recorder.waitForAgentRequests(count: requestsOfOneQuestion)
    return QuestionWindowWire(
      trace: window.trace + requests, requestsWhileTheReplayWaits: window.observed,
      second: window.second, root: window.root)
  }

  /// Waits until a question of the window is settled: the new connection got the request, or the
  /// relay of the child withdrew the question to ask it later (``ElicitationRelay/withdrawals()``).
  ///
  /// The wait subscribes to the withdrawals before it reads the count of the withdrawn questions,
  /// so it misses no withdrawal. It uses no clock and no poll. When the stream of the withdrawals
  /// ends before a request or a withdrawal, the wait fails.
  ///
  /// - Parameters:
  ///   - relay: The relay of the child.
  ///   - recorder: The recorder of the agent requests of the new connection.
  /// - Throws: An issue when the stream of the withdrawals ended first.
  private static func waitUntilSettled(
    questionOf relay: ElicitationRelay, on recorder: ElicitationWireRecorder
  ) async throws {
    let withdrawals = relay.withdrawals()
    let isSettled = try await withThrowingTaskGroup(of: Bool.self) { group in
      group.addTask {
        _ = try await recorder.waitForAgentRequests(count: requestsOfOneQuestion)
        return true
      }
      group.addTask {
        if await relay.withdrawnQuestionCount > 0 {
          return true
        }
        return await TestWait.first(of: withdrawals, "a withdrawal of the question") != nil
      }
      defer { group.cancelAll() }
      return try await group.next() == true
    }
    try #require(isSettled, "the withdrawals of the relay ended with no request and no withdrawal")
  }

  /// Resumes the root on the connection that owns it, and lets the child start the grandchild
  /// while the agent serves the request.
  ///
  /// The gate stops the merge of the configuration of the resume, if the resume reads the
  /// configuration before its response. While the merge waits, the helper releases the window
  /// hold of the child, and waits until the agent recorded the text of the grandchild. The
  /// grandchild records its `state_update` before its text, and the child records its own
  /// `state_update` in the same step. Then the gate opens. A resume that does not read the
  /// configuration gives its response first, and the child starts the grandchild after it. No
  /// clock decides the order. The read of the wire ends at the own `state_update` of the
  /// grandchild after the response.
  ///
  /// - Parameter gatedTree: The tree, its window hold and its gate.
  /// - Returns: The trace, in wire order.
  /// - Throws: Whatever the request or a wait throws, or an issue when the read ended before the
  ///   own `state_update` of the grandchild.
  private static func resumeOnTheSameConnection(
    of gatedTree: GatedTree
  ) async throws -> [WireTraceEvent] {
    let tree = gatedTree.tree
    let connection = tree.fixture.harness.connection
    let root = tree.rootId
    let child = tree.childId
    let isGrandchildState: @Sendable (WireTraceEvent) -> Bool = { event in
      if case .update(let stream, let update) = event {
        return stream != root && stream != child && update.isStateUpdate
      }
      return false
    }
    // The validator does not read the id of the request.
    let request = WireTraceEvent.resumeRequest(id: .number(1), sessionId: root)
    let trace = try await connection.subscribeToAllSessions().readResumeTrace(
      startingWith: [request], settledBy: isGrandchildState, timeout: .seconds(syncWaitSeconds)
    ) {
      let gate = gatedTree.gate
      defer { gate.open() }
      let (entries, entry) = AsyncStream.makeStream(of: Bool.self)
      gate.arm { entry.yield(true) }
      let resume = Task {
        defer { entry.yield(false) }
        return try await connection.resumeSession(tree.replayRequest)
      }
      defer { resume.cancel() }
      var signals = entries.makeAsyncIterator()
      if await signals.nextWithDeadline("the next element of signals") == true {
        gatedTree.window.release()
        try await waitUntilAGrandchildRecorded(
          leafText, under: child, in: tree.fixture.harness.agent)
      } else {
        gate.open()
        gatedTree.window.release()
      }
      gate.open()
      _ = try await resume.value
    }
    try #require(trace.last.map(isGrandchildState) == true)
    return trace
  }

  /// Resumes the root on the connection that owns the tree, with an update of `sessionId` that
  /// the agent records before the take and sends after the take.
  ///
  /// A closed gate of the test keeps the send of the update from its record until the first
  /// frame of the replay waits in the agent end of the connection. The take comes before the
  /// replay, so the send runs after the take. Then the gate opens, and the call of the gate waits
  /// until the send is done. Then the replay goes on. No clock decides the order. The read of the
  /// wire ends at the `state_update` of the child after the response.
  ///
  /// - Parameters:
  ///   - heldTree: The tree and the agent end of its first connection.
  ///   - sessionId: The session of the update: the root or the child.
  /// - Returns: The trace, in wire order.
  /// - Throws: Whatever the request or a wait throws.
  private static func resumeOnTheSameConnectionAfterARecord(
    of heldTree: HeldReplayTree, on sessionId: SessionId
  ) async throws -> [WireTraceEvent] {
    let tree = heldTree.tree
    let holder = heldTree.holder
    let connection = tree.fixture.harness.connection
    let gate = SessionAnnouncementGate(isOpen: false)
    let sink = tree.fixture.harness.agent.historySink(for: sessionId, gate: gate)
    let chunk = ContentChunk(
      content: .text(TextContent(text: recordedBeforeTheTakeText)),
      messageId: ACPEventTranslator.makeMessageId())
    let recorded = Task { await sink(.agentMessageChunk(chunk)) }
    defer { recorded.cancel() }
    try await gate.waitUntilKeeping(sendsBeforeTheTake, whileRunning: recorded)
    holder.arm()
    let child = tree.childId
    // The validator does not read the id of the request.
    let request = WireTraceEvent.resumeRequest(id: .number(1), sessionId: tree.rootId)
    return try await connection.subscribeToAllSessions().readResumeTrace(
      startingWith: [request],
      settledBy: { $0.isStateUpdate(of: child) },
      timeout: .seconds(syncWaitSeconds)
    ) {
      defer { holder.release() }
      let resume = Task { try await connection.resumeSession(tree.replayRequest) }
      defer { resume.cancel() }
      await holder.waitUntilHolding()
      await gate.open()
      await recorded.value
      holder.release()
      _ = try await resume.value
    }
  }

  /// Whether a frame of the stream of a session comes in a trace before an index.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - end: The index. Only the events before it count.
  ///   - trace: The trace.
  /// - Returns: `true` when an update on the stream of the session comes before `end`.
  private static func hasFrame(
    of sessionId: SessionId, before end: Int, in trace: [WireTraceEvent]
  ) -> Bool {
    trace.prefix(end).contains { event in
      if case .update(let stream, _) = event {
        return stream == sessionId
      }
      return false
    }
  }

  /// Waits until a session nested in `child` is in the table, and its retained history holds a
  /// text.
  ///
  /// The wait reads the registrations of the agent (``RoutedACPAgent/registrations()``), and it
  /// uses no clock and no poll. It subscribes before it reads the table, so it misses no
  /// registration. When the stream of the registrations ends before the grandchild, the wait
  /// fails.
  ///
  /// The wait guards the wrong-product branch only: the resume reads the configuration before its
  /// response, and the grandchild starts while the merge of the resume waits.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - child: The parent of the grandchild.
  ///   - agent: The agent of the sessions.
  /// - Throws: An issue when the wait ends with no grandchild, or with no text.
  private static func waitUntilAGrandchildRecorded(
    _ text: String, under child: SessionId, in agent: RoutedACPAgent
  ) async throws {
    var registrations = agent.registrations().makeAsyncIterator()
    var grandchild = await agent.sessions[child]?.children.first
    while grandchild == nil,
      await registrations.nextWithDeadline("the next element of registrations") != nil
    {
      grandchild = await agent.sessions[child]?.children.first
    }
    let registered = try #require(
      grandchild, "the registrations of the agent ended with no session nested in \(child)")
    try await waitUntilRecorded(text, of: registered, in: agent)
  }

  /// Waits until the retained history of a session holds a text.
  ///
  /// The wait reads the changes of the history (``RetainedHistory/changes()``), and it uses no
  /// clock and no poll. It subscribes before it reads the history, so it misses no change. When
  /// the stream of the changes ends before the text, the wait fails.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - sessionId: The session.
  ///   - agent: The agent of the session.
  /// - Throws: An issue when the table does not hold the session, or when the changes of its
  ///   history ended with no text.
  private static func waitUntilRecorded(
    _ text: String, of sessionId: SessionId, in agent: RoutedACPAgent
  ) async throws {
    let history = try #require(await agent.sessions[sessionId]?.retainedHistory)
    var changes = history.changes().makeAsyncIterator()
    var isRecorded = recordedText(in: history).contains(text)
    while !isRecorded, await changes.nextWithDeadline("the next element of changes") != nil {
      isRecorded = recordedText(in: history).contains(text)
    }
    try #require(isRecorded, "the changes of the history of \(sessionId) ended with no \(text)")
  }

  /// The agent text in a retained history.
  ///
  /// - Parameter history: The retained history of a session.
  /// - Returns: The text of the agent messages, joined.
  private static func recordedText(in history: RetainedHistory) -> String {
    ReplayedMessage.replayed(in: history.snapshot.replayUpdates(from: .start)).map(\.text)
      .joined()
  }

  /// The positions in a trace of the text chunks on the stream of a session that hold a text.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - session: The session.
  ///   - trace: The trace.
  /// - Returns: The positions, in wire order.
  private static func positions(
    of text: String, on session: SessionId, in trace: [WireTraceEvent]
  ) -> [Int] {
    trace.indices.filter { trace[$0].isAgentText(containing: text, on: session) }
  }

  /// The positions in a trace of the updates on the stream of a session that carry a text: a
  /// live text chunk, or a whole agent message of the replay.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - session: The session.
  ///   - trace: The trace.
  /// - Returns: The positions, in wire order.
  private static func deliveries(
    of text: String, on session: SessionId, in trace: [WireTraceEvent]
  ) -> [Int] {
    trace.indices.filter { index in
      guard case .update(let stream, let update) = trace[index], stream == session else {
        return false
      }
      let replayed = ReplayedMessage.replayed(in: [update]).map(\.text).joined()
      return (update.agentMessageText + replayed).contains(text)
    }
  }

  /// Releases the child, and waits until the open prompt of the root ends.
  ///
  /// - Parameters:
  ///   - tree: The live tree.
  ///   - collector: The collector of the connection that owns the root now.
  /// - Returns: The stop reason of the end of the prompt, from the `idle` state of the root.
  /// - Throws: Whatever the prompt or the wait throws.
  private static func finish(
    _ tree: LiveTree, observedBy collector: UpdateCollector
  ) async throws -> StopReason? {
    tree.hold.release()
    let root = tree.rootId
    let updates = try await collector.wait(for: "the root ends its turn") { updates in
      ScriptedPromptFixture.idleStopReason(in: updates.filter { $0.sessionId == root }) != nil
    }
    _ = try await tree.prompt.value
    return ScriptedPromptFixture.idleStopReason(in: updates.filter { $0.sessionId == root })
  }

  // MARK: - The setup

  /// A setup step that throws after the prompt of the root is open cancels the prompt task. So
  /// no prompt stays after a setup that fails.
  @Test func aSetupStepThatThrowsCancelsTheOpenPrompt() async throws {
    let hold = ScriptedHold()
    let fixture = try await Self.makeTreeFixture(
      childSteps: [.textDelta(Self.childText), .holdUntilReleased(hold), .endPass])
    var prompt: Task<PromptResponse, any Error>?

    await #expect(throws: SetupFailure.self) {
      _ = try await Self.openPrompt(of: fixture, hold: hold) { tree in
        prompt = tree.prompt
        throw SetupFailure()
      }
    }

    #expect(try #require(prompt).isCancelled)
    hold.release()
    await fixture.close()
  }

  // MARK: - The work goes on

  /// A hot resume leaves the open prompt of the root open: it ends as the script says, never
  /// as `cancelled`.
  @Test func aHotResumeDoesNotCancelTheOpenPrompt() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)

    let stopReason = try await Self.finish(tree, observedBy: try #require(second.collector))

    #expect(stopReason == .endTurn)
    await tree.fixture.close()
  }

  /// A hot resume leaves the child running: the child ends its turn after the resume, and the
  /// new connection sees the end.
  @Test func theChildRunEndsNormallyAfterAHotResume() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)
    let child = tree.childId

    tree.hold.release()
    let updates = try await #require(second.collector).wait(for: "the child ends its turn") {
      updates in
      updates.filter { $0.sessionId == child }.contains { notification in
        ScriptedPromptFixture.idleStopReason(in: [notification]) == .endTurn
      }
    }

    #expect(!updates.isEmpty)
    _ = try await tree.prompt.value
    await tree.fixture.close()
  }

  // MARK: - The replay

  /// The replay of the new connection announces the child on the stream of the root, and only then
  /// sends the history of the child.
  @Test func theReplayAnnouncesTheChildBeforeItsHistory() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    let child = tree.childId

    let trace = try await Self.resumeTrace(of: tree, on: second)

    let announced = trace.firstIndex { $0.isAnnouncement(of: child) }
    let history = trace.firstIndex { $0.isHistory(of: child) }
    let announcedAt = try #require(announced)
    let historyAt = try #require(history)
    #expect(announcedAt < historyAt)
    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    await tree.fixture.close()
  }

  /// The replay sends the text of the child under the id of the child, before the response.
  @Test func theReplayHoldsTheHistoryOfTheChildBeforeTheResponse() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    let child = tree.childId

    let trace = try await Self.resumeTrace(of: tree, on: second)

    let response = try #require(trace.firstIndex { $0.isResumeResponse })
    let history = try #require(trace.firstIndex { $0.isHistory(of: child) })
    #expect(history < response)
    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    await tree.fixture.close()
  }

  /// The wire of a hot resume follows the rules of the sub-agent trace validator.
  @Test func theWireOfAHotResumeFollowsTheRulesOfTheValidator() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)

    let trace = try await Self.resumeTrace(of: tree, on: second)

    #expect(SubagentWireTraceValidator().validate(trace) == [])
    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    await tree.fixture.close()
  }

  // MARK: - The window between the take and the replay

  /// A live update that the child sends after the take, while the replay is not out, reaches the
  /// new connection only after the announcement of the child.
  @Test func aLiveUpdateOfTheChildDuringTheReplayComesAfterItsAnnouncement() async throws {
    let windowTree = try await Self.startWindowTree()
    defer { windowTree.tree.prompt.cancel() }
    let child = windowTree.tree.childId

    let (trace, second) = try await Self.resumeTraceAcrossTheWindow(of: windowTree)

    let announcedAt = try #require(trace.firstIndex { $0.isAnnouncement(of: child) })
    let liveAt = try #require(Self.positions(of: Self.windowFirstText, on: child, in: trace).first)
    #expect(announcedAt < liveAt)
    _ = try await Self.finish(windowTree.tree, observedBy: try #require(second.collector))
    await windowTree.tree.fixture.close()
  }

  /// Each live update that the child sends between the take and the end of the replay reaches
  /// the new connection one time, after the response, in the order of the child. The replay does
  /// not hold these updates, so they go with the live traffic.
  @Test func eachLiveUpdateOfTheWindowComesOnceAfterTheResponseInOrder() async throws {
    let windowTree = try await Self.startWindowTree()
    defer { windowTree.tree.prompt.cancel() }
    let child = windowTree.tree.childId

    let (trace, second) = try await Self.resumeTraceAcrossTheWindow(of: windowTree)

    let response = try #require(trace.firstIndex { $0.isResumeResponse })
    let first = Self.positions(of: Self.windowFirstText, on: child, in: trace)
    let next = Self.positions(of: Self.windowSecondText, on: child, in: trace)
    let order = [response] + first + next
    #expect(
      first.count == Self.deliveriesOfOneUpdate && next.count == Self.deliveriesOfOneUpdate
        && order == order.sorted())
    _ = try await Self.finish(windowTree.tree, observedBy: try #require(second.collector))
    await windowTree.tree.fixture.close()
  }

  /// The wire of a hot resume with live updates in the window follows the rules of the sub-agent
  /// trace validator.
  @Test func theWireOfAHotResumeAcrossTheWindowFollowsTheRulesOfTheValidator() async throws {
    let windowTree = try await Self.startWindowTree()
    defer { windowTree.tree.prompt.cancel() }

    let (trace, second) = try await Self.resumeTraceAcrossTheWindow(of: windowTree)

    #expect(SubagentWireTraceValidator().validate(trace) == [])
    _ = try await Self.finish(windowTree.tree, observedBy: try #require(second.collector))
    await windowTree.tree.fixture.close()
  }

  // MARK: - A resume on the connection that owns the tree

  /// A hot resume on the connection that owns the tree, while the child starts a grandchild
  /// during the request. No update of the child or of the grandchild, a `state_update` included,
  /// reaches the wire before the replay announces its session, or before the response. The wire
  /// follows the rules of the sub-agent trace validator.
  @Test func aGrandchildThatStartsDuringAHotResumeOnTheSameConnectionWaitsForTheResponse()
    async throws
  {
    let gatedTree = try await Self.startGatedTree()
    defer { gatedTree.tree.prompt.cancel() }

    let trace = try await Self.resumeOnTheSameConnection(of: gatedTree)

    #expect(SubagentWireTraceValidator().validate(trace) == [])
    await gatedTree.tree.fixture.close()
  }

  /// An update of the child that the agent records before the take of a resume on the
  /// connection that owns the tree, and sends after the take, does not reach the wire before the
  /// replay announces the child.
  @Test func anUpdateOfTheChildRecordedBeforeTheTakeDoesNotComeBeforeItsAnnouncement()
    async throws
  {
    let heldTree = try await Self.startHeldReplayTree()
    defer { heldTree.tree.prompt.cancel() }
    let child = heldTree.tree.childId

    let trace = try await Self.resumeOnTheSameConnectionAfterARecord(of: heldTree, on: child)

    let announcedAt = try #require(trace.firstIndex { $0.isAnnouncement(of: child) })
    #expect(!Self.hasFrame(of: child, before: announcedAt, in: trace))
    _ = try await Self.finish(heldTree.tree, observedBy: heldTree.tree.fixture.collector)
    await heldTree.tree.fixture.close()
  }

  /// An update of the child that the agent records before the take of a resume on the
  /// connection that owns the tree reaches the wire one time, in the replay.
  @Test func anUpdateOfTheChildRecordedBeforeTheTakeComesOnceInTheReplay() async throws {
    let heldTree = try await Self.startHeldReplayTree()
    defer { heldTree.tree.prompt.cancel() }
    let child = heldTree.tree.childId

    let trace = try await Self.resumeOnTheSameConnectionAfterARecord(of: heldTree, on: child)

    let announcedAt = try #require(trace.firstIndex { $0.isAnnouncement(of: child) })
    let recorded = Self.deliveries(of: Self.recordedBeforeTheTakeText, on: child, in: trace)
    #expect(
      recorded.count == Self.deliveriesOfOneUpdate && recorded.allSatisfy { $0 > announcedAt })
    _ = try await Self.finish(heldTree.tree, observedBy: heldTree.tree.fixture.collector)
    await heldTree.tree.fixture.close()
  }

  /// An update of the root that the agent records before the take of a resume on the
  /// connection that owns the tree, and sends after the take, does not reach the wire before the
  /// first frame of the replay. A client cannot tell such an update from the start of the replay.
  @Test func anUpdateOfTheRootRecordedBeforeTheTakeDoesNotComeBeforeTheReplay() async throws {
    let heldTree = try await Self.startHeldReplayTree()
    defer { heldTree.tree.prompt.cancel() }
    let root = heldTree.tree.rootId
    let child = heldTree.tree.childId

    let trace = try await Self.resumeOnTheSameConnectionAfterARecord(of: heldTree, on: root)

    let replayStart = try #require(trace.firstIndex { $0.isAnnouncement(of: child) })
    #expect(!Self.hasFrame(of: root, before: replayStart, in: trace))
    _ = try await Self.finish(heldTree.tree, observedBy: heldTree.tree.fixture.collector)
    await heldTree.tree.fixture.close()
  }

  /// An update of the root that the agent records before the take of a resume on the
  /// connection that owns the tree reaches the wire one time, in the replay.
  @Test func anUpdateOfTheRootRecordedBeforeTheTakeComesOnceInTheReplay() async throws {
    let heldTree = try await Self.startHeldReplayTree()
    defer { heldTree.tree.prompt.cancel() }
    let root = heldTree.tree.rootId
    let child = heldTree.tree.childId

    let trace = try await Self.resumeOnTheSameConnectionAfterARecord(of: heldTree, on: root)

    let replayStart = try #require(trace.firstIndex { $0.isAnnouncement(of: child) })
    let recorded = Self.deliveries(of: Self.recordedBeforeTheTakeText, on: root, in: trace)
    #expect(
      recorded.count == Self.deliveriesOfOneUpdate && recorded.allSatisfy { $0 > replayStart })
    _ = try await Self.finish(heldTree.tree, observedBy: heldTree.tree.fixture.collector)
    await heldTree.tree.fixture.close()
  }

  // MARK: - A question in the window between the take and the replay

  /// A question that the child asks after the take, while the replay is not out, does not reach
  /// the new connection while the first frame of the replay waits.
  @Test(arguments: QuestionKind.allCases)
  func aQuestionOfTheChildInTheWindowWaitsForTheReplay(kind: QuestionKind) async throws {
    let windowTree = try await Self.startQuestionWindowTree(asking: kind)
    defer { windowTree.tree.prompt.cancel() }

    let wire = try await Self.resumeAcrossAQuestionWindow(of: windowTree)

    #expect(wire.requestsWhileTheReplayWaits == Self.requestsWhileTheReplayWaits)
    await windowTree.tree.fixture.close()
  }

  /// The wire of a hot resume with a question of the child in the window follows the rules of
  /// the sub-agent trace validator: the request comes after the announcement of the child, after
  /// the response, and after the snapshot of the child.
  @Test(arguments: QuestionKind.allCases)
  func theWireOfAHotResumeWithAQuestionInTheWindowFollowsTheRulesOfTheValidator(
    kind: QuestionKind
  ) async throws {
    let windowTree = try await Self.startQuestionWindowTree(asking: kind)
    defer { windowTree.tree.prompt.cancel() }

    let wire = try await Self.resumeAcrossAQuestionWindow(of: windowTree)

    let trace = WireTraceEvent.merged(wire.trace)
    #expect(SubagentWireTraceValidator().validate(trace) == [])
    await windowTree.tree.fixture.close()
  }

  /// The answer of the new owner to a question of the window reaches the child, and the child
  /// plays its next text. The question is not lost.
  @Test(arguments: QuestionKind.allCases)
  func theAnswerToAQuestionOfTheWindowReachesTheChild(kind: QuestionKind) async throws {
    let windowTree = try await Self.startQuestionWindowTree(asking: kind)
    defer { windowTree.tree.prompt.cancel() }
    let wire = try await Self.resumeAcrossAQuestionWindow(of: windowTree)
    let child = windowTree.tree.childId

    try await Self.answerQuestion(kind, of: wire.root)
    let updates = try await #require(wire.second.collector).wait(for: "the text after the answer") {
      updates in
      ScriptedPromptFixture.agentText(in: updates.filter { $0.sessionId == child })
        .contains(Self.childTextAfter)
    }

    #expect(!updates.isEmpty)
    _ = try await windowTree.tree.prompt.value
    await windowTree.tree.fixture.close()
  }

  /// A question of the window is asked one time on the new owner, also after the answer: the
  /// held ask and the re-ask after the release do not both send it.
  @Test(arguments: QuestionKind.allCases)
  func aQuestionOfTheWindowIsAskedOnceOnTheNewOwner(kind: QuestionKind) async throws {
    let windowTree = try await Self.startQuestionWindowTree(asking: kind)
    defer { windowTree.tree.prompt.cancel() }
    let wire = try await Self.resumeAcrossAQuestionWindow(of: windowTree)

    try await Self.answerQuestion(kind, of: wire.root)
    _ = try await windowTree.tree.prompt.value
    let requests = try await #require(wire.second.elicitations).agentRequests
    let asked = requests.filter { $0.event.agentRequestMethod == kind.method }

    #expect(asked.count == Self.requestsOfOneQuestion)
    await windowTree.tree.fixture.close()
  }

  /// An update that the agent records before the take, and that goes out after the take, goes to
  /// no connection live (card ^mmvyrnk). The old connection is not the owner any more, and the
  /// replay of the new connection holds the update already, so the new connection does not get
  /// it live a second time. A closed gate of the test keeps the send from the record until after
  /// the take. The test reads the wire of the old connection after a round trip of its client,
  /// which comes after each frame that the agent wrote before it.
  @Test func anUpdateRecordedBeforeTheTakeDoesNotGoToTheOldConnection() async throws {
    let tree = try await Self.startLiveTree(tapsWire: true)
    defer { tree.prompt.cancel() }
    let agent = tree.fixture.harness.agent
    let gate = SessionAnnouncementGate(isOpen: false)
    let sink = agent.historySink(for: tree.rootId, gate: gate)
    let chunk = ContentChunk(
      content: .text(TextContent(text: Self.recordedBeforeTheTakeText)),
      messageId: ACPEventTranslator.makeMessageId())
    let recorded = Task { await sink(.agentMessageChunk(chunk)) }
    defer { recorded.cancel() }
    try await gate.waitUntilKeeping(Self.sendsBeforeTheTake, whileRunning: recorded)
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)

    await gate.open()
    await recorded.value
    _ = try await tree.fixture.harness.connection.listSessions(ListSessionsRequest())
    let lines = await (try #require(tree.fixture.harness.wireTap)).lines

    #expect(!lines.contains { $0.contains(Self.recordedBeforeTheTakeText) })
    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    await tree.fixture.close()
  }

  /// Waits until a collector holds a text chunk of a session. The wait ends after
  /// ``syncWaitSeconds``, and then it throws.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - sessionId: The session.
  ///   - collector: The collector of a connection.
  /// - Returns: The notifications of the collector at the end of the wait.
  /// - Throws: ``ConditionWaitCancelled`` when the text does not come in time.
  private static func waitForText(
    _ text: String, on sessionId: SessionId, in collector: UpdateCollector
  ) async throws -> [UpdateSessionNotification] {
    let delivered = Task {
      try await collector.wait(for: "the text \(text)") { updates in
        updates.contains { $0.sessionId == sessionId && $0.update.agentMessageText.contains(text) }
      }
    }
    let limit = Task {
      try? await Task.sleep(for: .seconds(syncWaitSeconds))
      delivered.cancel()
    }
    defer { limit.cancel() }
    return try await delivered.value
  }

  // MARK: - The owner

  /// The new connection owns the root after the resume.
  @Test func theNewConnectionOwnsTheRootAfterAHotResume() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)

    let owner = tree.fixture.harness.agent.connections.owner(of: tree.rootId)

    #expect(owner == second.routedConnection.id)
    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    await tree.fixture.close()
  }

  /// The old connection gets no update after the resume: what the child makes later goes to the
  /// new connection only.
  @Test func theOldConnectionGetsNoUpdateAfterAHotResume() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)
    let countAtResume = await tree.fixture.collector.updates.count

    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    let countAtEnd = await tree.fixture.collector.updates.count

    #expect(countAtEnd == countAtResume)
    await tree.fixture.close()
  }

  /// The old connection gets no update after a hot resume of a tree of depth two: the child
  /// starts a grandchild after the take, and the grandchild runs. What the child and the
  /// grandchild make goes to the new connection only (card ^mmvyrnk).
  @Test func theOldConnectionGetsNoUpdateOfAGrandchildAfterAHotResume() async throws {
    let gatedTree = try await Self.startGatedTree()
    defer { gatedTree.tree.prompt.cancel() }
    let tree = gatedTree.tree
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)
    let countAtResume = await tree.fixture.collector.updates.count

    gatedTree.window.release()
    _ = try await #require(second.collector).wait(for: "the text of the grandchild") { updates in
      ScriptedPromptFixture.agentText(in: updates).contains(Self.leafText)
    }
    _ = try await Self.finish(tree, observedBy: try #require(second.collector))
    let countAtEnd = await tree.fixture.collector.updates.count

    #expect(countAtEnd == countAtResume)
    await tree.fixture.close()
  }

  /// A second take, from the second connection to a third, leaves the first two connections no
  /// update: what the tree makes after the second take goes to the third connection only (card
  /// ^mmvyrnk).
  @Test func theFirstTwoOwnersGetNoUpdateAfterASecondTake() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: second)
    let third = try await Self.openSecondConnection(to: tree)
    _ = try await Self.resumeTrace(of: tree, on: third)
    let firstCount = await tree.fixture.collector.updates.count
    let secondCount = try await #require(second.collector).updates.count

    _ = try await Self.finish(tree, observedBy: try #require(third.collector))
    let firstCountAtEnd = await tree.fixture.collector.updates.count
    let secondCountAtEnd = try await #require(second.collector).updates.count

    #expect(firstCountAtEnd == firstCount)
    #expect(secondCountAtEnd == secondCount)
    await tree.fixture.close()
  }

  // MARK: - The pending request

  /// A question of the child that waits at the resume is asked on the new owner one time. The
  /// old connection keeps its one request, and gets no second.
  @Test func aPendingQuestionOfTheChildIsAskedOnceOnTheNewOwner() async throws {
    let tree = try await Self.startAskingTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    let recorder = try #require(second.elicitations)

    let root = try await second.client.resumeSession(tree.replayRequest)
    let asked = try await recorder.waitForCreates(count: Self.requestsOfOneQuestion)

    #expect(asked.count == Self.requestsOfOneQuestion)
    try await Self.answerQuestion(.elicitation, of: root)
    _ = try await tree.prompt.value
    await tree.fixture.close()
  }

  /// The old connection does not get the question a second time.
  @Test func theOldConnectionIsNotAskedTheQuestionAgain() async throws {
    let tree = try await Self.startAskingTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    let recorder = try #require(second.elicitations)
    let root = try await second.client.resumeSession(tree.replayRequest)
    _ = try await recorder.waitForCreates(count: Self.requestsOfOneQuestion)

    let oldRequests = await tree.fixture.harness.elicitations?.creates ?? []

    #expect(oldRequests.count == Self.requestsOfOneQuestion)
    try await Self.answerQuestion(.elicitation, of: root)
    _ = try await tree.prompt.value
    await tree.fixture.close()
  }

  /// The answer of the new owner reaches the child, and the child plays its next text.
  @Test func theAnswerOfTheNewOwnerReachesTheChild() async throws {
    let tree = try await Self.startAskingTree()
    defer { tree.prompt.cancel() }
    let second = try await Self.openSecondConnection(to: tree)
    let root = try await second.client.resumeSession(tree.replayRequest)

    try await Self.answerQuestion(.elicitation, of: root)
    let child = tree.childId
    let updates = try await #require(second.collector).wait(for: "the text after the answer") {
      updates in
      ScriptedPromptFixture.agentText(in: updates.filter { $0.sessionId == child })
        .contains(Self.childTextAfter)
    }

    #expect(!updates.isEmpty)
    _ = try await tree.prompt.value
    await tree.fixture.close()
  }

  /// A pending question whose mode the new owner cannot answer ends with `decline` and the
  /// reason `unsupportedMode`, as a question that comes new. The relay writes one `notice` record
  /// of the decline.
  @Test func aPendingQuestionThatTheNewOwnerCannotAnswerWritesOneDeclineRecord() async throws {
    let reasonKey = ACPAgentTelemetry.LogMetadataKey.elicitationDeclineReason
    let unsupportedMode = ElicitationRelay.DeclineReason.unsupportedMode.rawValue
    let records = try await TelemetryCapture.run(forbidding: []) { context in
      let tree = try await Self.startAskingTree()
      defer { tree.prompt.cancel() }
      let second = try await Self.openSecondConnection(
        to: tree, capabilities: Self.urlOnlyCapabilities)
      _ = try await second.client.resumeSession(tree.replayRequest)
      _ = try await tree.prompt.value
      await tree.fixture.close()
      return context.logRecords
    }

    let declines = records.filter { $0.metadata[reasonKey] == .string(unsupportedMode) }
    #expect(declines.count == Self.declineRecordsOfOneQuestion)
  }

  /// Waits until the model of the root holds the question at the model of the child, and
  /// answers it: the user accepts an elicitation with ``answer``, and allows a permission
  /// request.
  ///
  /// - Parameters:
  ///   - kind: The kind of the question.
  ///   - root: The model of the resumed root on the second connection.
  /// - Throws: Whatever the wait throws.
  private static func answerQuestion(_ kind: QuestionKind, of root: SessionModel) async throws {
    try await ObservedValue.wait(for: "the root holds the child") { !root.children.isEmpty }
    let child = try #require(await root.children.first)
    switch kind {
    case .elicitation:
      let pending = try await ElicitationWait.firstPendingElicitation(in: child)
      await MainActor.run {
        child.acceptElicitation(pending.id, content: .object([answerField: .string(answer)]))
      }
    case .permission:
      let pending = try await PermissionWait.firstPendingPermission(in: child)
      await child.selectPermission(
        pending.id, option: PermissionOptionId(rawValue: ScriptedPermission.allowOptionId))
    }
  }

  // MARK: - A failed resume

  /// A hot resume that fails leaves the owner as it was. The direct caller has no connection to
  /// replay through, so the request fails before it takes the session.
  @Test func aFailedHotResumeLeavesTheOwnerAsItWas() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let agent = tree.fixture.harness.agent
    let ownerBefore = agent.connections.owner(of: tree.rootId)

    _ = try? await agent.resumeSession(tree.replayRequest)

    #expect(agent.connections.owner(of: tree.rootId) == ownerBefore)
    _ = try await Self.finish(tree, observedBy: tree.fixture.collector)
    await tree.fixture.close()
  }

  /// A hot resume that fails leaves the live session open, with its prompt running to its end.
  @Test func aFailedHotResumeLeavesTheLiveSessionUsable() async throws {
    let tree = try await Self.startLiveTree()
    defer { tree.prompt.cancel() }
    let agent = tree.fixture.harness.agent

    _ = try? await agent.resumeSession(tree.replayRequest)
    let stopReason = try await Self.finish(tree, observedBy: tree.fixture.collector)

    #expect(stopReason == .endTurn)
    #expect(await agent.sessions[tree.rootId]?.isClosed == false)
    await tree.fixture.close()
  }
}

extension WireTraceEvent {
  /// Whether this event is the response of the resume.
  fileprivate var isResumeResponse: Bool {
    if case .resumeResponse = self {
      return true
    }
    return false
  }

  /// The wire method of this event when it is an agent request, or `nil` for any other event.
  fileprivate var agentRequestMethod: String? {
    if case .agentRequest(_, let method, _) = self {
      return method
    }
    return nil
  }

  /// Whether this event is an announcement of `child`, on any stream.
  ///
  /// - Parameter child: The child.
  /// - Returns: `true` for a `subagent_update` that names `child`.
  fileprivate func isAnnouncement(of child: SessionId) -> Bool {
    if case .update(_, let update) = self {
      return update.announces(child)
    }
    return false
  }

  /// Whether this event is an update on the stream of `child` that is not a `state_update`: a
  /// piece of the history of the child.
  ///
  /// - Parameter child: The child.
  /// - Returns: `true` for such an update.
  fileprivate func isHistory(of child: SessionId) -> Bool {
    if case .update(let stream, let update) = self {
      return stream == child && !update.isStateUpdate
    }
    return false
  }

  /// Whether this event is a `state_update` on the stream of `child`.
  ///
  /// - Parameter child: The child.
  /// - Returns: `true` for such an update.
  fileprivate func isStateUpdate(of child: SessionId) -> Bool {
    if case .update(let stream, let update) = self {
      return stream == child && update.isStateUpdate
    }
    return false
  }
}
