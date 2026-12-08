import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The access of a client to the changes of a session follows the connection
/// table at each event (^hay96a5). The table is the `SessionAccessSource` of
/// the `sessions` and the `snapshots` endpoints: a client sees the sessions
/// that it owns and the sessions that it started, and the started-by record
/// stays after a take. A client that owned a session by `session/resume` and
/// lost it to a take gets no more changes of it, also on a subscription that
/// it opened while it owned the session. A connection that closed, or that
/// the table does not know, sees no session.
@Suite(.closesHarnesses) struct SessionAccessSourceTests {
  /// An external connection, a device of the user, and two sessions.
  private static let external = ConnectionId(rawValue: "access-external")
  private static let device = ConnectionId(rawValue: "access-device")
  private static let started = SessionId(rawValue: "access-started")
  private static let resumed = SessionId(rawValue: "access-resumed")

  // MARK: - The rule of the table

  /// A connection sees the sessions that it owns and the sessions that it
  /// started.
  @Test func aConnectionSeesItsOwnedAndItsStartedSessions() {
    let table = Self.table()

    #expect(table.sessions(ofClient: Self.external.rawValue) == [
      Self.started.rawValue, Self.resumed.rawValue,
    ])
  }

  /// A take of a session that the connection only owned removes it; a take
  /// of a session that the connection started keeps it, because the
  /// started-by record stays.
  @Test func aTakeRemovesAnOwnedSessionAndKeepsAStartedSession() {
    let table = Self.table()

    #expect(table.take(Self.resumed, by: Self.device))
    #expect(table.take(Self.started, by: Self.device))

    #expect(table.sessions(ofClient: Self.external.rawValue) == [Self.started.rawValue])
  }

  /// A connection that closed sees no session, also the sessions that it
  /// started, and a connection that the table does not know sees none.
  @Test func aClosedOrUnknownConnectionSeesNoSession() {
    let table = Self.table()

    table.remove(Self.external)

    #expect(table.sessions(ofClient: Self.external.rawValue).isEmpty)
    #expect(table.sessions(ofClient: "access-unknown").isEmpty)
    #expect(table.starter(of: Self.started) == Self.external)
  }

  // MARK: - Through the tunnel

  /// An external client that lost a session to a take gets no more `sessions`
  /// changes of it on the subscription that it opened while it owned the
  /// session. The device that took the session gets the change.
  @Test func aClientThatLostASessionGetsNoMoreOfItsSessionChanges() async throws {
    let fixture = try await LostSessionFixture.make(
      label: "SessionAccessSourceTests-sessions", withGit: false)
    let endpoint = "sessions"
    let changes = "subscription($after: String) { changes(after: $after) { changed } }"
    let externalRecorder = try #require(fixture.external.graphQLNotifications)
    let takerRecorder = try #require(fixture.taker.graphQLNotifications)
    let after = try await Self.cursor(of: endpoint, on: fixture.external, session: fixture.kept)
    _ = try await fixture.external.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: "access-sessions-external"), endpoint: endpoint,
      sessionId: fixture.kept, query: changes, variables: .object(["after": .string(after)]))

    fixture.take()
    _ = try await fixture.taker.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: "access-sessions-taker"), endpoint: endpoint,
      sessionId: fixture.lost, query: changes,
      variables: .object([
        "after": .string(try await Self.cursor(of: endpoint, on: fixture.taker, session: fixture.lost))
      ]))
    let first = try await Self.mark(fixture.kept, on: fixture, recorder: externalRecorder) {
      try await Self.rename($0, on: fixture.taker)
    }
    try await Self.rename(fixture.lost, on: fixture.taker)
    let second = try await Self.mark(fixture.kept, on: fixture, recorder: externalRecorder) {
      try await Self.rename($0, on: fixture.taker)
    }
    let taken = try await takerRecorder.wait(for: "the change of the taken session") { recorded in
      Self.changedIDs(in: recorded).contains(fixture.lost.rawValue)
    }

    let between = Array(second[first.count..<second.count])
    #expect(!Self.changedIDs(in: between).contains(fixture.lost.rawValue))
    #expect(Self.changedIDs(in: taken).contains(fixture.lost.rawValue))
  }

  /// An external client that lost a session to a take gets no more `snapshots`
  /// changes of it on the subscription of the agent endpoint that it opened
  /// while it owned the session.
  @Test func aClientThatLostASessionGetsNoMoreOfItsSnapshotChanges() async throws {
    let fixture = try await LostSessionFixture.make(
      label: "SessionAccessSourceTests-snapshots", withGit: true)
    let endpoint = SnapshotsGraph.endpointName
    let changes = "subscription($after: String) { changes(after: $after) { sessionId } }"
    let externalRecorder = try #require(fixture.external.graphQLNotifications)
    let after = try await Self.cursor(of: endpoint, on: fixture.external, session: fixture.kept)
    _ = try await fixture.external.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: "access-snapshots-external"), endpoint: endpoint,
      sessionId: fixture.kept, query: changes, variables: .object(["after": .string(after)]))

    fixture.take()
    let first = try await Self.markSnapshot(fixture.kept, of: fixture, recorder: externalRecorder)
    try await Self.takeSnapshot(of: fixture.lost, in: fixture.lostFolder, agent: fixture.agent)
    let second = try await Self.markSnapshot(fixture.kept, of: fixture, recorder: externalRecorder)

    let between = Array(second[first.count..<second.count])
    #expect(!Self.snapshotSessionIDs(in: between).contains(fixture.lost.rawValue))
    #expect(Self.snapshotSessionIDs(in: second).contains(fixture.kept.rawValue))
  }

  // MARK: - Helpers

  /// A table with an external connection that started ``started`` and owns
  /// ``resumed``, which it did not start, and a device of the user.
  ///
  /// - Returns: The table.
  private static func table() -> ConnectionTable {
    let table = ConnectionTable()
    table.add(nil, id: external, trust: .external)
    table.add(nil, id: device, trust: .userDevice)
    table.recordStart(of: started, by: external)
    #expect(table.take(resumed, by: external))
    return table
  }

  /// The cursor of an endpoint, read over the wire of a harness.
  ///
  /// - Parameters:
  ///   - endpoint: The name of the endpoint.
  ///   - harness: The harness whose client reads.
  ///   - session: The session of the call.
  /// - Returns: The cursor.
  /// - Throws: Whatever the wire throws, and an expectation failure for no
  ///   cursor.
  private static func cursor(
    of endpoint: String, on harness: AgentClientHarness, session: SessionId
  ) async throws -> String {
    let result = try await harness.execute(
      endpoint: endpoint, sessionId: session, query: "{ cursor }")
    #expect(result.errors == nil)
    return try #require(result.cursor)
  }

  /// Gives a session a new title over the wire of a harness. Each call gives
  /// an other title, because a rename to the same title changes nothing and
  /// makes no change event.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - harness: The harness whose client renames.
  /// - Throws: Whatever the wire throws.
  private static func rename(_ session: SessionId, on harness: AgentClientHarness) async throws {
    let result = try await harness.execute(
      endpoint: "sessions", sessionId: session,
      query: "mutation($id: ID!, $title: String!) { renameSession(input: {id: $id, title: $title}) { __typename } }",
      variables: .object(["id": .string(session.rawValue), "title": .string("marker \(UUID().uuidString)")]))
    #expect(result.errors == nil)
  }

  /// Makes one change of `session` with `change`, and waits until the
  /// recorder has one more `sessions` change of it. Each change before it on
  /// the subscription has then come.
  ///
  /// - Parameters:
  ///   - session: The session of the marker.
  ///   - fixture: The fixture.
  ///   - recorder: The recorder of the subscription.
  ///   - change: Makes the change.
  /// - Returns: Each notification of the subscription up to the marker.
  /// - Throws: Whatever the change or the wait throws.
  private static func mark(
    _ session: SessionId, on fixture: LostSessionFixture, recorder: GraphQLTunnelRecorder,
    change: (SessionId) async throws -> Void
  ) async throws -> [GraphQLTunnelNotification] {
    let before = try await Self.now(recorder).filter {
      Self.changedIDs(in: [$0]).contains(session.rawValue)
    }.count
    try await change(session)
    return try await recorder.wait(for: "the marker change of \(session)") { recorded in
      recorded.filter { Self.changedIDs(in: [$0]).contains(session.rawValue) }.count > before
    }
  }

  /// Takes one snapshot of `session`, and waits until the recorder has one
  /// more `snapshots` change of it.
  ///
  /// - Parameters:
  ///   - session: The session of the marker.
  ///   - fixture: The fixture.
  ///   - recorder: The recorder of the subscription.
  /// - Returns: Each notification of the subscription up to the marker.
  /// - Throws: Whatever the take or the wait throws.
  private static func markSnapshot(
    _ session: SessionId, of fixture: LostSessionFixture, recorder: GraphQLTunnelRecorder
  ) async throws -> [GraphQLTunnelNotification] {
    let count = { @Sendable (recorded: [GraphQLTunnelNotification]) in
      snapshotSessionIDs(in: recorded).filter { $0 == session.rawValue }.count
    }
    let before = count(try await Self.now(recorder))
    try await takeSnapshot(of: session, in: fixture.keptFolder, agent: fixture.agent)
    return try await recorder.wait(for: "the marker snapshot of \(session)") { recorded in
      count(recorded) > before
    }
  }

  /// The notifications that a recorder has now.
  ///
  /// - Parameter recorder: The recorder.
  /// - Returns: The notifications.
  /// - Throws: What the wait throws.
  private static func now(_ recorder: GraphQLTunnelRecorder) async throws
    -> [GraphQLTunnelNotification]
  {
    try await recorder.wait(for: "the notifications now") { _ in true }
  }

  /// Writes a new file in the folder of a session and takes a manual
  /// snapshot of its session key.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - folder: The working directory of the session.
  ///   - agent: The agent.
  /// - Throws: Whatever the write or the store throws.
  private static func takeSnapshot(
    of session: SessionId, in folder: URL, agent: RoutedACPAgent
  ) async throws {
    // The hooks of the session (its start and its earlier events) take their
    // checkpoints on the queue of the dispatcher. One that runs after the
    // write takes the new file first, and the manual take then finds no
    // change. The drain ends each queued hook before the write.
    await agent.hooks.dispatcher.drain()
    try "\(UUID().uuidString)\n".write(
      to: folder.appendingPathComponent("\(UUID().uuidString).txt"), atomically: true,
      encoding: .utf8)
    let key = try #require(SnapshotSessionKeys.shared.sessionKey(of: session.rawValue))
    let checkpoint = try await agent.hooks.snapshotStore.take(
      sessionKey: key, owner: session.rawValue, trigger: .manual(label: nil))
    #expect(checkpoint != nil)
  }

  /// The ids of the `changed` field of each `sessions` change in a list of
  /// notifications: the sessions whose facts, state or inbox changed.
  ///
  /// - Parameter notifications: The notifications.
  /// - Returns: The ids, in order.
  private static func changedIDs(in notifications: [GraphQLTunnelNotification]) -> [String] {
    nextChanges(in: notifications).flatMap { change -> [String] in
      switch change["changed"] {
      case .array(let ids): ids.compactMap(jsonString(of:))
      case .string(let id): [id]
      default: []
      }
    }
  }

  /// The `sessionId` of each `snapshots` change in a list of notifications.
  ///
  /// - Parameter notifications: The notifications.
  /// - Returns: The ids, in order.
  private static func snapshotSessionIDs(in notifications: [GraphQLTunnelNotification]) -> [String]
  {
    nextChanges(in: notifications).compactMap { jsonString(of: $0["sessionId"]) }
  }

  /// The `changes` object of each `_sah/graphql/next` notification.
  ///
  /// - Parameter notifications: The notifications.
  /// - Returns: The objects, in order.
  private static func nextChanges(in notifications: [GraphQLTunnelNotification]) -> [[String:
    JSONValue]]
  {
    notifications.compactMap { notification in
      guard case .next(let next) = notification else { return nil }
      return jsonObject(of: jsonObject(of: next.payload.data)?["changes"])
    }
  }
}

/// One agent where an external client owns a session that it did not start
/// (``lost``) and owns a session that it started (``kept``), and a device of
/// the user that can take ``lost``.
private struct LostSessionFixture {
  /// The agent.
  let agent: RoutedACPAgent

  /// The external connection.
  let external: AgentClientHarness

  /// The device of the user that takes ``lost``.
  let taker: AgentClientHarness

  /// The session that a device started, and that ``external`` owns by
  /// `session/resume` after that device closed.
  let lost: SessionId

  /// The working directory of ``lost``.
  let lostFolder: URL

  /// The session that ``external`` started.
  let kept: SessionId

  /// The working directory of ``kept``.
  let keptFolder: URL

  /// Makes the agent and the sessions.
  ///
  /// - Parameters:
  ///   - label: The prefix of the folder names.
  ///   - withGit: Whether each folder is a git work tree, so the snapshot
  ///     store takes checkpoints of it.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent start, git or the wire throws.
  static func make(label: String, withGit: Bool) async throws -> LostSessionFixture {
    let agent = try await AgentClientHarness.makeAgent()
    let lostFolder = makeResolvedDirectory(label: "\(label)-lost")
    let keptFolder = makeResolvedDirectory(label: "\(label)-kept")
    if withGit {
      try GitVerbSupport.makeRepository(in: lostFolder, branch: "main")
      try GitVerbSupport.makeRepository(in: keptFolder, branch: "main")
    }
    let starter = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await starter.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let lost = try await starter.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: lostFolder)
    ).sessionId
    await ConnectionCloseTests.dropClientEnd(of: starter)
    await agent.waitForTeardown(of: starter.routedConnection.id)
    #expect(agent.connections.owner(of: lost) == nil)

    let external = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    _ = try await external.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let kept = try await external.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: keptFolder)
    ).sessionId
    // The take of `session/resume` (`ConnectionTable.take`): the subject here is the access of
    // each event of a subscription, which reads only this table.
    #expect(agent.connections.take(lost, by: external.routedConnection.id))
    #expect(agent.connections.owner(of: lost) == external.routedConnection.id)

    let taker = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await taker.connection.initialize(AgentClientHarness.makeInitializeRequest())
    return LostSessionFixture(
      agent: agent, external: external, taker: taker, lost: lost, lostFolder: lostFolder,
      kept: kept, keptFolder: keptFolder)
  }

  /// The device of the user takes ``lost``, as its `session/resume` does.
  func take() {
    #expect(agent.connections.take(lost, by: taker.routedConnection.id))
    #expect(agent.connections.owner(of: lost) == taker.routedConnection.id)
  }
}

