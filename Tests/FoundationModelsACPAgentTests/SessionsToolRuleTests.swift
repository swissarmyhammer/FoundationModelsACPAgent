import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// A deny rule on `read message` covers a DIRECT call of the `sessions` tool that gives the
/// text of a message (card ^76zvw0j), and a short id of a session does not hide a call from a
/// rule about one session.
///
/// The rule gate sees a direct call with the one operation of the call. The tool asks the
/// check of the host about each read of content that the call gives, when the host gives the
/// tool that check.
///
/// The judge is the flash slot of the stub profile: it plays a script. No model loads.
@Suite(.closesHarnesses) struct SessionsToolRuleTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionsToolRuleTests"

  /// The name of the rule file of each test, in the project layer.
  private static let ruleName = "person-rule"

  /// The full id of the rule of each test.
  private static let ruleID = "project:\(ruleName)"

  /// The text of the prompt of each test.
  private static let prompt = "Call the sessions tool now."

  /// A session id that no session of a test has.
  private static let otherSessionID = "01ARZ3NDEKTSV4RRFFQ69G5FAV"

  /// A short id: a name of a session that is not a session id.
  private static let shortSessionID = "q69g5fa"

  /// The call of the action of a `read message`, as the prompt of the judge shows it. The
  /// call of the model itself has the operation of the call, not this one.
  private static let readMessageAction = "sessions.read message"

  /// The words of the text that the judge gets about a session that is not proved.
  private static let unprovedSessionWords = "can be any session"

  /// A rule that selects each read of the text of a message.
  private static let readMessageRule = """
    ---
    actions: [read]
    commands: [sessions read message]
    ---
    Never read the text of a message.

    """

  /// A rule that is limited to one session.
  private static let oneSessionRule = """
    ---
    actions: [read]
    commands: [sessions read message]
    ---
    Never read a message of the session \(otherSessionID).

    """

  /// The arguments of one direct call of each operation that gives the text of a message.
  private static let contentCalls = [
    #"{"op":"read session"}"#,
    #"{"op":"export session"}"#,
    #"{"op":"search sessions","query":"heliotrope"}"#,
    #"{"op":"read inbox"}"#,
  ]

  /// Runs one prompt whose model calls the `sessions` tool one time.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file, or `nil` for no rule file.
  ///   - judge: The judge.
  ///   - argumentsJSON: The arguments of the call.
  /// - Returns: The text of the output of the call.
  /// - Throws: Whatever a write, the session or the prompt throws.
  private static func output(
    rule: String?, judge: ShellJudge, argumentsJSON: String
  ) async throws -> String {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    if let rule {
      let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
      try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
      try rule.write(
        to: rules.appendingPathComponent("\(ruleName).md"), atomically: true, encoding: .utf8)
    }
    let script: [ScriptedPassStep] = [
      judge.step,
      .onPrompt(
        containing: prompt,
        play: [.toolCall(name: "sessions", argumentsJSON: argumentsJSON), .endPass]),
      .textDelta("done"), .endPass,
    ]
    let prompts = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: cwd,
      ruleJudgeModel: nil)
    let run = try await ScriptedPromptFixture.runPrompt(on: prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: prompts.sessionId)
    await prompts.close()
    return output
  }

  /// A `read message` deny rule refuses a direct call of each operation that gives the text of
  /// a message, and the answer names the rule. The judge objects only to the read of a
  /// message, so the call of the model itself runs through the gate, and the tool asks about
  /// the read.
  @Test(arguments: contentCalls)
  func aReadMessageRuleRefusesADirectCall(argumentsJSON: String) async throws {
    let output = try await Self.output(
      rule: Self.readMessageRule, judge: .objects(to: Self.readMessageAction),
      argumentsJSON: argumentsJSON)

    #expect(output.contains(RuleDeniedError.errorCode), "\(output)")
    #expect(output.contains(Self.ruleID), "\(output)")
  }

  /// With no rule of a person, a direct call of each operation is not denied.
  @Test(arguments: contentCalls)
  func aDirectCallWithNoRuleIsNotDenied(argumentsJSON: String) async throws {
    let output = try await Self.output(rule: nil, judge: .never, argumentsJSON: argumentsJSON)

    #expect(!output.contains(RuleDeniedError.errorCode), "\(output)")
  }

  /// A short id does not prove that a call is about another session, so the judge reads that
  /// the session can be any session, and a rule about one session refuses the call.
  @Test func aRuleAboutOneSessionRefusesACallWithAShortID() async throws {
    let output = try await Self.output(
      rule: Self.oneSessionRule, judge: .objects(to: Self.unprovedSessionWords),
      argumentsJSON: #"{"op":"read session","id":"\#(Self.shortSessionID)"}"#)

    #expect(output.contains(RuleDeniedError.errorCode), "\(output)")
    #expect(output.contains(Self.ruleID), "\(output)")
  }

  /// Arguments that cannot be read prove no session, so the judge reads that the session can
  /// be any session.
  @Test func aSessionsCallWithUnreadableArgumentsProvesNoSession() {
    let call = InnerCall(
      path: "sessions.read", op: "read message", argumentsJSON: #"{"sessionReference":"#,
      facts: [.read])

    let code = RuleGateWork.work(of: call).subject(home: URL(filePath: "/")).code

    #expect(code.contains(Self.unprovedSessionWords), "\(code)")
  }

  /// A full session id is proved, so the judge gets no such text.
  @Test func aCallWithAFullSessionIDGetsNoTextAboutAnUnprovedSession() async throws {
    let output = try await Self.output(
      rule: Self.oneSessionRule, judge: .objects(to: Self.unprovedSessionWords),
      argumentsJSON: #"{"op":"read session","id":"01BX5ZZKBKACTAV9WEVGEMMVRZ"}"#)

    #expect(!output.contains(RuleDeniedError.errorCode), "\(output)")
  }
}
