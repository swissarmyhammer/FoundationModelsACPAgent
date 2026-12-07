import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The `rules` tool of each session and its `rules` endpoint through the
/// GraphQL tunnel: the rule file editor of the app (FoundationModelsRules
/// `RulesTool` and `RulesGraph`).
///
/// Each test makes one agent over a home of its own, so the user rules
/// folder, `Rules/` next to the synced root, is a folder of that test only.
/// A `userDevice` connection opens one session and calls the endpoint with
/// that session. Nothing checks an action against the rules, thus the tests
/// read and write the rule files only. The agent comes from
/// `ComposedAgent.compose`, the entry of a host, and its `ruleTrash` is a
/// ``RuleTrashRecorder``, so no test writes to the real Trash.
@Suite(.closesHarnesses) struct RulesEndpointTests {
  /// The name of the rule that the add tests write.
  private static let addedRuleName = "no-push-to-main"

  /// The sentence of the rule that the add tests write.
  private static let addedRuleSentence = "Never push to the main branch."

  /// The extension of a rule file.
  private static let ruleFileExtension = "md"

  /// The query of the rules of the session, as the Rules view reads them.
  /// The query of the rules: one page, which holds the six built-in rules (a page has 10).
  private static let rulesQuery = "query { cursor rules { items { id layer { name } locked } } }"

  /// The `addRule` mutation of ``addedRuleName``.
  private static let addMutation = """
    mutation { addRule(input: {id: "\(addedRuleName)", description: "\(addedRuleSentence)"}) { id } }
    """

  /// The query of the cursor of the change log of the endpoint.
  private static let cursorQuery = "query { cursor }"

  /// The `changes` subscription after the cursor in the `after` variable.
  private static let changesSubscription =
    "subscription($after: String) { changes(after: $after) { cursor added } }"

  /// The id of the subscription of the change test.
  private static let changesSubscriptionId = SAH.GraphQL.SubscriptionId(
    rawValue: "rules-changes")

  /// The full id of the rule that the add tests write: a rule of the user
  /// layer, as the default target `everywhere` of `add rule` gives.
  private static let addedRuleID = RuleID(layer: .user, name: addedRuleName).description

  /// The arguments of the `add rule` call of the `rules` tool that writes
  /// ``addedRuleName``.
  private static let addRuleArgumentsJSON = """
    {"op": "add rule", "id": "\(addedRuleName)", "description": "\(addedRuleSentence)"}
    """

  /// The arguments of the `remove rule` call of the `rules` tool that removes
  /// the rule ``addedRuleID``.
  private static let removeRuleArgumentsJSON = """
    {"op": "remove rule", "id": "\(addedRuleID)"}
    """

  /// The `removeRule` mutation of the rule ``addedRuleID``.
  private static let removeMutation = """
    mutation { removeRule(input: {id: "\(addedRuleID)"}) { id } }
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

  /// The tool list of the session has the `rules` tool.
  @Test
  func theToolListOfTheSessionHasTheRulesTool() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-tool")

    let names = try await fixture.toolNames()

    #expect(names.contains(RulesTool.toolName))
  }

  /// The endpoint list in the `initialize` response of a later connection
  /// has the `rules` endpoint of the live session.
  @Test
  func initializeListsTheRulesEndpointOfTheLiveSession() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-initialize")

    let names = try await fixture.initializeEndpointNames()

    #expect(names.contains(RulesGraph.endpointName))
  }

  /// An `add rule` call of the `rules` tool of the session comes as a
  /// change on the `changes` subscription of the `rules` endpoint.
  @Test
  func anAddRuleToolCallComesAsAChangeOfTheEndpoint() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-tool-change")
    let recorder = try #require(fixture.harness.graphQLNotifications)
    let after = try #require(try await fixture.execute(Self.cursorQuery).cursor)
    _ = try await fixture.subscribe(
      id: Self.changesSubscriptionId, query: Self.changesSubscription,
      variables: .object(["after": .string(after)]))

    _ = try await fixture.rulesTool().call(
      arguments: GeneratedContent(json: Self.addRuleArgumentsJSON))
    let notifications = try await recorder.wait(for: "the change of the added rule") { recorded in
      Self.addedRuleIDs(in: recorded).contains(Self.addedRuleID)
    }

    #expect(Self.addedRuleIDs(in: notifications).contains(Self.addedRuleID))
  }

  /// `addRule` writes a rule file in the user rules folder of the home.
  @Test
  func addRuleWritesARuleFileInTheUserLayer() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-add")

    _ = try await fixture.execute(Self.addMutation)

    let file = Self.addedRuleFile(in: fixture)
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  /// A `remove rule` call of the `rules` tool gives the rule file to the
  /// `ruleTrash` closure of the host.
  @Test
  func aRemoveRuleToolCallGivesTheFileToTheTrashOfTheHost() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-tool-remove")
    _ = try await fixture.execute(Self.addMutation)

    _ = try await fixture.rulesTool().call(
      arguments: GeneratedContent(json: Self.removeRuleArgumentsJSON))

    #expect(fixture.ruleTrash.paths == [Self.addedRuleFile(in: fixture).path])
  }

  /// A `removeRule` mutation of the `rules` endpoint gives the rule file to
  /// the `ruleTrash` closure of the host.
  @Test
  func aRemoveRuleMutationGivesTheFileToTheTrashOfTheHost() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-remove")
    _ = try await fixture.execute(Self.addMutation)

    _ = try await fixture.execute(Self.removeMutation)

    #expect(fixture.ruleTrash.paths == [Self.addedRuleFile(in: fixture).path])
  }

  /// `updateRule` with `enabled: false` disables a user rule.
  @Test
  func updateRuleWithEnabledFalseDisablesTheRule() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-disable")
    _ = try await fixture.execute(Self.addMutation)

    let result = try await fixture.execute(
      Self.disableMutation, variables: .object(["id": .string(Self.addedRuleID)]))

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

    #expect(result.errorCodes == ["RULE_READ_ONLY"])
  }

  /// The file of the rule that the add tests write.
  ///
  /// - Parameter fixture: The fixture of the test.
  /// - Returns: The file in the user rules folder of the home.
  private static func addedRuleFile(in fixture: RulesFixture) -> URL {
    fixture.userRulesFolder
      .appendingPathComponent(addedRuleName, isDirectory: false)
      .appendingPathExtension(ruleFileExtension)
  }

  /// The ids of the `rules` field of a result, in order.
  ///
  /// - Parameter result: The result of ``rulesQuery``.
  /// - Returns: The ids, or an empty list when the data has no rules.
  private static func ruleIDs(of result: SAH.GraphQL.ExecutionResult) -> [String] {
    guard case .array(let rules)? = jsonObject(of: jsonObject(of: result.data)?["rules"])?["items"]
    else {
      return []
    }
    return rules.compactMap { jsonString(of: jsonObject(of: $0)?["id"]) }
  }

  /// The ids in the `added` field of each `changes` event of the
  /// `_sah/graphql/next` notifications, in order.
  ///
  /// - Parameter notifications: The recorded notifications.
  /// - Returns: The ids.
  private static func addedRuleIDs(in notifications: [GraphQLTunnelNotification]) -> [String] {
    notifications.flatMap { notification -> [String] in
      guard case .next(let next) = notification,
        case .array(let added)? = jsonObject(of: jsonObject(of: next.payload.data)?["changes"])?[
          "added"]
      else {
        return []
      }
      return added.compactMap { jsonString(of: $0) }
    }
  }
}

/// The `ruleTrash` of a test host: it deletes each removed rule file, and
/// keeps its path. It writes nothing to the real Trash.
private final class RuleTrashRecorder: Sendable {
  /// The paths of the removed files, in the order of the calls.
  private let removedPaths = Mutex<[String]>([])

  /// The paths of the removed files, in the order of the calls.
  var paths: [String] { removedPaths.withLock { $0 } }

  /// Deletes a removed rule file, and keeps its path.
  ///
  /// - Parameter file: The rule file.
  /// - Throws: The error of the deletion.
  func remove(_ file: URL) throws {
    removedPaths.withLock { $0.append(file.path) }
    try FileManager.default.removeItem(at: file)
  }
}

/// One composed agent over a home of its own, with one `userDevice`
/// connection and one session on it.
private struct RulesFixture {
  /// The `userDevice` connection.
  let harness: AgentClientHarness

  /// The session that ``harness`` opened.
  let sessionId: SessionId

  /// The user rules folder of the home: `Rules/` next to the synced root.
  let userRulesFolder: URL

  /// The `ruleTrash` that the host gave to the agent.
  let ruleTrash: RuleTrashRecorder

  /// The name of the synced root in the folder of the test. The synced root
  /// is one level down, so the user rules folder next to it is a folder of
  /// the test only.
  private static let syncedFolderName = "synced"

  /// Composes the agent over a home of its own, binds one connection and
  /// opens one session.
  ///
  /// - Parameter label: The prefix that names the throwaway folders.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent or the wire throws.
  static func make(label: String) async throws -> RulesFixture {
    let root = makeResolvedDirectory(label: label)
    let synced = root.appendingPathComponent(syncedFolderName, isDirectory: true)
    try FileManager.default.createDirectory(at: synced, withIntermediateDirectories: true)
    let ruleTrash = RuleTrashRecorder()
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: label,
      home: AgentHomeFixture.make(label: label, synced: synced),
      secretStore: InMemorySecretStore(), ruleTrash: ruleTrash.remove)
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-cwd"))
    return RulesFixture(
      harness: session.harness, sessionId: session.sessionId,
      userRulesFolder: root.appendingPathComponent(
        SettingsFolders.rulesUserFolderName, isDirectory: true),
      ruleTrash: ruleTrash)
  }

  /// The names of the tools of the session, in mount order.
  ///
  /// - Returns: The names.
  /// - Throws: An `ExpectationFailedError` when the agent has no session
  ///   ``sessionId``.
  func toolNames() async throws -> [String] {
    try await sessionTools().map(\.name)
  }

  /// The `rules` tool of the session.
  ///
  /// - Returns: The tool.
  /// - Throws: An `ExpectationFailedError` when the session has no `rules`
  ///   tool.
  func rulesTool() async throws -> RulesTool {
    try #require(try await sessionTools().lazy.compactMap { $0 as? RulesTool }.first)
  }

  /// The names of the endpoints in the `initialize` response of a new
  /// connection to the agent of ``harness``.
  ///
  /// - Returns: The names, in list order.
  /// - Throws: Whatever the wire throws; an `ExpectationFailedError` when
  ///   the response has no SAH extensions.
  func initializeEndpointNames() async throws -> [String] {
    let later = await AgentClientHarness.makeRecording(agent: harness.agent)
    let response = try await later.connection.initialize(
      AgentClientHarness.makeInitializeRequest())
    return try #require(SAH.InitializeMeta.extract(from: response.meta)).graphql.map(\.name)
  }

  /// Sends one `_sah/graphql/subscribe` call to the `rules` endpoint of the
  /// session.
  ///
  /// - Parameters:
  ///   - id: The id of the new subscription.
  ///   - query: The subscription document.
  ///   - variables: The values of the variables of the document.
  /// - Returns: The response of the call.
  /// - Throws: Whatever the wire throws.
  func subscribe(
    id: SAH.GraphQL.SubscriptionId, query: String, variables: JSONValue
  ) async throws -> SAH.GraphQL.SubscribeResponse {
    try await harness.subscribe(
      id: id, endpoint: RulesGraph.endpointName, sessionId: sessionId, query: query,
      variables: variables)
  }

  /// The tools of the session, in mount order.
  ///
  /// - Returns: The tools.
  /// - Throws: An `ExpectationFailedError` when the agent has no session
  ///   ``sessionId``.
  private func sessionTools() async throws -> [any FoundationModels.Tool] {
    try #require(await harness.agent.sessions[sessionId]).surface.tools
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
    try await harness.execute(
      endpoint: RulesGraph.endpointName, sessionId: sessionId, query: query,
      variables: variables)
  }
}
