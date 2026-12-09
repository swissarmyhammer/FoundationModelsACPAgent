import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// A tool call of the scripted stub model whose arguments do not validate gets the coded refusal
/// of Multitool (`ToolInvokerRefusal`) as its tool answer, as a real model gets an answer for a
/// bad call. The turn goes on and ends normally: the bad call does not end the stream.
@Suite(.closesHarnesses) struct ScriptedToolRefusalTests {
  /// The prompt of each test.
  private static let prompt = "Call the skills tool with a bad op."

  /// The text of the pass after the bad call.
  private static let closingText = "The call did not run."

  /// The arguments of a bad call: an `op` that is not text.
  private static let badArgumentsJSON = #"{"op":5}"#

  /// Runs one prompt whose pass makes the bad call, then gives text.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The run and the session of the fixture.
  /// - Throws: Whatever the fixture or the prompt throws.
  private static func runBadCall(label: String) async throws -> (
    run: ScriptedPromptFixture.PromptRun, sessionId: SessionId
  ) {
    let fixture = try await ScriptedPromptFixture.make(
      script: [
        .toolCall(name: SkillOutputProtection.skillsToolName, argumentsJSON: badArgumentsJSON),
        .textDelta(closingText), .endPass,
      ],
      label: "ScriptedToolRefusalTests-\(label)")
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    await fixture.close()
    return (run, fixture.sessionId)
  }

  /// The tool answer of the bad call is the coded refusal of the validation.
  @Test func aBadCallGetsTheCodedRefusalAsItsAnswer() async throws {
    let (run, sessionId) = try await Self.runBadCall(label: "answer")

    let output = try ToolOutputText.of(run.updates, in: sessionId)

    #expect(output.contains(ToolInvokerRefusal.typeMismatchCode), "\(output)")
  }

  /// The turn of the bad call goes on: the text after the call reaches the client.
  @Test func theTurnOfABadCallGoesOnAfterTheCall() async throws {
    let (run, _) = try await Self.runBadCall(label: "turn")

    #expect(ScriptedPromptFixture.agentText(in: run.updates).contains(Self.closingText))
  }
}
