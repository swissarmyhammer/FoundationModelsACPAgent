import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// What a model and a person read when the rule check refuses a call (card ^jr33jde): a check
/// that could not be made says so, with its coded reason and no contradiction, and a question of
/// a child agent run that a rule refused shows to the person as a notice of the session, with no
/// part of the question in it.
@Suite(.closesHarnesses) struct RuleRefusalVisibilityTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleRefusalVisibilityTests"

  /// The prompt that makes the model push with the `git` tool.
  private static let directPrompt = "Push the branch with the git tool, with a failing judge."

  /// The prompt that makes the model push in a snippet.
  private static let snippetPrompt = "Push the branch in a snippet, with a failing judge."

  /// The arguments of the direct call of the `git` tool.
  private static let directArgumentsJSON =
    #"{"op":"push branch","remote":"origin","branch":"main"}"#

  /// The words that a refusal of a check that could not be made must hold.
  private static let couldNotBeMade = "could not be made"

  /// The advice of the text of a failed check of Rules, which contradicts the text of Multitool for
  /// a call inside a snippet: that a retry gives the same result.
  private static let tryAgain = "Try again"

  /// The type of the error of the failing judge, as the text names it.
  private static let judgeErrorType = "ScriptedRuleJudgeError"

  /// The agent that the root session starts.
  private static let childAgent = "asker"

  /// The marker of the prompt of the root session that starts the child.
  private static let rootMarker = "ROOT-STARTS-AN-ASKING-CHILD"

  /// The marker of the prompt of the child.
  private static let childMarker = "CHILD-ASKS-THE-PERSON"

  /// The text of the question of the child. No notice may hold it.
  private static let questionMarker = "WHICH-COLOUR-DOES-THE-PERSON-WANT"

  /// The kind of the notice of a refused question, in its `_meta`.
  private static let noticeKind = "askRefused"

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

  /// A call inside a snippet whose check could not be made gets the same text: the text of the
  /// snippet error adds that a retry gives the same result, so the check text must not say the
  /// opposite.
  @Test func aFailedCheckOfACallInASnippetSaysTheCheckCouldNotBeMade() async throws {
    let output = try await Self.output(
      ofPrompt: Self.snippetPrompt,
      playing: try ScriptedPromptFixture.makeRunCodeCall(code: RuleGateFixture.shellSnippet),
      name: "snippet")

    #expect(output.contains(Self.couldNotBeMade), "\(output)")
    #expect(output.contains(Self.judgeErrorType), "\(output)")
    #expect(!output.contains(Self.tryAgain), "\(output)")
  }

  /// A question of a child run that a rule refuses shows to the person as a notice in the root
  /// session. The notice holds no part of the question.
  @Test func aRefusedQuestionOfAChildRunShowsAsANoticeWithNoQuestionInIt() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-ask-repo")
    try AgentsToolTests.writeAgent(named: Self.childAgent, in: cwd)
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try "---\ntools: [ask]\n---\nNever ask the person anything.\n".write(
      to: rules.appendingPathComponent("no-asking.md"), atomically: true, encoding: .utf8)
    let asking = #"return await tools.ask.text({ message: "\#(Self.questionMarker)" });"#
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [
        .onPrompt(
          containing: Self.childMarker,
          play: [try ScriptedPromptFixture.makeRunCodeCall(code: asking), .endPass]),
        .onPrompt(
          containing: Self.rootMarker,
          play: [
            AgentsToolTests.startAgentCall(agent: Self.childAgent, prompt: Self.childMarker),
            .endPass,
          ]),
        .endPass,
      ]),
      label: "\(Self.label)-ask", workingDirectory: cwd, ruleJudgeModel: ScriptedRuleJudge.always)
    let root = fixture.sessionId
    let prompt = Task {
      try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: Self.rootMarker))
    }
    let ended = try await fixture.collector.wait(for: "the question of the child ends") {
      ChildRunMarketplaceTests.endedCalls(in: $0, otherThan: root) >= 1
    }
    let child = try #require(ended.first { $0.sessionId != root }?.sessionId)
    let output = try ToolOutputText.of(ended, in: child)
    let updates = try await fixture.collector.wait(for: "the notice of the refused question") {
      !Self.askNotices(in: $0, of: root).isEmpty
    }
    let notices = Self.askNotices(in: updates, of: root)
    prompt.cancel()
    await fixture.close()

    #expect(output.contains(RuleDeniedError.errorCode), "\(output)")
    #expect(notices.count == 1, "\(notices)")
    #expect(!notices.joined().contains(Self.questionMarker), "\(notices)")
  }

  /// The text of each notice of a refused question in a session.
  ///
  /// - Parameters:
  ///   - updates: The notifications.
  ///   - session: The session.
  /// - Returns: The text of each such notice: its title, its description and its `_meta`.
  private static func askNotices(in updates: [UpdateSessionNotification], of session: SessionId)
    -> [String]
  {
    updates.filter { $0.sessionId == session }.compactMap { notification -> String? in
      guard case .notice(let notice) = notification.update,
        String(describing: notice.meta).contains(noticeKind)
      else {
        return nil
      }
      return String(describing: notice)
    }
  }
}
