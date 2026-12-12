import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsHooks
import Testing

@testable import FoundationModelsACPAgent

/// Two concurrent calls of one tool get the verdict of their own arguments (card `^2nneffm`).
///
/// The SDK can run two calls of one tool at the same time. Router a52be70e gives each
/// `PreToolUse` event the arguments of the body that it guards (Router card at2bn8f), so the rule
/// gate checks the arguments of the call that runs. The tests here prove the part of the agent:
/// the visitor decides from the arguments of its own event and keeps no state between calls, so
/// a denied call stays denied and an allowed call runs, in any order and at the same time. The
/// claim of the arguments inside Router has its own tests in Router (`ToolHookClaimTests`).
///
/// The rule is `actions: [delete]` and the judge says that each rule applies. A call of the tool
/// `sessions` with the operation `search sessions` only reads: the rule does not select it. A
/// call of the same tool with an operation that is not declared gets each fact, so the rule
/// selects it and the call is denied.
@Suite(.closesHarnesses) struct RuleGateConcurrentCallsTests {
  /// The name of the tool of each call.
  private static let toolName = "sessions"

  /// The arguments of the call that the rule does not select.
  private static let allowedArguments = #"{"op":"search sessions"}"#

  /// The arguments of the call that the rule denies: the operation is not declared.
  private static let deniedArguments = #"{"op":"no such operation"}"#

  /// The number of the pairs of calls of a test.
  private static let pairCount = 8

  /// The rule of each test.
  private static let rule = "---\nactions: [delete]\n---\nNever delete anything.\n"

  /// Opens the session of a test.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The session, with the visitor.
  /// - Throws: Whatever a write or the session throws.
  private static func open(name: String) async throws -> (
    prompts: ScriptedPromptFixture, hook: RuleGateHook
  ) {
    let cwd = makeResolvedDirectory(label: "RuleGateConcurrentCallsTests-\(name)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try rule.write(
      to: rules.appendingPathComponent("delete-rule.md"), atomically: true, encoding: .utf8)
    let prompts = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "RuleGateConcurrentCallsTests-\(name)", workingDirectory: cwd,
      ruleJudgeModel: ScriptedRuleJudge.always)
    await prompts.harness.agent.hooks.dispatcher.drain()
    return (prompts, RuleGateHook(agent: prompts.harness.agent))
  }

  /// Many pairs of calls of one tool, one allowed and one denied, are checked at the same time:
  /// each call gets the verdict of its own arguments.
  @Test func eachConcurrentCallGetsTheVerdictOfItsOwnArguments() async throws {
    let (prompts, hook) = try await Self.open(name: "pairs")
    let session = HookSession(
      sessionID: prompts.sessionId.rawValue, sessionKey: prompts.sessionId.rawValue,
      parentSessionID: nil, workingDirectory: prompts.cwd, dataDirectory: prompts.cwd)

    let blocked = await withTaskGroup(of: (id: String, blocked: Bool).self) { group in
      for index in 0..<Self.pairCount {
        for (kind, arguments) in [("allowed", Self.allowedArguments), ("denied", Self.deniedArguments)] {
          let id = "\(kind)-\(index)"
          group.addTask {
            let event = PreToolUse(toolCallID: id, toolName: Self.toolName, argumentsJSON: arguments)
            let decision = await hook.pre(HookContext(session: session, event: event))
            if case .block = decision {
              return (id, true)
            }
            return (id, false)
          }
        }
      }
      var verdicts: [String: Bool] = [:]
      for await result in group {
        verdicts[result.id] = result.blocked
      }
      return verdicts
    }
    await prompts.close()

    #expect(blocked.count == Self.pairCount * 2)
    for (id, isBlocked) in blocked {
      #expect(isBlocked == id.hasPrefix("denied"), "\(id) blocked: \(isBlocked)")
    }
  }
}
