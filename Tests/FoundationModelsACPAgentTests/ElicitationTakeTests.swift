import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsExtras
@testable import FoundationModelsRouter

/// After a take, the old owner of a session gets no question (card ^mmvyrnk).
///
/// A `session/resume` of a live session from a new connection takes it (D120 c). The updates and
/// the questions of the session go to the new owner from then on. Two paths of the relay kept the
/// old owner:
///
/// 1. An accepted URL flow waits for its completion. `elicitation/complete` goes to the
///    connection that received the create (ACP), and that connection is the old owner. The
///    take withdraws the flow: the relay drops the connection of the flow. When the flow
///    completes, it ends for the ledger and for the URL ids, and no notification goes out: the
///    new owner never got the create, so a notification would name an id that it does not know.
///    The new owner ends the wait with `session/cancel`.
/// 2. A question reads the outbound path, then suspends, and only then it is in the table of the
///    open questions. A take in that time withdrew nothing, and the question went to the old
///    owner. The relay reads the path again when it asks.
///
/// No test has a clock. A test that needs an order holds a step at a gate
/// (``UncancellableHold``). A test that expects nothing on a wire reads the tap of the client end
/// after a round trip of that client: the response comes after each frame that the agent wrote
/// before it.
@Suite(.closesHarnesses) struct ElicitationTakeTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ElicitationTakeTests"

  /// The text that `elicitation/complete` has on the wire.
  private static let completeMethod = "elicitation/complete"

  /// The number of `elicitation/create` requests that one question makes.
  private static let requestsOfOneQuestion = 1

  /// The name of the tool that posts the questions of the tests.
  private static let askingTool = "elicitor"

  // MARK: - An accepted URL flow

  /// A URL flow that completes after the take sends no `elicitation/complete` to the old owner.
  @Test
  func anAcceptedURLFlowSendsNoCompletionToTheOldOwnerAfterATake() async throws {
    let question = try await OpenQuestion.open(
      label: "\(Self.label)-url-flow", answerDelivery: .acceptedAwaitingCompletion, tapsWire: true
    ) { try OpenQuestion.makeURLRequest(elicitationId: $0) }
    let harness = question.fixture.harness
    await question.accept()
    let second = try await Self.openSecondConnection(to: harness.agent)
    harness.agent.connections.take(question.fixture.sessionId, by: second.routedConnection.id)
    await question.relay.withdrawOpenQuestions()

    await question.relay.complete(ElicitationCompletion(elicitationId: question.elicitationId))
    let lines = try await Self.linesAfterARoundTrip(of: harness)

    #expect(!lines.contains { $0.contains(Self.completeMethod) })
    await question.fixture.close()
  }

  /// The flow that moved still ends for the ledger when it completes: the session leaves
  /// `requires_action`.
  @Test
  func aURLFlowThatMovedEndsItsUserWaitWhenItCompletes() async throws {
    let question = try await OpenQuestion.open(
      label: "\(Self.label)-url-wait", answerDelivery: .acceptedAwaitingCompletion
    ) { try OpenQuestion.makeURLRequest(elicitationId: $0) }
    let fixture = question.fixture
    let ledger = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.stateLedger)
    await question.accept()
    let second = try await Self.openSecondConnection(to: fixture.harness.agent)
    fixture.harness.agent.connections.take(fixture.sessionId, by: second.routedConnection.id)
    await question.relay.withdrawOpenQuestions()

    await question.relay.complete(ElicitationCompletion(elicitationId: question.elicitationId))
    let state = await ledger.currentSnapshot()

    #expect(ScriptedPromptFixture.isIdle(state))
    await fixture.close()
  }

  // MARK: - A question that reads its path before the take

  /// A question that read the outbound path before a take, and asks after it, is asked on the
  /// new owner. The relay holds after it read the path, the take comes, and the hold ends.
  @Test
  func aQuestionThatReadItsPathBeforeATakeIsAskedOnTheNewOwner() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [], label: "\(Self.label)-race", resolvesRequests: true)
    let agent = fixture.harness.agent
    let entry = try #require(await agent.sessions[fixture.sessionId])
    let relay = try #require(entry.projector.relay)
    agent.elicitationClaims.release(owner: fixture.sessionId)
    let session = CloseCountingRoutedSession(wrapping: entry.session)
    let second = try await Self.openSecondConnection(to: agent)
    let hold = UncancellableHold()
    defer { hold.release() }
    await relay.holdAfterReadingThePath { _ in await hold.wait() }
    let event = OperationEvent(
      tool: Self.askingTool, op: "elicit", correlationID: "take-race", kind: .elicitation,
      detail: "", elicitation: OpenQuestion.makeFormRequest(elicitationId: ULID()))
    let roundTrip = Task { await relay.relay(event, on: session) }
    try await hold.waitForArrival()
    agent.connections.take(fixture.sessionId, by: second.routedConnection.id)
    await relay.withdrawOpenQuestions()
    hold.release()

    let askedOnTheNewOwner = try await Self.firstToGetACreate(
      old: try #require(fixture.harness.elicitations), new: try #require(second.elicitations))

    await relay.drainOpenRoundTrips()
    await roundTrip.value
    #expect(askedOnTheNewOwner)
    await fixture.close()
  }

  // MARK: - Helpers

  /// Opens a second connection to `agent`, initialized as a client that answers each mode.
  ///
  /// - Parameter agent: The agent.
  /// - Returns: The harness of the second connection.
  /// - Throws: Whatever the handshake throws.
  private static func openSecondConnection(to agent: RoutedACPAgent) async throws
    -> AgentClientHarness
  {
    let second = await AgentClientHarness.makeRecording(agent: agent, resolvesRequests: true)
    _ = try await second.client.initialize(AgentClientHarness.makeInitializeRequest())
    return second
  }

  /// The lines that the client end of the first connection received, read after a round trip of
  /// that client. The response of the round trip comes after each frame that the agent wrote
  /// before it, and the tap records a frame before it hands it on. So the lines hold each frame
  /// that the agent wrote before the call.
  ///
  /// - Parameter harness: The harness of the first connection, with a tap on its client end.
  /// - Returns: The lines, in wire order.
  /// - Throws: What the round trip throws, or a failed requirement when the harness has no tap.
  private static func linesAfterARoundTrip(of harness: AgentClientHarness) async throws -> [String]
  {
    _ = try await harness.connection.listSessions(ListSessionsRequest())
    return await (try #require(harness.wireTap)).lines
  }

  /// Waits for the first `elicitation/create` at one of two clients, and tells which one got it.
  ///
  /// - Parameters:
  ///   - old: The recorder of the old owner.
  ///   - new: The recorder of the new owner.
  /// - Returns: `true` when the new owner got it first.
  private static func firstToGetACreate(
    old: ElicitationWireRecorder, new: ElicitationWireRecorder
  ) async throws -> Bool {
    let first = OneShot()
    let onOld = Task {
      _ = try await old.waitForCreates(count: requestsOfOneQuestion)
      first.fire(false)
    }
    let onNew = Task {
      _ = try await new.waitForCreates(count: requestsOfOneQuestion)
      first.fire(true)
    }
    let askedOnTheNewOwner = try await first.wait(for: "a create on the old or the new owner")
    onOld.cancel()
    onNew.cancel()
    return askedOnTheNewOwner
  }
}
