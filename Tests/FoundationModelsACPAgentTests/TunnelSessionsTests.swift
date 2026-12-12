import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The group `sessions` of `sah` with no session (card ^jvp3wjb): it has the server scope, and the
/// agent holds its endpoint, so a client follows the session lists before the first session of the
/// server exists. The gate of such a call is the same as for a call with a session: the rules of
/// the process, and the refusal of a caller that is not known.
@Suite(.closesHarnesses) struct TunnelSessionsTests {
  /// The prefix of the folders of each test.
  private static let label = "TunnelSessionsTests"

  /// The cursor query that ACPClient sends with no session.
  private static let cursorQuery = "query { sessions { cursor } }"

  /// The subscription that ACPClient sends with no session.
  private static let changesSubscription =
    "subscription($after: String) { sessionsChanged(after: $after) { added changed removed } }"

  /// A mutation of the group that changes a session.
  private static let trashMutation =
    #"mutation { sessions { trash(input: {id: "no-such-session"}) { __typename } } }"#

  /// The rule of the rule test: no hint, so each change is a candidate of the judge.
  private static let rule = """
    ---
    actions: [change, delete]
    ---
    Never change a session.

    """

  /// An agent with no session, and one initialized `userDevice` connection.
  ///
  /// - Returns: The connection.
  /// - Throws: Whatever the agent start or the wire throws.
  private static func connect() async throws -> AgentClientHarness {
    let harness = try await AgentClientHarness.makeRecording()
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    return harness
  }

  /// The cursor query with no session is answered before the first session exists.
  @Test func theCursorQueryWithNoSessionIsAnsweredBeforeTheFirstSession() async throws {
    let harness = try await Self.connect()

    let result = try await harness.execute(sessionId: nil, query: Self.cursorQuery)
    await harness.close()

    #expect(result.errors == nil, "\(result.errorCodes)")
    #expect(result.cursor(ofGroup: SessionsGraph.endpointName) != nil)
  }

  /// A subscription with no session, after the cursor of a call with no session, gets the first
  /// session that the server makes.
  @Test func aSubscriptionWithNoSessionGetsTheFirstSession() async throws {
    let harness = try await Self.connect()
    let recorder = try #require(harness.graphQLNotifications)
    let cursor = try #require(
      try await harness.execute(sessionId: nil, query: Self.cursorQuery)
        .cursor(ofGroup: SessionsGraph.endpointName))

    _ = try await harness.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: "subscription-sessions"), sessionId: nil,
      query: Self.changesSubscription, variables: .object(["after": .string(cursor)]))
    let session = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: Self.label)))
    let added = JSONValue.string(session.sessionId.rawValue)
    let notifications = try await recorder.wait(for: "the new session") { recorded in
      recorded.contains { Self.addedIds(of: $0).contains(added) }
        || recorded.contains(where: \.endsSubscription)
    }
    await harness.close()

    #expect(notifications.contains { Self.addedIds(of: $0).contains(added) }, "\(notifications)")
  }

  /// A rule of the process denies a change of a session with no session, as it does with one.
  /// The rule is a user rule: the gate of a call with no session reads the user layer.
  @Test func aRuleOfTheProcessDeniesAChangeWithNoSession() async throws {
    let synced = makeResolvedDirectory(label: "\(Self.label)-rule-home")
      .appendingPathComponent("synced", isDirectory: true)
    let rules = synced.deletingLastPathComponent()
      .appendingPathComponent(SettingsFolders.rulesUserFolderName, isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try Self.rule.write(
      to: rules.appendingPathComponent("no-session-change.md"), atomically: true, encoding: .utf8)
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-rule",
      home: AgentHomeFixture.make(label: "\(Self.label)-rule", synced: synced),
      ruleJudgeModel: nil)
    let harness = await AgentClientHarness.makeRecording(agent: composed.agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())

    let result = try await harness.execute(sessionId: nil, query: Self.trashMutation)
    await harness.close()

    #expect(result.errorCodes == [RuleDeniedError.errorCode])
  }

  /// A change with no session from a caller that is not known (no viewer, and no model run) is
  /// refused.
  @Test func aChangeWithNoSessionFromAnUnknownCallerIsRefused() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let groups = CallGroups(groups: try await agent.callGroups(of: nil))
    let endpoint = await agent.startEndpoint(of: nil)

    let text = try await CallGroups.$current.withValue(groups) {
      try await endpoint.execute(
        query: Self.trashMutation, variables: [:], operationName: nil, viewer: nil)
    }

    #expect(try GraphQLReply(text).codes == [GraphQLFieldDenial.unknownCallerCode], "\(text)")
  }

  /// The ids in `added` of one `_sah/graphql/next` of the subscription.
  ///
  /// - Parameter notification: The notification.
  /// - Returns: The ids, or none for each other notification.
  private static func addedIds(of notification: GraphQLTunnelNotification) -> [JSONValue] {
    guard case .next(let next) = notification,
      case .array(let ids) = jsonObject(
        of: jsonObject(of: next.payload.data)?["sessionsChanged"])?["added"]
    else {
      return []
    }
    return ids
  }
}
