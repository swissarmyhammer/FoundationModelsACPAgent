import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// A JSON text with a key two times in one object is refused before a check reads it. A check
/// can read one of the two values, and the step that runs the call the other one.
///
/// The judge matches no rule, so only the refusal stops a call.
@Suite(.closesHarnesses) struct DuplicateJSONKeyRuleTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "DuplicateJSONKeyRuleTests"

  /// The code of the refusal.
  private static let code = "DUPLICATE_KEY"

  /// Texts with one key two times: a null first, an escaped spelling of the key, a key deep
  /// in the text, a key in the JSON text of `variables`, and a key in the JSON text of
  /// `arguments` inside a `variables` text with a Markdown code fence.
  private static let texts = [
    #"{"headerSecrets":null,"headerSecrets":"SECRET"}"#,
    #"{"headerSecrets":null,"headerSecrets":"SECRET"}"#,
    #"{"input":[{"id":"a","env":{"x":null,"x":"SECRET"}}]}"#,
    #"{"query":"{ a }","variables":"{\"v\":null,\"v\":\"SECRET\"}"}"#,
    #"{"variables":"```json\n{\"arguments\":\"{\\\"v\\\":null,\\\"v\\\":1}\"}\n```"}"#,
  ]

  /// Runs work with the rule gate of a new session.
  ///
  /// - Parameter work: The work.
  /// - Returns: What the work gives.
  /// - Throws: Whatever the composition or the work throws.
  private static func withGate<Value: Sendable>(
    _ work: (RuleGate) async -> Value
  ) async throws -> Value {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: label,
      ruleJudgeModel: NoMatchRuleJudgeModel())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-cwd"))
    let gate = try #require(await composed.agent.sessions[session.sessionId]?.surface.ruleGate)
    let value = await work(gate)
    await session.harness.close()
    return value
  }

  /// The check of a call inside a snippet refuses such arguments.
  @Test(arguments: texts)
  func theInnerCallCheckRefusesADuplicateKey(argumentsJSON: String) async throws {
    let verdict = try await Self.withGate { gate in
      await RuleGateWork.innerCallCheck(
        gate: gate, lookup: RuleGateWork.operationLookup(of: []), runShell: nil)(
          InnerCall(
            path: "files.read", op: "read files", argumentsJSON: argumentsJSON, facts: [.read]))
    }

    guard case .deny(let code, _) = verdict else {
      Issue.record("the call was allowed")
      return
    }
    #expect(code == Self.code)
  }

  /// The check of a GraphQL field refuses such arguments.
  @Test(arguments: texts)
  func theFieldCheckOfTheTunnelRefusesADuplicateKey(argumentsJSON: String) async throws {
    let denial = try await Self.withGate { gate in
      await SecretArgumentRedaction.FieldCheck(gate: gate).checkUnresolved(
        GraphQLUnresolvedFieldWork(
          endpoint: "settings", field: "set", argumentsJSON: argumentsJSON, viewer: nil,
          groupPath: nil))
    }

    #expect(denial?.code == Self.code)
  }

  /// The decode of a JSON text to a GraphQL value refuses such a text.
  @Test(arguments: texts)
  func theDecodeRefusesADuplicateKey(text: String) {
    #expect(throws: GraphQLFieldDenial.self) {
      try ModelJSONText.map(from: Data(text.utf8))
    }
  }

  /// Equal keys of two different objects are not one key two times.
  @Test func theSameKeyInTwoObjectsIsDecoded() throws {
    _ = try ModelJSONText.map(from: Data(#"{"a":{"a":1},"b":[{"a":2},{"a":3}]}"#.utf8))
  }
}
