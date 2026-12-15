import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsExtras

/// The late answer to a question that a real tool asks through `context.elicit` and the relay.
///
/// A call that opens a question answers pending at once, and the turn ends. The question waits for
/// the user, and the state of the session is `requires_action` (the session is idle to Router). The answer comes later. The result of the call is mail
/// that starts a further run, and the turn goes on with the answer. No scripted permission step
/// is involved: the tool is the eliciting tool of the loopback `mcp-test-server`.
///
/// No test waits for a time. Each wait is an update or an event with a deadline (`TestWait`, five
/// times longer on a CI runner), which fails a lost wakeup. The suite has no `.timeLimit`: Swift Testing
/// starts that clock before the test takes its turn at the gate, so a loaded runner spent the limit on
/// the queue (run 49522922949: 6 tests failed at 120 s while nothing waited on a lost wakeup).
@Suite(.closesHarnesses) struct ElicitationLateAnswerTests {
  // MARK: - Constants

  /// The prompt that runs the eliciting tool.
  private static let askPrompt = "Run the eliciting tool pass"

  /// A prompt that runs no tool: the second prompt between the question and its answer.
  private static let otherPrompt = "And meanwhile, say nothing."

  /// The form value of an accept.
  private static let acceptedAnswer = "blue"

  /// How the user answers late.
  enum LateAnswer: String, CaseIterable, Sendable, CustomStringConvertible {
    case accept
    case decline
    case cancel

    var description: String { rawValue }

    /// The text the eliciting loopback tool reflects for this answer.
    var resultText: String { "elicitation \(rawValue)" }
  }

  // MARK: - Steps

  /// Wires the fixture whose scripted model runs the form-eliciting tool when it is prompted with
  /// ``askPrompt``.
  private static func makeFixture(label: String) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.makeLoopback(
      code: ScriptedPromptFixture.loopbackFormSnippet, capabilities: ACPClient.advertisedCapabilities,
      label: label, onPromptContaining: askPrompt, hasToolLayers: false)
  }

  /// Prompts the session of `fixture` with `text`.
  private static func prompt(_ fixture: ScriptedPromptFixture, _ text: String) async throws {
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: text))
  }

  /// Asks the question and waits until the prompt returned with the question open: the pending
  /// envelope of the call was delivered, the turn ended, and the state is `requires_action`. The
  /// ledger of the session reports `requires_action`, not `idle`, while a question waits.
  ///
  /// - Returns: The open question and the updates at that point.
  private static func askAndEndTheTurn(_ fixture: ScriptedPromptFixture) async throws
    -> (question: FoundationModelsACPClient.PendingElicitation, updates: [UpdateSessionNotification])
  {
    try await prompt(fixture, askPrompt)
    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the background run marker and requires_action"
    ) { updates in
      let wire = (try? encodedWireText(of: updates)) ?? ""
      return wire.contains(ACPEventTranslator.backgroundRunText)
        && stateNames(of: updates.map(\.update)).last == "requires_action"
    }
    await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, fixture.sessionId)
    #expect(ScriptedPromptFixture.idleCount(in: updates) == 0)
    return (pending, updates)
  }

  /// Gives the answer of the user to the question.
  private static func answer(
    _ answer: LateAnswer, question: FoundationModelsACPClient.PendingElicitation, in fixture: ScriptedPromptFixture
  ) async {
    await MainActor.run {
      switch answer {
      case .accept:
        fixture.session.acceptElicitation(
          question.id,
          content: .object([ScriptedServer.elicitEchoAnswerField: .string(acceptedAnswer)]))
      case .decline:
        fixture.session.declineElicitation(question.id)
      case .cancel:
        fixture.session.cancelElicitation(question.id)
      }
    }
  }

  /// Waits until the result of the call came: the sequence holds `text`, and the session is idle
  /// again after it. Two further idle updates end the wait too, so a result that never comes fails
  /// the check of the caller at once.
  private static func waitForTheResult(
    _ text: String, in collector: UpdateCollector, idlesBefore: Int
  ) async throws -> [UpdateSessionNotification] {
    try await ScriptedPromptFixture.waitForUpdates(
      of: collector, toReach: "the result \"\(text)\" and an idle after the answer"
    ) { updates in
      let idles = ScriptedPromptFixture.idleCount(in: updates)
      if idles >= idlesBefore + 2 { return true }
      guard idles > idlesBefore, let wire = try? encodedWireText(of: updates) else { return false }
      return wire.contains(text)
    }
  }

  /// Checks that the turn went on after the answer: the result is in the updates, a run started
  /// after the question waited, and the session is idle at the end.
  private static func expectTurnWentOn(
    _ late: LateAnswer, updates: [UpdateSessionNotification]
  ) throws {
    let wire = try encodedWireText(of: updates)
    #expect(wire.contains(late.resultText))
    if late == .accept {
      #expect(wire.contains(acceptedAnswer))
    }
    let names = stateNames(of: updates.map(\.update))
    let lastWait = try #require(names.lastIndex(of: "requires_action"))
    #expect(names[lastWait...].contains("running"))
    #expect(names.last == "idle")
  }

  // MARK: - The late answer

  /// The answer comes after the pending envelope was delivered and the turn ended. The
  /// result mail wakes a further run, and the turn goes on with the answer.
  @Test(arguments: LateAnswer.allCases)
  func anAnswerAfterTheTurnEndedWakesARunWithTheResult(late: LateAnswer) async throws {
    let fixture = try await Self.makeFixture(label: "ElicitationLateAnswerTests-idle-\(late)")
    let (question, beforeAnswer) = try await Self.askAndEndTheTurn(fixture)
    #expect(try !encodedWireText(of: beforeAnswer).contains(late.resultText))

    await Self.answer(late, question: question, in: fixture)
    let updates = try await Self.waitForTheResult(late.resultText, in: fixture.collector, idlesBefore: 0)
    await fixture.close()

    try Self.expectTurnWentOn(late, updates: updates)
  }

  /// A second prompt runs between the question and its answer, and it ends. The
  /// answer after it still wakes a run with the result.
  @Test(arguments: LateAnswer.allCases)
  func anAnswerAfterASecondPromptWakesARunWithTheResult(late: LateAnswer) async throws {
    let fixture = try await Self.makeFixture(label: "ElicitationLateAnswerTests-second-\(late)")
    let (question, _) = try await Self.askAndEndTheTurn(fixture)

    try await Self.prompt(fixture, Self.otherPrompt)
    await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, fixture.sessionId)
    let afterSecond = await fixture.collector.updates
    #expect(try !encodedWireText(of: afterSecond).contains(late.resultText))
    let idlesBefore = ScriptedPromptFixture.idleCount(in: afterSecond)

    await Self.answer(late, question: question, in: fixture)
    let updates = try await Self.waitForTheResult(
      late.resultText, in: fixture.collector, idlesBefore: idlesBefore)
    await fixture.close()

    try Self.expectTurnWentOn(late, updates: updates)
  }
}
