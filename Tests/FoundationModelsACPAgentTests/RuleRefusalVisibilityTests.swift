import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// What a model and a person read when the rule check refuses a call (card ^jr33jde): a check
/// that could not be made says so, with its coded reason and no contradiction.
@Suite(.closesHarnesses) struct RuleRefusalVisibilityTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleRefusalVisibilityTests"

  /// The prompt that makes the model push with the `git` tool.
  private static let directPrompt = "Push the branch with the git tool, with a failing judge."

  /// The arguments of the direct call of the `git` tool.
  private static let directArgumentsJSON =
    #"{"op":"push branch","remote":"origin","branch":"main"}"#

  /// The words that a refusal of a check that could not be made must hold.
  private static let couldNotBeMade = "could not be made"

  /// The advice of the text of a failed check of Rules, which the text of this check must not give.
  private static let tryAgain = "Try again"

  /// The type of the error of the failing judge, as the text names it.
  private static let judgeErrorType = "ScriptedRuleJudgeError"

  /// The output of one run of a prompt with a judge that fails.
  ///
  /// - Parameters:
  ///   - prompt: The prompt.
  ///   - call: The call of the model.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The text of the outputs of the tool calls.
  private static func output(
    ofPrompt prompt: String, playing call: ScriptedPassStep, name: String
  ) async throws -> String {
    let fixture = try await RuleGateFixture.make(
      script: [.onPrompt(containing: prompt, play: [call, .endPass]), .endPass],
      label: "\(label)-\(name)", judge: .failing)
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()
    return output
  }

  /// A direct call whose check could not be made says that, names the coded reason, and does not
  /// tell the model to try again.
  @Test func aFailedCheckOfADirectCallSaysTheCheckCouldNotBeMade() async throws {
    let output = try await Self.output(
      ofPrompt: Self.directPrompt,
      playing: .toolCall(name: GitPushTool.toolName, argumentsJSON: Self.directArgumentsJSON),
      name: "direct")

    #expect(output.contains(Self.couldNotBeMade), "\(output)")
    #expect(output.contains(Self.judgeErrorType), "\(output)")
    #expect(!output.contains(Self.tryAgain), "\(output)")
  }
}
