import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The `rules` endpoint of each session through the GraphQL tunnel: the
/// rule file editor of the app (FoundationModelsRules `RulesGraph`).
///
/// Each test makes one agent over a home of its own, so the user rules
/// folder, `Rules/` next to the synced root, is a folder of that test only.
/// A `userDevice` connection opens one session and calls the endpoint with
/// that session. Nothing checks an action against the rules (ACPA-2 is a
/// later phase), thus the tests read and write the rule files only.
@Suite(.closesHarnesses) struct RulesEndpointTests {
  /// The name of the rule that the add tests write.
  private static let addedRuleName = "no-push-to-main"

  /// The sentence of the rule that the add tests write.
  private static let addedRuleSentence = "Never push to the main branch."

  /// The extension of a rule file.
  private static let ruleFileExtension = "md"

  /// The query of the rules of the session, as the Rules view reads them.
  private static let rulesQuery = "query { cursor rules { id layer { name } locked } }"

  /// The `addRule` mutation of ``addedRuleName``.
  private static let addMutation = """
    mutation { addRule(input: {id: "\(addedRuleName)", description: "\(addedRuleSentence)"}) { id } }
    """

  /// An `updateRule` mutation that disables the rule in the `id` variable.
  private static let disableMutation = """
    mutation($id: ID!) { updateRule(input: {id: $id, enabled: false}) { id enabled } }
    """

  /// The rules query gives each built-in rule, in the built-in layer.
  @Test
  func theRulesQueryGivesTheBuiltInRules() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-builtin")

    let result = try await fixture.execute(Self.rulesQuery)

    #expect(Self.ruleIDs(of: result) == BuiltInRules.rules.map(\.id.description))
  }

  /// `addRule` writes a rule file in the user rules folder of the home.
  @Test
  func addRuleWritesARuleFileInTheUserLayer() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-add")

    _ = try await fixture.execute(Self.addMutation)

    let file = fixture.userRulesFolder
      .appendingPathComponent(Self.addedRuleName, isDirectory: false)
      .appendingPathExtension(Self.ruleFileExtension)
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  /// `updateRule` with `enabled: false` disables a user rule.
  @Test
  func updateRuleWithEnabledFalseDisablesTheRule() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-disable")
    _ = try await fixture.execute(Self.addMutation)
    let id = RuleID(layer: .user, name: Self.addedRuleName).description

    let result = try await fixture.execute(
      Self.disableMutation, variables: .object(["id": .string(id)]))

    let rule = jsonObject(of: jsonObject(of: result.data)?["updateRule"])
    #expect(rule?["enabled"] == .bool(false))
  }

  /// A mutation on a locked built-in rule gives `RULE_READ_ONLY`.
  @Test
  func aMutationOnALockedRuleGivesRuleReadOnly() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-locked")
    let locked = try #require(BuiltInRules.rules.first { $0.isLocked })

    let result = try await fixture.execute(
      Self.disableMutation, variables: .object(["id": .string(locked.id.description)]))

    #expect(Self.errorCodes(of: result) == ["RULE_READ_ONLY"])
  }

  /// The ids of the `rules` field of a result, in order.
  ///
  /// - Parameter result: The result of ``rulesQuery``.
  /// - Returns: The ids, or an empty list when the data has no rules.
  private static func ruleIDs(of result: SAH.GraphQL.ExecutionResult) -> [String] {
    guard case .array(let rules)? = jsonObject(of: result.data)?["rules"] else {
      return []
    }
    return rules.compactMap { jsonString(of: jsonObject(of: $0)?["id"]) }
  }

  /// The `extensions.code` of each error of a result, in order.
  ///
  /// - Parameter result: The result of a call.
  /// - Returns: The codes.
  private static func errorCodes(of result: SAH.GraphQL.ExecutionResult) -> [String] {
    (result.errors ?? []).compactMap { error in
      jsonString(of: jsonObject(of: jsonObject(of: error)?["extensions"])?["code"])
    }
  }
}

/// One agent over a home of its own, with one `userDevice` connection and
/// one session on it.
private struct RulesFixture {
  /// The `userDevice` connection.
  let harness: AgentClientHarness

  /// The session that ``harness`` opened.
  let sessionId: SessionId

  /// The user rules folder of the home: `Rules/` next to the synced root.
  let userRulesFolder: URL

  /// The name of the synced root in the folder of the test. The synced root
  /// is one level down, so the user rules folder next to it is a folder of
  /// the test only.
  private static let syncedFolderName = "synced"

  /// Makes the agent over a home of its own, binds one connection and
  /// opens one session.
  ///
  /// - Parameter label: The prefix that names the throwaway folders.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent or the wire throws.
  static func make(label: String) async throws -> RulesFixture {
    let root = makeResolvedDirectory(label: label)
    let synced = root.appendingPathComponent(syncedFolderName, isDirectory: true)
    try FileManager.default.createDirectory(at: synced, withIntermediateDirectories: true)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"),
      userDirectory: synced)
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let response = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: "\(label)-cwd")))
    return RulesFixture(
      harness: harness, sessionId: response.sessionId,
      userRulesFolder: root.appendingPathComponent(
        SettingsFolders.rulesUserFolderName, isDirectory: true))
  }

  /// Sends one `_sah/graphql/execute` call to the `rules` endpoint of the
  /// session.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The values of the variables of the document, or `nil`.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  func execute(_ query: String, variables: JSONValue? = nil) async throws
    -> SAH.GraphQL.ExecutionResult
  {
    try await harness.connection.callExtensionMethod(
      SAH.GraphQL.Method.execute,
      SAH.GraphQL.ExecuteRequest(
        endpoint: RulesGraph.endpointName, sessionId: sessionId, query: query,
        variables: variables),
      returning: SAH.GraphQL.ExecutionResult.self)
  }
}
