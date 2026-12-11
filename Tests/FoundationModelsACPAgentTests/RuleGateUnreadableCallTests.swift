import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate fails closed for a call that it cannot read (card ^s8gz3tc).
///
/// A text that names `headerSecrets` or `envSecrets` and that is not JSON or a
/// GraphQL document becomes the mark of Multitool
/// (``SecretArgumentRedaction``). When the mark hides a text, the deny rules
/// cannot read the call, so the call never runs: the built-in rules count as the rules of the user do, or
/// `curl ... # headerSecrets` would get past them. A call whose secret value the
/// redaction can remove alone stays readable, and the deny rules check it.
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
    #"return await tools.shell.run({ command: "\#(command)" });"#

  /// A snippet that makes the word and the remote name at run time, so only
  /// the check of the call inside it sees them. It makes the word from its
  /// letters in reverse: Multitool reads a name that the code spells, also in
  /// two joined texts.
  private static let hidingSnippet = """
    const remote = ["ori", "gin"].join("");
    const word = "sterceSredaeh".split("").reverse().join("");
    return await tools.shell.run({
      command: "touch \(RuleGateFixture.shellMark) && git push " + remote + " main # " + word
    });
    """

  /// A snippet without the word, with a command that no rule applies to.
  private static let plainSnippet =
    #"return await tools.shell.run({ command: "touch \#(RuleGateFixture.shellMark)" });"#

  /// The prompt that makes the model make its call.
  private static let prompt = "Do the work."

  /// The answer of each other pass.
  private static let reply = "done"

  /// The push of the group `gitPush` with the word in an argument.
  private static let namingMutation =
    #"mutation { gitPush { push(remote: "\#(remote)", branch: "main # headerSecrets") } }"#

  /// An add of an MCP server of the group `mcpServers`, whose header value is a document with a
  /// literal of a secret field, so the redaction marks a part of that text. The group takes
  /// secret values, so Multitool removes them before the checks of the agent.
  private static let partlyHiddenServerMutation =
    #"mutation { mcpServers { add(input: {id: "partial", url: "https://example.com/mcp", "#
    + #"headers: [{name: "X-Note", value: "mutation { push(input: {headerSecrets: \"main\"}) }"}], "#
    + #"enabled: false}) { id } } }"#

  /// The arguments of a `git` call with the word in a text.
  private static let namingArgumentsJSON =
    #"{"op":"push branch","remote":"\#(remote)","branch":"main # headerSecrets"}"#

  /// The arguments of a `git` call with a text that is a document, whose literal of a secret
  /// field the redaction marks alone.
  private static let partialMarkArgumentsJSON =
    #"{"op":"push branch","remote":"\#(remote)","#
    + #""branch":"mutation { push(input: {headerSecrets: \"main\"}) }"}"#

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
  ///   - withRule: `false` for a session with only the built-in deny rules.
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

  /// A snippet that names the word does not run: the model gets the coded
  /// refusal and its correction.
  @Test func aSnippetThatNamesASecretFieldIsRefused() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.namingSnippet), withRule: true,
      label: "RuleGateUnreadable-snippet")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(output.contains("pass secrets by reference"), "\(output)")
    #expect(!fixture.didRun(RuleGateFixture.shellMark))
  }

  /// A shell call inside a snippet whose command names the word does not run:
  /// Multitool keeps the whole command of a built-in verb, so the deny rule
  /// reads it and denies it.
  @Test func aShellCallInsideASnippetThatNamesASecretFieldIsDeniedByTheRule() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.hidingSnippet), withRule: true,
      label: "RuleGateUnreadable-inner")

    #expect(output.contains(RuleDeniedError.errorCode), "\(output)")
    #expect(!fixture.didRun(RuleGateFixture.shellMark))
  }

  /// A call inside a snippet whose mark hides a text (`InnerCall.hidesText`) does not run,
  /// also when only a part of its arguments has the mark, and also with no deny rule of the
  /// user.
  @Test func anInnerCallThatHidesATextIsRefused() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.script(.endPass), label: "RuleGateUnreadable-hides", withRule: false)
    let session = try #require(
      await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    let check = RuleGateWork.innerCallCheck(
      gate: try #require(session.surface.ruleGate),
      lookup: RuleGateWork.operationLookup(of: session.surface.tools), runShell: nil)

    let verdict = await check(
      InnerCall(
        path: GitPushTool.toolName, op: GitPushTool.toolName,
        argumentsJSON: #"{"remote":"origin","branch":"\#(SecretArgumentPaths.mark) main"}"#,
        facts: [.change], hidesText: true))
    await fixture.prompts.close()

    guard case .deny(let code, _) = verdict else {
      Issue.record("the call was allowed")
      return
    }
    #expect(code == Self.refusalCode)
  }

  /// A tool call of the model whose redaction marks only a part of a text does not run: no
  /// rule can read the part under the mark.
  @Test func aToolCallWithAPartialMarkIsRefused() async throws {
    let (fixture, output) = try await Self.run(
      .toolCall(name: GitPushTool.toolName, argumentsJSON: Self.partialMarkArgumentsJSON),
      withRule: false, label: "RuleGateUnreadable-partial")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A tool call of the model that names the word in a text does not run.
  @Test func aToolCallThatNamesASecretFieldIsRefused() async throws {
    let (fixture, output) = try await Self.run(
      .toolCall(name: GitPushTool.toolName, argumentsJSON: Self.namingArgumentsJSON),
      withRule: true, label: "RuleGateUnreadable-tool")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A GraphQL mutation of the tunnel with the word in an argument does not
  /// run.
  @Test func aTunnelMutationThatNamesASecretFieldIsRefused() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.script(.endPass), label: "RuleGateUnreadable-tunnel")

    let result = try await fixture.prompts.harness.execute(
      sessionId: fixture.prompts.sessionId, query: Self.namingMutation)
    await fixture.prompts.close()

    #expect(result.errorCodes == [Self.refusalCode])
    #expect(!fixture.didRun(GitPushTool.tunnelMark))
  }

  /// A person's mutation of the group `mcpServers` whose arguments hide a part of a text does
  /// not run: no deny rule can read the part under the mark, also when Multitool put the mark
  /// there before the check of the agent.
  @Test func aTunnelMutationOfTheMCPServersThatHidesATextIsRefused() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.script(.endPass), label: "RuleGateUnreadable-servers", withRule: false)

    let result = try await fixture.prompts.harness.execute(
      sessionId: fixture.prompts.sessionId, query: Self.partlyHiddenServerMutation)
    await fixture.prompts.close()

    #expect(result.errorCodes == [Self.refusalCode], "\(result.errors ?? [])")
  }

  /// The same snippet does not run when the user has no deny rule: the
  /// built-in rules cannot check it either.
  @Test func aSnippetThatNamesASecretFieldIsRefusedWithNoDenyRuleOfTheUser() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.namingSnippet), withRule: false,
      label: "RuleGateUnreadable-no-rule")

    #expect(output.contains(Self.refusalCode), "\(output)")
    #expect(!fixture.didRun(RuleGateFixture.shellMark), "\(output)")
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

  /// A snippet without the word runs, also when the user has a deny rule.
  @Test func aSnippetWithNoSecretFieldRuns() async throws {
    let (fixture, output) = try await Self.run(
      ScriptedPromptFixture.makeRunCodeCall(code: Self.plainSnippet), withRule: true,
      label: "RuleGateUnreadable-plain")

    #expect(fixture.didRun(RuleGateFixture.shellMark), "\(output)")
  }
}
