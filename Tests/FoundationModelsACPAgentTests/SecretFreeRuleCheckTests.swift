import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// A text of arguments that no reader can search for a secret value does not reach the rules
/// of a GraphQL field: the field check refuses it (fail closed).
///
/// These cases come from `SecretFreeRuleCheckTests` of the app line, whose check is
/// `SecretArgumentRedaction.FieldCheck` here. The judge matches no rule, so only the refusal
/// stops a field.
@Suite(.closesHarnesses) struct SecretFreeRuleCheckTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SecretFreeRuleCheckTests"

  /// The denial of the field check for a field with the arguments `argumentsJSON`.
  ///
  /// - Parameter argumentsJSON: The arguments.
  /// - Returns: The denial, or `nil` when the field runs.
  /// - Throws: Whatever the composition throws.
  private static func denial(of argumentsJSON: String) async throws -> GraphQLFieldDenial? {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: label,
      ruleJudgeModel: NoMatchRuleJudgeModel())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-cwd"))
    let gate = try #require(await composed.agent.sessions[session.sessionId]?.surface.ruleGate)
    let denial = await SecretArgumentRedaction.FieldCheck(gate: gate).checkUnresolved(
      GraphQLUnresolvedFieldWork(
        endpoint: "settings", field: "set", argumentsJSON: argumentsJSON, viewer: nil,
        groupPath: nil))
    await session.harness.close()
    return denial
  }

  /// A text with a zero byte can be UTF-16, which the redaction does not read, so the field
  /// does not run.
  @Test(arguments: [String.Encoding.utf16BigEndian, .utf16LittleEndian])
  func aTextWithAZeroByteHidesAText(encoding: String.Encoding) async throws {
    let bytes = try #require(
      #"{"input":{"headerSecrets":[{"name":"a","value":"hidden"}]}}"#.data(using: encoding))

    let denial = try await Self.denial(of: String(decoding: bytes, as: UTF8.self))

    #expect(denial != nil)
  }

  /// A text that is not JSON cannot be searched for a secret value, so the field does not run.
  @Test func aTextThatIsNotJSONHidesAText() async throws {
    let denial = try await Self.denial(of: #"{"input":"#)

    #expect(denial?.code == UnreadableSecretCallError.errorCode)
  }
}
