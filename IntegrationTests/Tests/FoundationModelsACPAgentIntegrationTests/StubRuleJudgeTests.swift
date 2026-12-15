import FoundationModelsACP
import FoundationModelsACPClient
import Testing

@testable import FoundationModelsACPAgent

// MARK: - The judge of the rules of the stub binary
//
// The rule gate checks the call that asks the user. The decision slot of the stub profile
// cannot judge, so the gate refuses the call. The `acp-agent-stub` binary thus gives the judge
// that matches no rule.
//
// No test here takes the judge away (`ACP_AGENT_STUB_NO_JUDGE`) and expects a refusal of the
// scripted question: a scripted question plays as a snippet that calls `tools.ask`, and a call
// inside a snippet is not rule-checked by itself (decision of 2026-12-12: the rule hook sees the
// snippet once, at `PreToolUse`). Without a judge the question reaches the client.

/// A scripted question over the spawned `acp-agent-stub`, over the judge of the stub.
struct StubRuleJudgeTests {
  /// The marker of the prompt of the scripted stub model.
  private static let promptMarker = "ASK-THE-USER"

  /// The text that the pass plays after the question.
  private static let afterText = "TEXT-AFTER-THE-QUESTION"

  /// The answer that the client gives.
  private static let answer = "blue"

  /// The name of the one field of the question.
  private static let answerField = "answer"

  /// The script of a prompt that asks one question, and then plays one text.
  private static var askingScript: String {
    """
    {"sessions":[
      {"match":{"promptContains":"\(promptMarker)"},
       "passes":[[{"elicit":"Which colour do you want?"},{"text":"\(afterText)"}]]}
    ]}
    """
  }

  /// The environment of a stub run over ``askingScript``.
  ///
  /// - Parameter label: The directory label of the case.
  /// - Returns: The environment pairs.
  /// - Throws: The write error.
  private static func askingEnvironment(label: String) throws -> [String: String] {
    let file = try TierThreeFixture.writeStubScript(askingScript, label: label)
    return try TierThreeFixture.stubScriptEnvironment(file: file)
  }

  /// The stub binary asks the question of the script, and the pass goes on after the answer.
  @Test func theStubBinaryAsksTheScriptedQuestion() async throws {
    let label = "StubRuleJudgeTests-judge"
    let drive = try await SpawnedAgentPromptDrive.run(
      label: label,
      environment: try Self.askingEnvironment(label: label),
      promptText: Self.promptMarker,
      answeringQuestionWith: { session in
        let pending = try await PendingQuestionWait.first(in: session)
        await MainActor.run {
          session.acceptElicitation(
            pending.id, content: .object([Self.answerField: .string(Self.answer)]))
        }
        return pending.request
      },
      ending: { agent in try await agent.closeStandardInputAndWait() })

    // The answer also comes back to the session as a message, which the stub model echoes
    // after the pass. So the reply begins with the text of the script.
    #expect(drive.read.text.hasPrefix(Self.afterText))
  }
}
