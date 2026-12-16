import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import GraphQL
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The GraphQL tunnel of the agent (ACPA-13, ACP-5): each `_sah/graphql/*`
/// call of a connection runs on the one endpoint `sah`, and the resolver of
/// each group that it selects gets a `GraphQLViewer` built from the row of
/// that connection in the connection table: its id, its trust, the sessions
/// that it owns, the sessions that any connection owns, and the sessions that
/// it started.
///
/// Each test binds its connections to one agent over the in-memory wire. Two
/// session tool factories give two probe groups, one with the session-folder
/// scope and one with the server scope, so the start schema and each session
/// of the agent have them, and each probe records the viewer of each call.
@Suite(.closesHarnesses) struct GraphQLTunnelTests {
  /// The name of the probe group with the session-folder scope.
  fileprivate static let folderProbeName = "folderProbe"

  /// The name of the probe group with the server scope.
  fileprivate static let serverProbeName = "serverProbe"

  /// The document that calls the session-folder probe.
  private static let folderQuery = "{ folderProbe { probe } }"

  /// The document that calls the server probe.
  private static let serverQuery = "{ serverProbe { probe } }"

  /// The subscription to the feed of the session-folder probe.
  private static let folderSubscription = "subscription { folderProbeProbe }"

  /// A document that selects the session-folder probe and a group that the
  /// schema does not have.
  private static let unknownGroupQuery = "{ folderProbe { probe } noSuchGroup { probe } }"

  /// A subscription to a feed that the schema does not have.
  private static let unknownFeedSubscription = "subscription { noSuchGroupChanged }"

  /// The code of a document that does not validate against the schema.
  private static let validationFailedCode = "GRAPHQL_VALIDATION_FAILED"

  /// The `cursor` query of the `settings`, `snapshots` and `profiles`
  /// groups (EXTRAS-9 rule 9).
  private static let settingsCursorOnlyQuery = "{ settings { cursor } }"

  /// The `cursor` query of the `snapshots` group.
  private static let snapshotsCursorQuery = "{ snapshots { cursor } }"

  /// The `cursor` query of the `profiles` group.
  private static let profilesCursorQuery = "{ profiles { cursor } }"

  /// The `cursor` query of the `settings` group for one working
  /// directory, given in the `cwd` variable.
  private static let settingsCursorQuery = "query($cwd: String) { settings { cursor(cwd: $cwd) } }"

  /// The key path that the session-level change of the settings tests
  /// changes.
  private static let triggerKeyPath = ["compaction", "trigger"]

  /// The value of ``triggerKeyPath`` that the session-level change sets.
  private static let sessionTrigger = 0.9

  /// An update of a setting on the session level of the working
  /// directory in the `cwd` variable: the key path in the `id`
  /// variable gets the value in the `value` variable.
  private static let sessionSetMutation = """
    mutation($id: ID!, $value: JSON!, $cwd: String) {
      settings { update(input: {id: $id, value: $value, level: SESSION, cwd: $cwd}) { level } }
    }
    """

  /// A subscription to the feed of the `settings` group after the cursor in
  /// the `after` variable, for the working directory in the `cwd` variable.
  private static let settingsChangesSubscription = """
    subscription($after: String, $cwd: String) { settingsChanged(after: $after, cwd: $cwd) { cursor cwd keyPath } }
    """

  /// Two connections on one agent each make a session and a `_sah/graphql/execute` call on it.
  /// The resolver gets a viewer with the id of the calling connection, the session that it owns
  /// and started, and both sessions as owned by a client.
  @Test
  func eachTunnelCallGetsTheViewerOfItsOwnConnection() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-viewers")

    let deviceResult = try await fixture.device.execute(
      sessionId: fixture.deviceSession, query: Self.folderQuery)
    let otherResult = try await fixture.other.execute(
      sessionId: fixture.otherSession, query: Self.folderQuery)

    let bothSessions: Set<String> = [
      fixture.deviceSession.rawValue, fixture.otherSession.rawValue,
    ]
    let deviceViewer = GraphQLViewer(
      clientId: fixture.device.routedConnection.id.rawValue,
      ownedSessions: [fixture.deviceSession.rawValue], clientOwnedSessions: bothSessions,
      startedSessions: [fixture.deviceSession.rawValue], actor: LocalUser.current.actor)
    let otherViewer = GraphQLViewer(
      clientId: fixture.other.routedConnection.id.rawValue,
      ownedSessions: [fixture.otherSession.rawValue], clientOwnedSessions: bothSessions,
      startedSessions: [fixture.otherSession.rawValue],
      actor: LocalUser.current.actor)
    #expect(fixture.log.viewers.value == [deviceViewer, otherViewer])
    #expect(deviceResult == ProbeEndpoint.answer(ofGroup: Self.folderProbeName))
    #expect(otherResult == ProbeEndpoint.answer(ofGroup: Self.folderProbeName))
  }

  /// Two clients claim an identity in the `_meta` of `initialize`. The resolver of a tunnel
  /// call of each gets the claim.
  @Test
  func aTunnelCallReachesTheEndpointWithTheActorOfItsConnection() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "GraphQLTunnelTests-actor-cache"))
    let log = ProbeLog()
    try await agent.registerSessionToolFactories(ProbeGroups.factories(log: log, holdsStreams: false))
    let claimed = GraphQLActor(id: "icloud/ABC", name: "Pat Person", aliases: ["local/pat"])
    let plain = AgentClientHarness.makeInitializeRequest()
    let claiming = InitializeRequest(
      info: plain.info, protocolVersion: plain.protocolVersion, capabilities: plain.capabilities,
      meta: .object([
        GraphQLActor.initializeMetaKey: try claimed.metaValue(as: JSONValue.self)
      ]))
    let device = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.client))
    let other = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.client))
    for harness in [device, other] {
      _ = try await harness.connection.initialize(claiming)
      _ = try await harness.connection.newSession(
        AgentClientHarness.makeNewSessionRequest(
          cwd: makeResolvedDirectory(label: "GraphQLTunnelTests-actor")))
    }

    _ = try await device.execute(
      sessionId: nil, query: Self.serverQuery)
    _ = try await other.execute(sessionId: nil, query: Self.serverQuery)

    #expect(log.viewers.value.map { $0?.actor } == [claimed, claimed])
  }

  /// A call that selects a group that the schema of `sah` does not have gives
  /// a result with the validation error, and no data. No group of the call
  /// runs, also not the group that the schema has.
  @Test
  func aCallThatSelectsAnUnknownGroupRunsNoGroup() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-unknown")

    let result = try await fixture.device.execute(
      sessionId: fixture.deviceSession, query: Self.unknownGroupQuery)

    #expect(result.errorCodes == [Self.validationFailedCode])
    #expect(result.data == nil)
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A call of a connection that has no row in the connection table (it
  /// closed) gives `NOT_FOUND`, and no endpoint runs.
  @Test
  func aCallOfAConnectionWithNoRowGivesNotFound() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-closed")

    let result = await fixture.device.agent.executeGraphQL(
      SAH.GraphQL.ExecuteRequest(sessionId: fixture.deviceSession, query: Self.folderQuery),
      from: ConnectionId(rawValue: "GraphQLTunnelTests-closed-connection"))

    #expect(result.errorCodes == ["NOT_FOUND"])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A connection sees each folder: its call on the session of another connection reaches the
  /// resolver.
  @Test
  func aCallOnTheFolderOfAnotherConnectionReachesTheResolver() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-device-folder")

    let result = try await fixture.device.execute(
      sessionId: fixture.otherSession, query: Self.folderQuery)

    #expect(result == ProbeEndpoint.answer(ofGroup: Self.folderProbeName))
    #expect(
      fixture.log.viewers.value.map { $0?.clientId } == [
        fixture.device.routedConnection.id.rawValue
      ])
  }

  /// A call on a session-folder group with no session gives
  /// `SESSION_REQUIRED`: the session selects the folder.
  @Test
  func aFolderCallWithNoSessionGivesTheSessionRequiredCode() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-no-session")

    let result = try await fixture.device.execute(sessionId: nil, query: Self.folderQuery)

    #expect(result.errorCodes == ["SESSION_REQUIRED"])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A server group needs no session: the server probe of the session
  /// tools, and the `settings`, `snapshots` and `profiles` groups of the
  /// agent, each answer a call with no session.
  @Test
  func theServerGroupsAnswerACallWithNoSession() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-server")

    let probe = try await fixture.other.execute(sessionId: nil, query: Self.serverQuery)
    let settings = try await fixture.device.execute(
      sessionId: nil, query: Self.settingsCursorOnlyQuery)
    let snapshots = try await fixture.device.execute(
      sessionId: nil, query: Self.snapshotsCursorQuery)
    let profiles = try await fixture.device.execute(
      sessionId: nil, query: Self.profilesCursorQuery)

    #expect(probe == ProbeEndpoint.answer(ofGroup: Self.serverProbeName))
    #expect([settings, snapshots, profiles].compactMap(\.errors).isEmpty)
    #expect(settings.cursor(ofGroup: SettingsGraph.endpointName) != nil)
    #expect(snapshots.cursor(ofGroup: SnapshotsGraph.endpointName) != nil)
    #expect(profiles.cursor(ofGroup: ModelsGraph.groupName) != nil)
  }

  /// `_sah/graphql/endpoints` lists the one endpoint `sah`, with a group for
  /// each package, each group of the agent and each session tool factory.
  @Test
  func theEndpointListHasTheOneEndpointWithItsGroups() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-list")

    let response = try await fixture.device.connection.callExtensionMethod(
      SAH.GraphQL.Method.endpoints, SAH.GraphQL.EndpointsRequest(),
      returning: SAH.GraphQL.EndpointsResponse.self)

    #expect(response.endpoints.map(\.name) == [SAH.GraphQL.oneEndpointName])
    let endpoint = try #require(response.endpoints.first)
    let expected: Set<String> = [
      SettingsGraph.endpointName, SnapshotsGraph.endpointName, ModelsGraph.groupName,
      MarketplacesGraph.endpointName, Self.folderProbeName, Self.serverProbeName,
    ]
    #expect(expected.isSubset(of: Set(endpoint.groups.map(\.name))))
    let folderProbe = try #require(endpoint.groups.first { $0.name == Self.folderProbeName })
    #expect(folderProbe.scope == .sessionFolder)
    #expect(endpoint.schema.contains("folderProbeProbe"))
  }

  /// The `initialize` response advertises the tunnel in `_meta.sah`, with
  /// the one endpoint and the groups of the agent.
  @Test
  func initializeAdvertisesTheEndpointOfTheTunnel() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let harness = await AgentClientHarness.makeRecording(agent: agent)

    let response = try await harness.connection.initialize(
      AgentClientHarness.makeInitializeRequest())

    let advertised = try #require(SAH.InitializeMeta.extract(from: response.meta))
    #expect(advertised.version == SAH.version)
    #expect(advertised.graphql.map(\.name) == [SAH.GraphQL.oneEndpointName])
    let groups = Set(advertised.graphql.flatMap(\.groups).map(\.name))
    #expect(groups.isSuperset(of: [SettingsGraph.endpointName, SnapshotsGraph.endpointName]))
  }

  /// `_sah/graphql/subscribe` sends each event of the stream of the
  /// endpoint in `_sah/graphql/next`, and `_sah/graphql/complete` at its
  /// end. The resolver gets the viewer of the calling connection.
  @Test
  func aSubscriptionSendsEachEventAndThenComplete() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-subscribe")
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-1")
    let recorder = try #require(fixture.other.graphQLNotifications)

    _ = try await fixture.other.subscribe(
      id: subscriptionId, sessionId: fixture.otherSession, query: Self.folderSubscription)
    let notifications = try await recorder.wait(for: "the end of the subscription") { recorded in
      recorded.contains(where: \.endsSubscription)
    }

    #expect(
      notifications == [
        .next(
          SAH.GraphQL.NextNotification(
            subscriptionId: subscriptionId,
            payload: ProbeEndpoint.event(ofGroup: Self.folderProbeName))
        ),
        .complete(SAH.GraphQL.CompleteNotification(subscriptionId: subscriptionId)),
      ])
    #expect(
      fixture.log.viewers.value.map { $0?.clientId } == [
        fixture.other.routedConnection.id.rawValue
      ])
  }

  /// A subscription to a feed that the schema does not have gives the
  /// validation error, and no resolver runs.
  @Test
  func aSubscriptionToAnUnknownFeedGivesTheValidationError() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-subscribe-unknown")

    let codes = try await Self.errorCodesOfSubscription(
      Self.unknownFeedSubscription, on: fixture.device, sessionId: fixture.deviceSession)

    #expect(codes == [Self.validationFailedCode])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A subscription to the feed of a session-folder group with no session
  /// gives `SESSION_REQUIRED`, and the feed never starts.
  @Test
  func aFolderSubscriptionWithNoSessionGivesTheSessionRequiredCode() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-subscribe-no-session")

    let codes = try await Self.errorCodesOfSubscription(
      Self.folderSubscription, on: fixture.device, sessionId: nil)

    #expect(codes == ["SESSION_REQUIRED"])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// `_sah/graphql/unsubscribe` stops a subscription that is still open:
  /// the stream of the endpoint ends.
  @Test
  func anUnsubscribeEndsTheStreamOfTheEndpoint() async throws {
    let fixture = try await TunnelFixture.make(
      label: "GraphQLTunnelTests-unsubscribe", holdsStreams: true)
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-held")
    let recorder = try #require(fixture.device.graphQLNotifications)

    _ = try await fixture.device.subscribe(
      id: subscriptionId, sessionId: fixture.deviceSession, query: Self.folderSubscription)
    _ = try await recorder.wait(for: "the first event") { !$0.isEmpty }
    try await fixture.device.connection.sendExtensionNotification(
      SAH.GraphQL.Method.unsubscribe,
      SAH.GraphQL.UnsubscribeNotification(subscriptionId: subscriptionId))

    _ = try await fixture.log.endedStreams.wait(for: "the end of the held stream") { $0 == 1 }
  }

  /// A subscription id is unique for each connection (ACP-5): two
  /// connections open one id each, and the unsubscribe of one connection
  /// ends its own stream, not the stream of the other one.
  @Test
  func anUnsubscribeEndsOnlyTheSubscriptionOfItsOwnConnection() async throws {
    let fixture = try await TunnelFixture.make(
      label: "GraphQLTunnelTests-shared-id", holdsStreams: true)
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-shared")
    let deviceRecorder = try #require(fixture.device.graphQLNotifications)
    let otherRecorder = try #require(fixture.other.graphQLNotifications)

    _ = try await fixture.device.subscribe(
      id: subscriptionId, sessionId: fixture.deviceSession, query: Self.folderSubscription)
    _ = try await fixture.other.subscribe(
      id: subscriptionId, sessionId: fixture.otherSession, query: Self.folderSubscription)
    _ = try await deviceRecorder.wait(for: "the first device event") { !$0.isEmpty }
    _ = try await otherRecorder.wait(for: "the first event of the other connection") { !$0.isEmpty }
    try await fixture.device.connection.sendExtensionNotification(
      SAH.GraphQL.Method.unsubscribe,
      SAH.GraphQL.UnsubscribeNotification(subscriptionId: subscriptionId))
    _ = try await fixture.log.endedStreams.wait(for: "the end of the device stream") { $0 == 1 }
    await fixture.other.close()

    _ = try await fixture.log.endedStreams.wait(for: "the end of the stream of the other connection") { $0 == 2 }
    // The two subscribe calls run on two connections, so the endpoint can start the two
    // streams in either order: the test reads which viewers it saw, not their order.
    #expect(
      Set(fixture.log.viewers.value.map { $0?.clientId })
        == [
          fixture.device.routedConnection.id.rawValue,
          fixture.other.routedConnection.id.rawValue,
        ])
  }

  /// The close of a connection ends each subscription that it holds.
  @Test
  func theCloseOfAConnectionEndsItsSubscriptions() async throws {
    let fixture = try await TunnelFixture.make(
      label: "GraphQLTunnelTests-close", holdsStreams: true)
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-closed")
    let recorder = try #require(fixture.other.graphQLNotifications)

    _ = try await fixture.other.subscribe(
      id: subscriptionId, sessionId: fixture.otherSession, query: Self.folderSubscription)
    _ = try await recorder.wait(for: "the first event") { !$0.isEmpty }
    await fixture.other.close()

    _ = try await fixture.log.endedStreams.wait(for: "the end of the held stream") { $0 == 1 }
  }

  // MARK: - The answer of a subscribe

  /// The answer of `_sah/graphql/subscribe` tells that the subscription is live (Kanban: subscribe
  /// first, then read): it waits for the subscribe of the endpoint, and a write directly after it
  /// arrives.
  @Test
  func theAnswerOfASubscribeWaitsUntilTheSubscriptionIsLive() async throws {
    let held = try await HeldSubscribe.start(label: "GraphQLTunnelTests-live")
    let recorder = try #require(held.harness.graphQLNotifications)

    // The answer of a later call on the connection comes back, and the subscribe still has none.
    _ = try await held.roundTrip()
    #expect(!held.hasEnded.value)

    held.hold.release()
    _ = try await held.answer.value
    held.fixture.log.write(Self.writtenEvent)
    _ = try await recorder.wait(for: "the write directly after the answer") { recorded in
      recorded.contains(
        .next(SAH.GraphQL.NextNotification(subscriptionId: held.id, payload: Self.writtenEvent)))
    }
  }

  /// An unsubscribe that comes while the subscribe waits ends the request with
  /// `requestCancelled`, and leaves no subscriber.
  @Test
  func anUnsubscribeDuringTheSubscribeLeavesNoSubscriber() async throws {
    let held = try await HeldSubscribe.start(label: "GraphQLTunnelTests-unsubscribe-early")

    try await held.harness.connection.sendExtensionNotification(
      SAH.GraphQL.Method.unsubscribe,
      SAH.GraphQL.UnsubscribeNotification(subscriptionId: held.id))
    // The connection serves its notifications in order, so after this answer the unsubscribe ran.
    _ = try await held.roundTrip()
    held.hold.release()

    let error = await #expect(throws: RequestError.self) { try await held.answer.value }
    #expect(error?.code == .requestCancelled)
    try await held.expectNoSubscriber()
  }

  /// An unsubscribe ends a subscribe whose endpoint does not answer: the request gets
  /// `requestCancelled` while the endpoint still holds its subscribe.
  @Test
  func anUnsubscribeEndsASubscribeWhoseEndpointDoesNotAnswer() async throws {
    let held = try await HeldSubscribe.start(label: "GraphQLTunnelTests-unsubscribe-stuck")

    try await held.harness.connection.sendExtensionNotification(
      SAH.GraphQL.Method.unsubscribe,
      SAH.GraphQL.UnsubscribeNotification(subscriptionId: held.id))

    let error = await #expect(throws: RequestError.self) { try await held.answer.value }
    #expect(error?.code == .requestCancelled)
  }

  /// The close of its session ends a subscribe whose endpoint does not answer: the request gets
  /// `NOT_FOUND` while the endpoint still holds its subscribe.
  @Test
  func aCloseOfTheSessionEndsASubscribeWhoseEndpointDoesNotAnswer() async throws {
    let held = try await HeldSubscribe.start(label: "GraphQLTunnelTests-session-close-stuck")

    _ = try await held.harness.connection.closeSession(
      CloseSessionRequest(sessionId: held.fixture.otherSession))

    let error = await #expect(throws: RequestError.self) { try await held.answer.value }
    #expect(Self.errorCodes(of: try #require(error)) == [Self.notFoundCode])
  }

  /// The answer of a subscribe is on the wire before the first event of its subscription, also
  /// when the stream of the endpoint holds an event at its start.
  @Test
  func theAnswerOfASubscribeComesBeforeItsFirstEvent() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-order", tapsWire: true)
    let recorder = try #require(fixture.other.graphQLNotifications)

    _ = try await fixture.other.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: "subscription-order"),
      sessionId: fixture.otherSession, query: Self.folderSubscription)
    _ = try await recorder.wait(for: "the end of the subscription") {
      $0.contains(where: \.endsSubscription)
    }

    // The subscribe is the last request of the connection, so its answer is the last result.
    let lines = try #require(await fixture.other.wireTap?.lines)
    let answer = try #require(lines.lastIndex { $0.contains("\"result\"") })
    let firstEvent = try #require(lines.firstIndex { $0.contains(SAH.GraphQL.Method.next) })
    #expect(answer < firstEvent)
  }

  /// A connection that closes while its subscribe waits leaves no subscriber.
  @Test
  func aCloseOfTheConnectionDuringTheSubscribeLeavesNoSubscriber() async throws {
    let held = try await HeldSubscribe.start(label: "GraphQLTunnelTests-close-early")

    await held.harness.close()
    held.hold.release()

    await #expect(throws: (any Error).self) { try await held.answer.value }
    try await held.expectNoSubscriber()
  }

  /// A session that closes while a subscribe on it waits refuses the request with `NOT_FOUND`, and
  /// leaves no subscriber.
  @Test
  func aCloseOfTheSessionDuringTheSubscribeLeavesNoSubscriber() async throws {
    let held = try await HeldSubscribe.start(label: "GraphQLTunnelTests-session-close-early")

    _ = try await held.harness.connection.closeSession(
      CloseSessionRequest(sessionId: held.fixture.otherSession))
    held.hold.release()

    let error = await #expect(throws: RequestError.self) { try await held.answer.value }
    #expect(Self.errorCodes(of: try #require(error)) == [Self.notFoundCode])
    try await held.expectNoSubscriber()
  }

  /// A subscribe that the agent refuses gives the error of the request, with the GraphQL errors in
  /// its data. It sends no notification, and its id is free for the next subscribe.
  @Test
  func aRefusedSubscribeIsTheErrorOfTheRequest() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-subscribe-refused")
    let id = SAH.GraphQL.SubscriptionId(rawValue: "subscription-refused-session")
    let recorder = try #require(fixture.device.graphQLNotifications)

    let error = await #expect(throws: RequestError.self) {
      try await fixture.device.subscribe(
        id: id, sessionId: SessionId(rawValue: "no-such-session"), query: Self.folderSubscription)
    }
    _ = try await fixture.device.subscribe(
      id: id, sessionId: fixture.deviceSession, query: Self.folderSubscription)
    let notifications = try await recorder.wait(for: "the end of the second subscription") {
      $0.contains(where: \.endsSubscription)
    }

    #expect(error?.code == .invalidParams)
    #expect(Self.errorCodes(of: try #require(error)) == [Self.notFoundCode])
    #expect(
      notifications == [
        .next(
          SAH.GraphQL.NextNotification(
            subscriptionId: id, payload: ProbeEndpoint.event(ofGroup: Self.folderProbeName))),
        .complete(SAH.GraphQL.CompleteNotification(subscriptionId: id)),
      ])
  }

  // MARK: - One agent, two connections, two folders (D88, D120)

  /// One agent serves two connections at the same time, each with a
  /// session in its own folder, over one `settings` endpoint (D88, D120,
  /// EXTRAS-9 rule 1): the `cursor` query of each connection, for the
  /// folder of its own session, gives the same cursor.
  @Test
  func twoConnectionsInTwoFoldersReadOneSettingsCursor() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-settings-cursor")
    let second = try await fixture.secondDevice(label: "GraphQLTunnelTests-settings-cursor")

    let deviceCursor = try await Self.settingsCursor(
      on: fixture.device, sessionId: fixture.deviceSession, folder: fixture.deviceFolder)
    let secondCursor = try await Self.settingsCursor(
      on: second.harness, sessionId: second.session, folder: second.folder)

    #expect(fixture.deviceFolder != second.folder)
    #expect(deviceCursor == secondCursor)
  }

  /// A change of the settings from one connection reaches the other
  /// connection (D88, D120): a second device of the user subscribes to
  /// `settingsChanged` for the folder of its own session, after its own
  /// cursor, and the `settings { update }` of the first device on the session
  /// level of the other folder comes to it in `_sah/graphql/next`.
  @Test
  func aSettingsChangeFromOneConnectionReachesTheChangesOfTheOther() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-settings-changes")
    let second = try await fixture.secondDevice(label: "GraphQLTunnelTests-settings-changes")
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-settings-changes")
    let recorder = try #require(second.harness.graphQLNotifications)
    let after = try await Self.settingsCursor(
      on: second.harness, sessionId: second.session, folder: second.folder)

    _ = try await second.harness.subscribe(
      id: subscriptionId, sessionId: second.session, query: Self.settingsChangesSubscription,
      variables: .object(["after": .string(after), "cwd": .string(second.folder.path)]))
    let mutation = try await fixture.device.execute(
      sessionId: fixture.deviceSession, query: Self.sessionSetMutation,
      variables: .object([
        "id": .string(Self.triggerKeyPath.joined(separator: ".")), "value": .number(Self.sessionTrigger),
        "cwd": .string(fixture.deviceFolder.path),
      ]))
    let notifications = try await recorder.wait(for: "the change of the device connection") {
      recorded in
      Self.triggerChange(in: recorded) != nil
    }

    #expect(mutation.errors == nil)
    let change = try #require(Self.triggerChange(in: notifications))
    #expect(change["cwd"] == .string(fixture.deviceFolder.path))
    #expect(change["cursor"] != .string(after))
    #expect(!notifications.contains { $0.endsSubscription })
  }

  /// The `snapshots` endpoint is one endpoint of the agent as well (D88,
  /// EXTRAS-9 rule 1): the `cursor` query of each of two connections, on
  /// the session of each in its own folder, gives the same cursor.
  @Test
  func twoConnectionsInTwoFoldersReadOneSnapshotsCursor() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-snapshots-cursor")
    let second = try await fixture.secondDevice(label: "GraphQLTunnelTests-snapshots-cursor")

    let device = try await fixture.device.execute(
      sessionId: fixture.deviceSession, query: Self.snapshotsCursorQuery)
    let other = try await second.harness.execute(
      sessionId: second.session, query: Self.snapshotsCursorQuery)

    #expect(device.errors == nil)
    #expect(other.errors == nil)
    let deviceCursor = try #require(device.cursor(ofGroup: SnapshotsGraph.endpointName))
    #expect(other.cursor(ofGroup: SnapshotsGraph.endpointName) == deviceCursor)
  }

  // MARK: - Helpers

  /// ``triggerKeyPath`` as the JSON value of a variable or of a field.
  private static var triggerKeyPathValue: JSONValue {
    .array(triggerKeyPath.map(JSONValue.string))
  }

  /// Sends one subscription and waits for its end.
  ///
  /// - Parameters:
  ///   - query: The subscription document.
  ///   - harness: The harness whose client subscribes.
  ///   - sessionId: The session of the call, or `nil`.
  /// - Returns: The error codes of each notification of the subscription.
  /// - Throws: Whatever the wire throws.
  private static func errorCodesOfSubscription(
    _ query: String, on harness: AgentClientHarness, sessionId: SessionId?
  ) async throws -> [String] {
    let recorder = try #require(harness.graphQLNotifications)
    _ = try await harness.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: "subscription-refused"), sessionId: sessionId,
      query: query)
    let notifications = try await recorder.wait(for: "the end of the subscription") { recorded in
      recorded.contains(where: \.endsSubscription)
    }
    return errorCodes(of: notifications)
  }

  /// The code of the GraphQL error of a session that a call cannot reach.
  private static let notFoundCode = "NOT_FOUND"

  /// The event that a test writes to the folder probe after a subscribe.
  private static let writtenEvent = SAH.GraphQL.ExecutionResult(
    data: .object([ProbeEndpoint.feed(ofGroup: folderProbeName): .string("written")]))

  /// The codes of the GraphQL errors in the data of a refused request.
  ///
  /// - Parameter error: The error of the request.
  /// - Returns: The codes, in order.
  private static func errorCodes(of error: RequestError) -> [String] {
    guard case .array(let errors)? = jsonObject(of: error.data)?["errors"] else {
      return []
    }
    return SAH.GraphQL.ExecutionResult(errors: errors).errorCodes
  }

  /// A subscribe of the folder probe on the second connection, which waits at a hold in the
  /// endpoint.
  private struct HeldSubscribe {
    /// The agent with its two connections.
    let fixture: TunnelFixture

    /// The hold in the subscribe of the endpoint. A cancel does not end it.
    let hold: UncancellableHold

    /// The id of the subscription.
    let id: SAH.GraphQL.SubscriptionId

    /// The request. It ends with the answer of the agent.
    let answer: Task<SAH.GraphQL.SubscribeResponse, any Error>

    /// Whether the request ended.
    let hasEnded: WatchedValue<Bool>

    /// The connection of the subscription.
    var harness: AgentClientHarness { fixture.other }

    /// Sends the subscribe, and waits until it is at the hold.
    ///
    /// - Parameter label: The prefix of the names of the session folders.
    /// - Returns: The held subscribe.
    /// - Throws: What the agent start, the wire or the wait throws.
    static func start(label: String) async throws -> HeldSubscribe {
      let hold = UncancellableHold()
      // A test that ends early lets the subscribe go, so nothing waits after it.
      HarnessRegistry.runAtTheEndOfTheCurrentTest { hold.release() }
      let fixture = try await TunnelFixture.make(
        label: label, holdsStreams: true, subscribeHold: hold)
      let id = SAH.GraphQL.SubscriptionId(rawValue: "subscription-waits")
      let hasEnded = WatchedValue(false)
      let answer = Task {
        defer { hasEnded.update { $0 = true } }
        return try await fixture.other.subscribe(
          id: id, sessionId: fixture.otherSession, query: folderSubscription)
      }
      try await hold.waitForArrival()
      return HeldSubscribe(fixture: fixture, hold: hold, id: id, answer: answer, hasEnded: hasEnded)
    }

    /// Runs one query on the connection of the subscription.
    ///
    /// - Returns: The result.
    /// - Throws: What the wire throws.
    func roundTrip() async throws -> SAH.GraphQL.ExecutionResult {
      try await harness.execute(sessionId: nil, query: snapshotsCursorQuery)
    }

    /// Expects that the stream which the endpoint made after the hold ended, and that the endpoint
    /// has no subscriber.
    ///
    /// - Throws: ``ConditionWaitTimedOut`` for a stream that does not end.
    func expectNoSubscriber() async throws {
      _ = try await fixture.log.endedStreams.wait(for: "the end of the stream of the endpoint") { $0 == 1 }
      #expect(fixture.log.subscriberCount == 0)
    }
  }

  /// The error codes of each notification of a subscription.
  ///
  /// - Parameter notifications: The recorded notifications.
  /// - Returns: The codes, in order.
  private static func errorCodes(of notifications: [GraphQLTunnelNotification]) -> [String] {
    notifications.flatMap { notification -> [String] in
      switch notification {
      case .next(let next): next.payload.errorCodes
      case .error(let error): SAH.GraphQL.ExecutionResult(errors: error.payload).errorCodes
      case .complete: []
      }
    }
  }

  /// Reads the cursor of the `settings` group over the wire of
  /// `harness`, for the folder of the session of the call.
  ///
  /// - Parameters:
  ///   - harness: The harness whose client sends the call.
  ///   - sessionId: The session of the call.
  ///   - folder: The working directory of that session.
  /// - Returns: The cursor.
  /// - Throws: Whatever the wire throws; an `ExpectationFailedError` when
  ///   the result has errors or no cursor.
  private static func settingsCursor(
    on harness: AgentClientHarness, sessionId: SessionId, folder: URL
  ) async throws -> String {
    let result = try await harness.execute(
      sessionId: sessionId, query: settingsCursorQuery,
      variables: .object(["cwd": .string(folder.path)]))
    #expect(result.errors == nil)
    return try #require(result.cursor(ofGroup: SettingsGraph.endpointName))
  }

  /// The first `settingsChanged` object of the `_sah/graphql/next` notifications
  /// whose key path is ``triggerKeyPath``.
  ///
  /// - Parameter notifications: The recorded notifications.
  /// - Returns: The fields of that change, or `nil` when no notification
  ///   has it.
  private static func triggerChange(in notifications: [GraphQLTunnelNotification]) -> [String:
    JSONValue]?
  {
    notifications.lazy
      .compactMap { notification -> [String: JSONValue]? in
        guard case .next(let next) = notification else {
          return nil
        }
        return jsonObject(of: jsonObject(of: next.payload.data)?["settingsChanged"])
      }
      .first { $0["keyPath"] == triggerKeyPathValue }
  }
}

/// One agent with two bound connections, each with one session in its own
/// folder: a connection with no token and a connection with a token. Two
/// session tool factories give each session the two probe groups.
private struct TunnelFixture {
  /// The connection with no token.
  let device: AgentClientHarness

  /// The connection with a token.
  let other: AgentClientHarness

  /// The session that ``device`` started.
  let deviceSession: SessionId

  /// The session that ``other`` started.
  let otherSession: SessionId

  /// The working directory of ``deviceSession``.
  let deviceFolder: URL

  /// The working directory of ``otherSession``: a different folder
  /// from ``deviceFolder``.
  let otherFolder: URL

  /// The record of the probe endpoints.
  let log: ProbeLog

  /// Makes the agent, registers the probe factories, binds the two
  /// connections, and opens one session on each.
  ///
  /// - Parameters:
  ///   - label: The prefix of the names of the session folders.
  ///   - holdsStreams: Whether the subscription stream of each probe stays
  ///     open after its first event.
  ///   - subscribeHold: Where the subscribe of each probe waits before it is live, or `nil` (the
  ///     default) for no wait.
  ///   - tapsWire: Whether the second connection keeps the lines that the agent sent.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent start or the wire throws.
  static func make(
    label: String, holdsStreams: Bool = false, subscribeHold: UncancellableHold? = nil,
    tapsWire: Bool = false
  ) async throws -> TunnelFixture {
    let agent = try await AgentClientHarness.makeAgent()
    let log = ProbeLog(subscribeHold: subscribeHold)
    try await agent.registerSessionToolFactories(
      ProbeGroups.factories(log: log, holdsStreams: holdsStreams))
    let device = await AgentClientHarness.makeRecording(agent: agent)
    let other = await AgentClientHarness.makeRecording(
      agent: agent, tapsWire: tapsWire,
      connectionInfo: .makeHTTP(bearerToken: TestBearerToken.client))
    let deviceFolder = makeResolvedDirectory(label: "\(label)-device")
    let otherFolder = makeResolvedDirectory(label: "\(label)-other")
    let deviceSession = try await openSession(on: device, in: deviceFolder)
    let otherSession = try await openSession(on: other, in: otherFolder)
    return TunnelFixture(
      device: device, other: other, deviceSession: deviceSession,
      otherSession: otherSession,
      deviceFolder: deviceFolder, otherFolder: otherFolder, log: log)
  }

  /// Binds a second connection to the agent of ``device``,
  /// and opens one session on it in a folder of its own.
  ///
  /// - Parameter label: The prefix of the name of the session folder.
  /// - Returns: The connection, its session, and the folder of the session.
  /// - Throws: Whatever the wire throws.
  func secondDevice(label: String) async throws -> (
    harness: AgentClientHarness, session: SessionId, folder: URL
  ) {
    let harness = await AgentClientHarness.makeRecording(agent: device.agent)
    let folder = makeResolvedDirectory(label: "\(label)-second-device")
    let session = try await Self.openSession(on: harness, in: folder)
    return (harness, session, folder)
  }

  /// Initializes the client of `harness` and opens one session over its
  /// wire, in `folder`.
  ///
  /// - Parameters:
  ///   - harness: The harness whose client opens the session.
  ///   - folder: The working directory of the new session.
  /// - Returns: The id of the new session.
  /// - Throws: Whatever the wire throws.
  private static func openSession(on harness: AgentClientHarness, in folder: URL) async throws
    -> SessionId
  {
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let response = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: folder))
    return response.sessionId
  }
}

/// The record of the probe endpoints: the viewer of each call, in order, the
/// live subscribers, and the count of subscription streams that ended.
private final class ProbeLog: Sendable {
  /// The input of the stream of one subscriber.
  typealias Subscriber = AsyncThrowingStream<String, Error>.Continuation

  /// Where each subscribe waits before its subscriber is live, or `nil`.
  let subscribeHold: UncancellableHold?

  /// The live subscribers, by number, and the next number.
  private let subscribers = Mutex<(live: [Int: Subscriber], next: Int)>(([:], 0))

  /// Makes an empty record.
  ///
  /// - Parameter subscribeHold: Where each subscribe waits, or `nil`.
  init(subscribeHold: UncancellableHold? = nil) {
    self.subscribeHold = subscribeHold
  }

  /// The number of live subscribers.
  var subscriberCount: Int { subscribers.withLock { $0.live.count } }

  /// Makes a subscriber live until its stream ends.
  ///
  /// - Parameter subscriber: The input of its stream.
  func add(_ subscriber: Subscriber) {
    let number = subscribers.withLock { subscribers in
      defer { subscribers.next += 1 }
      subscribers.live[subscribers.next] = subscriber
      return subscribers.next
    }
    subscriber.onTermination = { _ in
      self.subscribers.withLock { $0.live[number] = nil }
      self.endedStreams.update { $0 += 1 }
    }
  }

  /// Gives one event to each subscriber that is live now. A later subscriber does not get it.
  ///
  /// - Parameter event: The event.
  func write(_ event: SAH.GraphQL.ExecutionResult) {
    let text = String(decoding: try! JSONEncoder().encode(event), as: UTF8.self)
    for subscriber in subscribers.withLock({ Array($0.live.values) }) {
      subscriber.yield(text)
    }
  }

  /// The viewer of each call, in order.
  let viewers = WatchedValue<[GraphQLViewer?]>([])

  /// The count of subscription streams that ended.
  let endedStreams = WatchedValue<Int>(0)
}

/// A GraphQL endpoint that records the viewer of each call and answers with
/// fixed JSON.
private struct ProbeEndpoint: GraphQLEndpoint {
  /// The probe endpoint states no name hints.
  let nameHints: [String: String] = [:]

  /// The SDL of the probe schema: one query field and one feed.
  static let probeSchema = """
    type Query { probe: String }
    type Subscription { probe: String }
    """

  /// The JSON text of the answer of each execute.
  static let answerText = #"{"data":{"probe":"ok"}}"#

  /// The answer of a call of a probe group, as the tunnel gives it.
  ///
  /// - Parameter group: The name of the group.
  /// - Returns: The result.
  static func answer(ofGroup group: String) -> SAH.GraphQL.ExecutionResult {
    SAH.GraphQL.ExecutionResult(data: .object([group: .object(["probe": .string("ok")])]))
  }

  /// The name of the field of `Subscription` of `sah` that is the feed of a
  /// probe group.
  ///
  /// - Parameter group: The name of the group.
  /// - Returns: The name.
  static func feed(ofGroup group: String) -> String {
    "\(group)Probe"
  }

  /// The one event of the feed of a probe group, as the tunnel gives it.
  ///
  /// - Parameter group: The name of the group.
  /// - Returns: The result.
  static func event(ofGroup group: String) -> SAH.GraphQL.ExecutionResult {
    SAH.GraphQL.ExecutionResult(data: .object([feed(ofGroup: group): .string("event")]))
  }

  /// The name of the endpoint and of its group.
  let name: String

  /// The version of the schema.
  let version = "1"

  /// The scope of the endpoint.
  let scope: GraphQLEndpointScope

  /// The SDL of the schema.
  let schema = probeSchema

  /// Where the endpoint records each call.
  let log: ProbeLog

  /// Whether the subscription stream stays open after its one event.
  let holdsStreams: Bool

  /// Records the viewer, and answers with ``answerText``.
  func execute(
    query _: String, variables _: [String: Map], operationName _: String?, viewer: GraphQLViewer?
  ) async throws -> String {
    log.viewers.update { $0.append(viewer) }
    return Self.answerText
  }

  /// Records the viewer, and gives a stream of one event. The composer gives
  /// the field of the package the name of the feed, so the event has that
  /// name. The stream ends after the event unless ``holdsStreams``; its end
  /// counts in ``ProbeLog/endedStreams``.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    log.viewers.update { $0.append(viewer) }
    await log.subscribeHold?.wait()
    let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    log.add(continuation)
    continuation.yield(#"{"data":{"\#(Self.feed(ofGroup: name))":"event"}}"#)
    if !holdsStreams {
      continuation.finish()
    }
    return stream
  }
}

/// The two probe groups.
private enum ProbeGroups {
  /// The factories of the session-folder probe and of the server probe.
  ///
  /// - Parameters:
  ///   - log: Where the probes record each call.
  ///   - holdsStreams: Whether each subscription stream stays open.
  /// - Returns: The factories.
  static func factories(log: ProbeLog, holdsStreams: Bool) -> [SessionToolFactory] {
    [
      (GraphQLTunnelTests.folderProbeName, GraphQLEndpointScope.sessionFolder),
      (GraphQLTunnelTests.serverProbeName, GraphQLEndpointScope.server),
    ].map { name, scope in
      EndpointGroupTool(
        endpoint: ProbeEndpoint(name: name, scope: scope, log: log, holdsStreams: holdsStreams),
        fields: GraphQLCatalogGroup.Fields(query: ["probe": "probe"]),
        feeds: [ProbeEndpoint.feed(ofGroup: name): "probe"]
      ).sessionToolFactory
    }
  }
}
