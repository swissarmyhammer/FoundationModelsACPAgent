import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The group `sessions` of `sah` with no session (card ^jvp3wjb): it has the server scope, and the
/// agent holds its endpoint, so a client follows the session lists before the first session of the
/// server exists.
@Suite(.closesHarnesses) struct TunnelSessionsTests {
  /// The prefix of the folders of each test.
  private static let label = "TunnelSessionsTests"

  /// The cursor query that ACPClient sends with no session.
  private static let cursorQuery = "query { sessions { cursor } }"

  /// The subscription that ACPClient sends with no session.
  private static let changesSubscription =
    "subscription($after: String) { sessionsChanged(after: $after) { added changed removed } }"

  /// An agent with no session, and one initialized connection.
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
