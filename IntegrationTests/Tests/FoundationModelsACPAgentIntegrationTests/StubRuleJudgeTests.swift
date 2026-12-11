import FoundationModelsACP
import FoundationModelsACPClient
import Testing

@testable import FoundationModelsACPAgent

// MARK: - The judge of the rules of the stub binary
//
// The rule gate checks the call that asks the user. The scripted flash slot of the stub model
// cannot judge, so the gate refuses the call. The `acp-agent-stub` binary thus gives the judge
// that matches no rule. `ACP_AGENT_STUB_NO_JUDGE` takes that judge away, so a client can test
// what it sees when the gate refuses a call.

/// A scripted question over the spawned `acp-agent-stub`, with and with no judge of its own.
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

  /// With `ACP_AGENT_STUB_NO_JUDGE`, the gate refuses the call that asks: no question comes,
  /// and the pass ends with the text of the failure.
  @Test func theStubBinaryWithNoJudgeRefusesTheScriptedQuestion() async throws {
    let label = "StubRuleJudgeTests-no-judge"
    let environment = try Self.askingEnvironment(label: label)
      .merging([TierThreeFixture.stubNoJudgeVariable: "1"]) { _, value in value }

    let drive = try await SpawnedAgentPromptDrive.run(
      label: label,
      environment: environment,
      promptText: Self.promptMarker,
      ending: { agent in try await agent.closeStandardInputAndWait() })

    #expect(drive.read.text == ScriptedElicitation.failedText)
  }
}
