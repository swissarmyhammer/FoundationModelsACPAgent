import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate fails closed for a call that it cannot read (card ^s8gz3tc).
///
/// A text that names `headerSecrets` or `envSecrets` and that is not JSON or a
/// GraphQL document becomes the mark of Multitool as a whole
/// (``SecretArgumentRedaction``). The deny rules then cannot read the call, so
/// the call does not run when the session has a deny rule. With no deny rule,
/// it runs. A call whose secret value the redaction can remove alone stays
/// readable, and the deny rules check it.
///
/// The judge says that the rule applies when the action holds the remote name,
/// so it cannot see a push in a call that became the mark.
@Suite(.closesHarnesses) struct RuleGateUnreadableCallTests {
  /// The code of the refusal.
  private static let refusalCode = "SECRET_FIELD_UNREADABLE"

  /// The remote of each push.
  private static let remote = "origin"

  /// The secret value of the readable call. No output may hold it.
  private static let secret = "marker-s8gz3tc-2f90"

  /// The shell command with the word in a comment.
  private static let command =
    "touch \(RuleGateFixture.shellMark) && git push \(remote) main # headerSecrets"

  /// A snippet that names the word in its code, so the check of the model
  /// call cannot read it.
  private static let namingSnippet =
    #"return await tools.shell.execute({ command: "\#(command)" });"#

  /// A snippet that makes the word and the remote name at run time, so only
  /// the check of the call inside it sees them.
  private static let hidingSnippet = """
    const remote = ["ori", "gin"].join("");
    return await tools.shell.execute({
      command: "touch \(RuleGateFixture.shellMark) && git push " + remote + " main # header" + "Secrets"
    });
    """

  /// A snippet without the word, with a command that no rule applies to.
  private static let plainSnippet =
    #"return await tools.shell.execute({ command: "touch \#(RuleGateFixture.shellMark)" });"#

  /// The prompt that makes the model make its call.
  private static let prompt = "Do the work."

  /// The answer of each other pass.
  private static let reply = "done"

  /// The push of the tunnel with the word in an argument.
  private static let namingMutation =
    #"mutation { push(remote: "\#(remote)", branch: "main # headerSecrets") }"#

  /// The arguments of a `git` call with the word in a text.
  private static let namingArgumentsJSON =
    #"{"op":"push branch","remote":"\#(remote)","branch":"main # headerSecrets"}"#

  /// The arguments of a `git` call with a secret value that the redaction can
  /// remove alone.
  private static let secretArgumentsJSON =
    #"{"op":"push branch","remote":"\#(remote)","branch":"main","#
    + #""headerSecrets":[{"name":"Authorization","value":"\#(secret)"}]}"#

  /// The script: a judge prompt says that the rule applies when it holds the
  /// remote name; the test prompt plays `call`.
  ///
  /// - Parameter call: The tool call of the model.
  /// - Returns: The script.
  private static func script(_ call: ScriptedPassStep) -> [ScriptedPassStep] {
    let mostRules = RuleGateFixture.mostJudgedRules
    let judge: [ScriptedPassStep] =
      [.onPrompt(containing: remote, play: ScriptedRuleJudge.steps(matches: true, mostRules: mostRules))]
      + ScriptedRuleJudge.steps(matches: false, mostRules: mostRules)
    return [
      .onPrompt(containing: ScriptedRuleJudge.marker, play: judge),
      .onPrompt(containing: prompt, play: [call, .endPass]),
      .textDelta(reply), .endPass,
    ]
  }

  /// Runs one model call in a session.
  ///
  /// - Parameters:
  ///   - call: The tool call of the model.
  ///   - withRule: `false` for a session with no deny rule.
  ///   - label: The prefix of the folders.
  /// - Returns: The fixture, and the output of the tool call.
  /// - Throws: Whatever the fixture or the prompt throws.
  private static func run(
    _ call: ScriptedPassStep, withRule: Bool, label: String
  ) async throws -> (fixture: RuleGateFixture, output: String) {
    let fixture = try await RuleGateFixture.make(
      script: script(call), label: label, withRule: withRule)
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()
    return (fixture, output)
  }

  /// A snippet that names the word does not run when the session has a deny
  /// rule: the model gets the coded refusal and its correction.
  @Test func aSnippetThatNamesASecretFieldIsRefused() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.namingSnippet), withRule: true,
      label: "RuleGateUnreadable-snippet")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(output.contains("pass secrets by reference"), "\(output)")
    #expect(!fixture.didRun(RuleGateFixture.shellMark))
  }

  /// A shell call inside a snippet whose command names the word does not run
  /// when the session has a deny rule.
  @Test func aCallInsideASnippetThatNamesASecretFieldIsRefused() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.hidingSnippet), withRule: true,
      label: "RuleGateUnreadable-inner")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(!fixture.didRun(RuleGateFixture.shellMark))
  }

  /// A tool call of the model that names the word in a text does not run when
  /// the session has a deny rule.
  @Test func aToolCallThatNamesASecretFieldIsRefused() async throws {
    let (fixture, output) = try await Self.run(
      .toolCall(name: GitPushTool.toolName, argumentsJSON: Self.namingArgumentsJSON),
      withRule: true, label: "RuleGateUnreadable-tool")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A GraphQL mutation of the tunnel with the word in an argument does not
  /// run when the session has a deny rule.
  @Test func aTunnelMutationThatNamesASecretFieldIsRefused() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.script(.endPass), label: "RuleGateUnreadable-tunnel")

    let result = try await fixture.prompts.harness.execute(
      endpoint: GitPushTool.toolName, sessionId: fixture.prompts.sessionId,
      query: Self.namingMutation)
    await fixture.prompts.close()

    #expect(result.errorCodes == [Self.refusalCode])
    #expect(!fixture.didRun(GitPushTool.tunnelMark))
  }

  /// The same snippet runs when the session has no deny rule.
  @Test func aSnippetThatNamesASecretFieldRunsWithNoDenyRule() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.namingSnippet), withRule: false,
      label: "RuleGateUnreadable-no-rule")

    #expect(!output.contains(Self.refusalCode), "\(output)")
    #expect(fixture.didRun(RuleGateFixture.shellMark), "\(output)")
  }

  /// A call with a secret value that the redaction can remove alone is
  /// checked by the deny rule, and the output holds no secret value.
  @Test func aReadableCallWithASecretValueIsCheckedByTheRule() async throws {
    let (fixture, output) = try await Self.run(
      .toolCall(name: GitPushTool.toolName, argumentsJSON: Self.secretArgumentsJSON),
      withRule: true, label: "RuleGateUnreadable-readable")

    #expect(output.contains("Denied by rule"), "\(output)")
    #expect(!output.contains(Self.secret), "\(output)")
    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A snippet without the word runs, also when the session has a deny rule.
  @Test func aSnippetWithNoSecretFieldRuns() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.plainSnippet), withRule: true,
      label: "RuleGateUnreadable-plain")

    #expect(fixture.didRun(RuleGateFixture.shellMark), "\(output)")
  }
}
