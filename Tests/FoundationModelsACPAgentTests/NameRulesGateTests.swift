import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate reads a document with the name rules that the endpoint runs it with. So a
/// rule on an operation also applies when a call writes another name of its mutation.
///
/// The `settings` and the `models` endpoint have their own name rules. No model loads.
@Suite(.closesHarnesses) struct NameRulesGateTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "NameRulesGateTests"

  /// The arguments of a change of a setting that a document of the gate must hold, so that the
  /// document is valid.
  private static let updateArguments =
    #"(input: {keyPath: ["compaction", "trigger"], value: 0.8, level: USER})"#

  /// The arguments of a clear of a setting.
  private static let clearArguments = #"(input: {keyPath: ["compaction", "trigger"], level: USER})"#

  /// The arguments of a change of a profile.
  private static let profileArguments = #"(input: {id: "custom"})"#

  /// Each other name of a mutation of the `settings` endpoint, with its operation and its valid
  /// arguments.
  private static let settingsNames = [
    ("set", "update setting", updateArguments),
    ("setSetting", "update setting", updateArguments),
    ("update", "update setting", updateArguments),
    ("clear", "clear setting", clearArguments),
    ("unset", "clear setting", clearArguments),
    ("remove", "clear setting", clearArguments),
    ("removeSetting", "clear setting", clearArguments),
  ]

  /// Each other name of a mutation of the `models` endpoint, with its operation and its valid
  /// arguments.
  private static let modelsNames = [
    ("createProfile", "add profile", profileArguments),
    ("editProfile", "update profile", profileArguments),
    ("deleteProfile", "remove profile", profileArguments),
  ]

  /// A check that denies one operation, as a deny rule on it does.
  private struct DenyOperation: GraphQLFieldCheck {
    /// The code of the denial.
    static let code = "TEST_DENIED"

    /// The operation that the check denies, for example `clear setting`.
    let operation: String

    func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
      guard work.operations.contains(where: { $0.op == operation }) else {
        return nil
      }
      return GraphQLFieldDenial(code: Self.code, message: "Denied.")
    }
  }

  /// The code of the denial of a mutation with another name.
  ///
  /// - Parameters:
  ///   - name: The name of the mutation in the document.
  ///   - arguments: The arguments of the mutation.
  ///   - operation: The operation that the check denies.
  ///   - endpoint: Gives the endpoint of the agent.
  /// - Returns: The code, or `nil` when the gate lets the call run.
  /// - Throws: Whatever the composition throws.
  private static func denialCode(
    of name: String, arguments: String, denying operation: String,
    on endpoint: (RoutedACPAgent) -> any GraphQLEndpoint
  ) async throws -> String? {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: label)
    return await GraphQLGate.check(
      query: "mutation { \(name)\(arguments) { __typename } }", variables: [:], operationName: nil,
      endpoint: endpoint(composed.agent), viewer: nil,
      checks: [DenyOperation(operation: operation)])?.code
  }

  /// A deny rule on a settings operation refuses each name of its mutation.
  @Test(arguments: settingsNames)
  func aDenyRuleRefusesEachNameOfASettingsMutation(
    name: String, operation: String, arguments: String
  ) async throws {
    let code = try await Self.denialCode(of: name, arguments: arguments, denying: operation) {
      $0.settingsEndpoint
    }

    #expect(code == DenyOperation.code)
  }

  /// A deny rule on a models operation refuses each name of its mutation.
  @Test(arguments: modelsNames)
  func aDenyRuleRefusesEachNameOfAModelsMutation(
    name: String, operation: String, arguments: String
  ) async throws {
    let code = try await Self.denialCode(of: name, arguments: arguments, denying: operation) {
      $0.modelsEndpoint
    }

    #expect(code == DenyOperation.code)
  }

  /// A person's change with an old name of a mutation runs through the tunnel.
  @Test func aTunnelCallWithAnOldNameRuns() async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-tunnel",
      secretStore: InMemorySecretStore())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-cwd"))

    let codes = try await session.harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: session.sessionId,
      query: SettingsGraphFixture.updateDocument(named: "set"),
      variables: .object([
        "keyPath": .array(SettingsGraphFixture.triggerKeyPath.map { .string($0) }),
        "value": .number(0.8), "level": .string("USER"),
      ])
    ).errorCodes
    await session.harness.close()

    #expect(codes.isEmpty, "\(codes)")
  }
}
