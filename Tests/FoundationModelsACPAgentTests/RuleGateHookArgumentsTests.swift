import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsHooks
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate decides a hooked call on its arguments, and never on the id of the call. Router
/// gives the event the raw JSON of the arguments of the call itself, and refuses a hooked call
/// whose arguments give no content. The hook is a second wall: it refuses such a call too.
/// No model loads.
@Suite(.closesHarnesses) struct RuleGateHookArgumentsTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateHookArgumentsTests"

  /// The id of the calls of these tests: the one id that each call has, so that no decision can
  /// come from the id.
  private static let sharedCallID = "call-shared"

  /// A call of `graphql` that the document check lets run.
  private static let runnableArguments = #"{"query":"{ __typename }"}"#

  /// A call of `graphql` that the document check refuses: one response key names two fields.
  private static let refusedArguments = #"{"query":"{ a: __typename a: __schema { types { name } } }"}"#

  /// Arguments that give no content, and the tool that gets them.
  static let emptyArguments: [(tool: String, argumentsJSON: String)] = [
    (ToolCatalog.graphQLToolName, ""),
    (ToolCatalog.graphQLToolName, "   "),
    ("files", ""),
    ("files", "   "),
  ]

  /// The answer of the hook for one call.
  ///
  /// - Parameters:
  ///   - tool: The name of the tool.
  ///   - argumentsJSON: The arguments of the call, as JSON text.
  ///   - fixture: The agent and its session.
  /// - Returns: The answer.
  private static func decision(
    of tool: String, argumentsJSON: String, in fixture: DeviceSessionFixture
  ) async -> PreDecision<PreToolUse> {
    let directory = fixture.workingDirectory
    return await RuleGateHook(agent: fixture.agent).pre(
      HookContext(
        session: HookSession(
          sessionID: fixture.sessionId.rawValue, sessionKey: fixture.sessionId.rawValue,
          parentSessionID: nil, workingDirectory: directory, dataDirectory: directory),
        event: PreToolUse(
          toolCallID: sharedCallID, toolName: tool, argumentsJSON: argumentsJSON)))
  }

  /// Opens one session of the stub agent.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The session.
  /// - Throws: Whatever the composition or the wire throws.
  private static func session(name: String) async throws -> DeviceSessionFixture {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      ruleJudgeModel: NoMatchRuleJudgeModel())
    return try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
  }

  /// The hook blocks a call whose arguments give no content.
  @Test(arguments: emptyArguments)
  func aCallWithNoContentInItsArgumentsIsBlocked(tool: String, argumentsJSON: String)
    async throws
  {
    let fixture = try await Self.session(name: "empty-\(tool)")

    let decision = await Self.decision(of: tool, argumentsJSON: argumentsJSON, in: fixture)
    await fixture.harness.close()

    guard case .block = decision else {
      Issue.record("the call runs: \(decision)")
      return
    }
  }

  /// A refused call and a call that runs have the same id: the answer follows the arguments, in
  /// each order of the two calls.
  @Test(arguments: [true, false])
  func theAnswerFollowsTheArgumentsAndNotTheCallID(refusedFirst: Bool) async throws {
    let fixture = try await Self.session(name: "same-id-\(refusedFirst)")
    let order = refusedFirst
      ? [Self.refusedArguments, Self.runnableArguments]
      : [Self.runnableArguments, Self.refusedArguments]

    var blocked: [Bool] = []
    for argumentsJSON in order {
      let decision = await Self.decision(
        of: ToolCatalog.graphQLToolName, argumentsJSON: argumentsJSON, in: fixture)
      if case .block = decision {
        blocked.append(true)
      } else {
        blocked.append(false)
      }
    }
    await fixture.harness.close()

    #expect(blocked == (refusedFirst ? [true, false] : [false, true]))
  }
}
