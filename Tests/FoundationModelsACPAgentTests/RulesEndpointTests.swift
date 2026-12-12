import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The `rules` operations of each session and their group `rules` through
/// the GraphQL tunnel: the rule file editor of the app (FoundationModelsRules
/// `RulesTool` and `RulesGraph`). The operations are no model tool (card
/// ^4gj3a0j).
///
/// Each test makes one agent over a home of its own, so the user rules
/// folder, `Rules/` next to the synced root, is a folder of that test only.
/// A `userDevice` connection opens one session and calls the group with
/// that session. Nothing checks an action against the rules, thus the tests
/// read and write the rule files only. The agent comes from
/// `ComposedAgent.compose`, the entry of a host. A removed rule goes to the
/// Trash of its layer (FoundationModelsRules), in the folder of the test.
@Suite(.closesHarnesses) struct RulesEndpointTests {
  /// The name of the rule that the add tests write.
  private static let addedRuleName = "no-push-to-main"

  /// The sentence of the rule that the add tests write.
  private static let addedRuleSentence = "Never push to the main branch."

  /// The extension of a rule file.
  private static let ruleFileExtension = "md"

  /// The query of the rules of the session, as the Rules view reads them: one
  /// page, which holds the six built-in rules (a page has 10). The query has no `cursor`: a client
  /// reads the cursor first, in its own request, and then the state.
  private static let rulesQuery =
    "query { rules { list { items { id layer { name } locked } } } }"

  /// The mutation that adds the rule ``addedRuleName``.
  private static let addMutation = """
    mutation { rules { add(input: {id: "\(addedRuleName)", description: "\(addedRuleSentence)"}) { id } } }
    """

  /// The query of the cursor of the change log of the group.
  private static let cursorQuery = "query { rules { cursor } }"

  /// The feed of the group after the cursor in the `after` variable.
  private static let changesSubscription =
    "subscription($after: String) { rulesChanged(after: $after) { cursor added } }"

  /// The id of the subscription of the change test.
  private static let changesSubscriptionId = SAH.GraphQL.SubscriptionId(
    rawValue: "rules-changes")

  /// The full id of the rule that the add tests write: a rule of the user
  /// layer, as the default target `everywhere` of `add rule` gives.
  private static let addedRuleID = RuleID(layer: .user, name: addedRuleName).description

  /// The mutation that puts the rule ``addedRuleID`` in the Trash.
  private static let trashMutation = """
    mutation { rules { trash(input: {id: "\(addedRuleID)"}) { id } } }
    """

  /// The `removeRule` mutation of the rule ``addedRuleID``: an old name of
  /// the field `trash`.
  private static let removeMutation = """
    mutation { rules { removeRule(input: {id: "\(addedRuleID)"}) { id } } }
    """

  /// An update that disables the rule in the `id` variable.
  private static let disableMutation = """
    mutation($id: ID!) { rules { update(input: {id: $id, enabled: false}) { id enabled } } }
    """

  /// The rules query gives each built-in rule, in the built-in layer.
  @Test
  func theRulesQueryGivesTheBuiltInRules() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-builtin")

    let result = try await fixture.execute(Self.rulesQuery)

    #expect(Self.ruleIDs(of: result) == BuiltInRules.rules.map(\.id.description))
  }

  /// The tool list of the session has no `rules` model tool (step 5 of the
  /// tool plan, card ^4gj3a0j): a model reaches the rules only through the
  /// group `rules` of the `graphql` tool.
  @Test
  func theToolListOfTheSessionHasNoRulesTool() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-tool")

    let names = try await fixture.toolNames()

    #expect(!names.contains(RulesTool.toolName))
  }

  /// The endpoint list in the `initialize` response of a later connection
  /// has the group `rules`.
  @Test
  func initializeListsTheRulesGroup() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-initialize")

    let names = try await fixture.initializeGroupNames()

    #expect(names.contains(RulesGraph.endpointName))
  }

  /// An add through the group `rules` comes as a change on the
  /// feed of the group. The session has no `rules` model
  /// tool (card ^4gj3a0j): a model changes a rule through the group `rules`
  /// of the `graphql` tool, which runs the same operations
  /// (`ModelChangeNoticeTests`, `RuleGateTests`).
  @Test
  func anAddRuleMutationComesAsAChangeOfTheEndpoint() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-add-change")
    let recorder = try #require(fixture.harness.graphQLNotifications)
    let after = try #require(
      try await fixture.execute(Self.cursorQuery).cursor(ofGroup: RulesGraph.endpointName))
    _ = try await fixture.subscribe(
      id: Self.changesSubscriptionId, query: Self.changesSubscription,
      variables: .object(["after": .string(after)]))

    _ = try await fixture.execute(Self.addMutation)
    let notifications = try await recorder.wait(for: "the change of the added rule") { recorded in
      Self.addedRuleIDs(in: recorded).contains(Self.addedRuleID)
    }

    #expect(Self.addedRuleIDs(in: notifications).contains(Self.addedRuleID))
  }

  /// An add writes a rule file in the user rules folder of the home.
  @Test
  func addRuleWritesARuleFileInTheUserLayer() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-add")

    _ = try await fixture.execute(Self.addMutation)

    let file = Self.addedRuleFile(in: fixture)
    #expect(FileManager.default.fileExists(atPath: file.path))
  }

  /// A `trash` of the group `rules` moves the rule file out of the rules
  /// folder, to the Trash of its layer.
  @Test
  func aTrashMutationMovesTheFileOutOfTheRulesFolder() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-remove")
    _ = try await fixture.execute(Self.addMutation)

    _ = try await fixture.execute(Self.trashMutation)

    #expect(!FileManager.default.fileExists(atPath: Self.addedRuleFile(in: fixture).path))
  }

  /// GraphQL is strict: the old name `removeRule` is no alias now (Rules
  /// 363fccb). It fails validation with a correction that names `trash`,
  /// and the rule file stays.
  @Test
  func aRemoveRuleMutationGetsTheCorrectionThatNamesTrash() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-old-remove")
    _ = try await fixture.execute(Self.addMutation)

    let result = try await fixture.execute(Self.removeMutation)

    #expect(result.errorCodes == [GraphQLReply.validationFailedCode])
    #expect(result.errorCorrections.contains { $0.contains(#""trash""#) })
    #expect(FileManager.default.fileExists(atPath: Self.addedRuleFile(in: fixture).path))
  }

  /// An update with `enabled: false` disables a user rule.
  @Test
  func anUpdateWithEnabledFalseDisablesTheRule() async throws {
    let fixture = try await RulesFixture.make(label: "RulesEndpointTests-disable")
    _ = try await fixture.execute(Self.addMutation)

    let result = try await fixture.execute(
      Self.disableMutation, variables: .object(["id": .string(Self.addedRuleID)]))

    let rule = jsonObject(of: result.groupData(RulesGraph.endpointName)?["update"])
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

  /// The ids of the `list` field of the group in a result, in order.
  ///
  /// - Parameter result: The result of ``rulesQuery``.
  /// - Returns: The ids, or an empty list when the data has no rules.
  private static func ruleIDs(of result: SAH.GraphQL.ExecutionResult) -> [String] {
    let list = jsonObject(of: result.groupData(RulesGraph.endpointName)?["list"])
    guard case .array(let rules)? = list?["items"] else {
      return []
    }
    return rules.compactMap { jsonString(of: jsonObject(of: $0)?["id"]) }
  }

  /// The ids in the `added` field of each `rulesChanged` event of the
  /// `_sah/graphql/next` notifications, in order.
  ///
  /// - Parameter notifications: The recorded notifications.
  /// - Returns: The ids.
  private static func addedRuleIDs(in notifications: [GraphQLTunnelNotification]) -> [String] {
    notifications.flatMap { notification -> [String] in
      guard case .next(let next) = notification,
        case .array(let added)? = jsonObject(
          of: jsonObject(of: next.payload.data)?["rulesChanged"])?["added"]
      else {
        return []
      }
      return added.compactMap { jsonString(of: $0) }
    }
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
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: label,
      home: AgentHomeFixture.make(label: label, synced: synced),
      secretStore: InMemorySecretStore())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-cwd"))
    return RulesFixture(
      harness: session.harness, sessionId: session.sessionId,
      userRulesFolder: root.appendingPathComponent(
        SettingsFolders.rulesUserFolderName, isDirectory: true))
  }

  /// The names of the tools of the session, in mount order.
  ///
  /// - Returns: The names.
  /// - Throws: An `ExpectationFailedError` when the agent has no session
  ///   ``sessionId``.
  func toolNames() async throws -> [String] {
    try await sessionTools().map(\.name)
  }

  /// The names of the groups of the endpoint in the `initialize` response of
  /// a new connection to the agent of ``harness``.
  ///
  /// - Returns: The names, in list order.
  /// - Throws: Whatever the wire throws; an `ExpectationFailedError` when
  ///   the response has no SAH extensions.
  func initializeGroupNames() async throws -> [String] {
    let later = await AgentClientHarness.makeRecording(agent: harness.agent)
    let response = try await later.connection.initialize(
      AgentClientHarness.makeInitializeRequest())
    return try #require(SAH.InitializeMeta.extract(from: response.meta)).graphql
      .flatMap(\.groups).map(\.name)
  }

  /// Sends one `_sah/graphql/subscribe` call with the session.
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
    try await harness.subscribe(id: id, sessionId: sessionId, query: query, variables: variables)
  }

  /// The tools of the session, in mount order.
  ///
  /// - Returns: The tools.
  /// - Throws: An `ExpectationFailedError` when the agent has no session
  ///   ``sessionId``.
  private func sessionTools() async throws -> [any FoundationModels.Tool] {
    try #require(await harness.agent.sessions[sessionId]).surface.tools
  }

  /// Sends one `_sah/graphql/execute` call with the session.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The values of the variables of the document, or `nil`.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  func execute(_ query: String, variables: JSONValue? = nil) async throws
    -> SAH.GraphQL.ExecutionResult
  {
    try await harness.execute(sessionId: sessionId, query: query, variables: variables)
  }
}
