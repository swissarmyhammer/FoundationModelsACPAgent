import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The GraphQL tunnel of the agent (ACPA-13, ACP-5): each `_sah/graphql/*`
/// call of a connection reaches the endpoint that it names, and the resolver
/// gets a `GraphQLViewer` built from the row of that connection in the
/// connection table: its id, its trust, the sessions that it owns, the
/// sessions that any connection owns, and the sessions that it started.
///
/// Each test binds its connections to one agent over the in-memory wire. A
/// host tool gives two probe endpoints, one with the session-folder scope
/// and one with the server scope, so each session of the agent has them as
/// top-level endpoints, and each probe records the viewer of each call.
@Suite(.closesHarnesses) struct GraphQLTunnelTests {
  /// The name of the probe endpoint with the session-folder scope.
  fileprivate static let folderProbeName = "folderProbe"

  /// The name of the probe endpoint with the server scope.
  fileprivate static let serverProbeName = "serverProbe"

  /// The name of an endpoint that the agent does not have.
  private static let unknownEndpointName = "noSuchEndpoint"

  /// The document that each probe call sends.
  private static let probeQuery = "{ probe }"

  /// The `cursor` query, which the `settings` and the `snapshots`
  /// endpoints both have (EXTRAS-9 rule 9).
  private static let cursorQuery = "{ cursor }"

  /// The `cursor` query of the `settings` endpoint for one working
  /// directory, given in the `cwd` variable.
  private static let settingsCursorQuery = "query($cwd: String) { cursor(cwd: $cwd) }"

  /// The key path that the session-level change of the settings tests
  /// changes.
  private static let triggerKeyPath = ["compaction", "trigger"]

  /// The value of ``triggerKeyPath`` that the session-level change sets.
  private static let sessionTrigger = 0.9

  /// An `updateSetting` mutation on the session level of the working
  /// directory in the `cwd` variable: the key path in the `keyPath`
  /// variable gets the value in the `value` variable.
  private static let sessionSetMutation = """
    mutation($id: ID!, $value: JSON!, $cwd: String) {
      updateSetting(input: {id: $id, value: $value, level: SESSION, cwd: $cwd}) { level }
    }
    """

  /// A `changes(after:)` subscription of the `settings` endpoint after the
  /// cursor in the `after` variable, for the working directory in the
  /// `cwd` variable.
  private static let settingsChangesSubscription = """
    subscription($after: String, $cwd: String) { changes(after: $after, cwd: $cwd) { cursor cwd keyPath } }
    """

  /// Two connections on one agent, a `userDevice` and an `external` one,
  /// each make a session and a `_sah/graphql/execute` call on it. The
  /// resolver gets a viewer with the id and the trust of the calling
  /// connection, the session that it owns and started, and both sessions
  /// as owned by a client.
  @Test
  func eachTunnelCallGetsTheViewerOfItsOwnConnection() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-viewers")

    let deviceResult = try await fixture.device.execute(
      endpoint: Self.folderProbeName, sessionId: fixture.deviceSession, query: Self.probeQuery)
    let externalResult = try await fixture.external.execute(
      endpoint: Self.folderProbeName, sessionId: fixture.externalSession, query: Self.probeQuery)

    let bothSessions: Set<String> = [
      fixture.deviceSession.rawValue, fixture.externalSession.rawValue,
    ]
    let deviceViewer = GraphQLViewer(
      clientId: fixture.device.routedConnection.id.rawValue, trust: .userDevice,
      ownedSessions: [fixture.deviceSession.rawValue], clientOwnedSessions: bothSessions,
      startedSessions: [fixture.deviceSession.rawValue], actor: LocalUser.current.actor)
    let externalViewer = GraphQLViewer(
      clientId: fixture.external.routedConnection.id.rawValue, trust: .external,
      ownedSessions: [fixture.externalSession.rawValue], clientOwnedSessions: bothSessions,
      startedSessions: [fixture.externalSession.rawValue],
      actor: GraphQLActor(
        id: "external/\(fixture.external.routedConnection.id.rawValue)",
        name: "External client \(fixture.external.routedConnection.id.rawValue)"))
    #expect(fixture.log.viewers.value == [deviceViewer, externalViewer])
    #expect(deviceResult == ProbeEndpoint.answer)
    #expect(externalResult == ProbeEndpoint.answer)
  }

  /// The viewer of a tunnel call carries the trust that the credential of
  /// its connection maps to (ACPA-5b, D120 b): a connection with a token of
  /// a device of the user gets a `userDevice` viewer, and a connection with
  /// another token gets an `external` viewer.
  @Test
  func theViewerOfATunnelCallCarriesTheTrustOfItsCredential() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "GraphQLTunnelTests-credential-cache"),
      userDeviceTokens: Set([TestBearerToken.userDevice]))
    let log = ProbeLog()
    await agent.registerHostTools([ProbeTool(log: log, holdsStreams: false)])
    let device = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.userDevice))
    let other = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    for harness in [device, other] {
      _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
      _ = try await harness.connection.newSession(
        AgentClientHarness.makeNewSessionRequest(
          cwd: makeResolvedDirectory(label: "GraphQLTunnelTests-credential")))
    }

    _ = try await device.execute(
      endpoint: Self.serverProbeName, sessionId: nil, query: Self.probeQuery)
    _ = try await other.execute(
      endpoint: Self.serverProbeName, sessionId: nil, query: Self.probeQuery)

    #expect(log.viewers.value.map { $0?.trust } == [.userDevice, .external])
  }

  /// A `userDevice` client claims an identity in the `_meta` of
  /// `initialize`, and an `external` client claims the same one. The
  /// resolver of a tunnel call gets the claim for the first and a server
  /// made `external/<id>` actor for the second.
  @Test
  func aTunnelCallReachesTheEndpointWithTheActorOfItsConnection() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "GraphQLTunnelTests-actor-cache"),
      userDeviceTokens: Set([TestBearerToken.userDevice]))
    let log = ProbeLog()
    await agent.registerHostTools([ProbeTool(log: log, holdsStreams: false)])
    let claimed = GraphQLActor(id: "icloud/ABC", name: "Pat Person", aliases: ["local/pat"])
    let plain = AgentClientHarness.makeInitializeRequest()
    let claiming = InitializeRequest(
      info: plain.info, protocolVersion: plain.protocolVersion, capabilities: plain.capabilities,
      meta: .object([
        GraphQLActor.initializeMetaKey: try claimed.metaValue(as: JSONValue.self)
      ]))
    let device = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.userDevice))
    let other = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    for harness in [device, other] {
      _ = try await harness.connection.initialize(claiming)
      _ = try await harness.connection.newSession(
        AgentClientHarness.makeNewSessionRequest(
          cwd: makeResolvedDirectory(label: "GraphQLTunnelTests-actor")))
    }

    _ = try await device.execute(
      endpoint: Self.serverProbeName, sessionId: nil, query: Self.probeQuery)
    _ = try await other.execute(
      endpoint: Self.serverProbeName, sessionId: nil, query: Self.probeQuery)

    let otherId = other.routedConnection.id.rawValue
    #expect(
      log.viewers.value.map { $0?.actor }
        == [claimed, GraphQLActor(id: "external/\(otherId)", name: "External client \(otherId)")])
  }

  /// A call that names an endpoint that the agent does not have gives a
  /// result with one error coded `UNKNOWN_ENDPOINT`, and no data.
  @Test
  func aCallToAnUnknownEndpointGivesTheUnknownEndpointCode() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-unknown")

    let result = try await fixture.device.execute(
      endpoint: Self.unknownEndpointName, sessionId: fixture.deviceSession, query: Self.probeQuery)

    #expect(result.errorCodes == ["UNKNOWN_ENDPOINT"])
    #expect(result.data == nil)
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A call of a connection that has no row in the connection table (it
  /// closed) has no known caller: the tunnel gives `UNKNOWN_CALLER`, and no
  /// endpoint runs (card `^xh0zmsz`). It is no longer read as `external`.
  @Test
  func aCallOfAConnectionWithNoRowGivesUnknownCaller() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-closed")

    let result = await fixture.device.agent.executeGraphQL(
      SAH.GraphQL.ExecuteRequest(
        endpoint: Self.folderProbeName, sessionId: fixture.deviceSession, query: Self.probeQuery),
      from: ConnectionId(rawValue: "GraphQLTunnelTests-closed-connection"))

    #expect(result.errorCodes == [GraphQLFieldDenial.unknownCallerCode])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// An `external` connection that names the session of another
  /// connection, in a folder that it cannot see, on a session-folder
  /// endpoint, gets `NOT_FOUND` (EXTRAS-9 rule 4). The resolver never
  /// runs.
  @Test
  func anExternalCallOnTheFolderOfAnotherConnectionGivesNotFound() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-folder")

    let result = try await fixture.external.execute(
      endpoint: Self.folderProbeName, sessionId: fixture.deviceSession, query: Self.probeQuery)

    #expect(result.errorCodes == ["NOT_FOUND"])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A `userDevice` connection sees each folder: its call on the session of
  /// another connection reaches the resolver (EXTRAS-9 rule 4).
  @Test
  func aUserDeviceCallOnTheFolderOfAnotherConnectionReachesTheResolver() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-device-folder")

    let result = try await fixture.device.execute(
      endpoint: Self.folderProbeName, sessionId: fixture.externalSession, query: Self.probeQuery)

    #expect(result == ProbeEndpoint.answer)
    #expect(
      fixture.log.viewers.value.map { $0?.clientId } == [
        fixture.device.routedConnection.id.rawValue
      ])
  }

  /// A call on a session-folder endpoint with no session gives
  /// `SESSION_REQUIRED`: the session selects the folder.
  @Test
  func aFolderCallWithNoSessionGivesTheSessionRequiredCode() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-no-session")

    let result = try await fixture.device.execute(
      endpoint: Self.folderProbeName, sessionId: nil, query: Self.probeQuery)

    #expect(result.errorCodes == ["SESSION_REQUIRED"])
    #expect(fixture.log.viewers.value.isEmpty)
  }

  /// A server endpoint needs no session: the server probe of the session
  /// tools, the `settings` endpoint, the `snapshots` endpoint and the
  /// `models` endpoint of the agent each answer a call with no session.
  @Test
  func theServerEndpointsAnswerACallWithNoSession() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-server")

    let probe = try await fixture.external.execute(
      endpoint: Self.serverProbeName, sessionId: nil, query: Self.probeQuery)
    let settings = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.cursorQuery)
    let snapshots = try await fixture.device.execute(
      endpoint: SnapshotsGraph.endpointName, sessionId: nil, query: Self.cursorQuery)
    let models = try await fixture.device.execute(
      endpoint: ModelsGraph.endpointName, sessionId: nil, query: Self.cursorQuery)

    #expect(probe == ProbeEndpoint.answer)
    #expect(fixture.log.viewers.value.map { $0?.trust } == [.external])
    for result in [settings, snapshots, models] {
      #expect(result.errors == nil)
      #expect(result.cursor != nil)
    }
  }

  /// `_sah/graphql/endpoints` lists the endpoints of the agent and of the
  /// top-level tools of its sessions, each name one time.
  @Test
  func theEndpointListNamesTheAgentAndTheSessionEndpoints() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-list")

    let response = try await fixture.device.connection.callExtensionMethod(
      SAH.GraphQL.Method.endpoints, SAH.GraphQL.EndpointsRequest(),
      returning: SAH.GraphQL.EndpointsResponse.self)

    let names = response.endpoints.map(\.name)
    #expect(Set(names).count == names.count)
    let expected: Set<String> = [
      SettingsGraph.endpointName, SnapshotsGraph.endpointName, ModelsGraph.endpointName,
      MarketplacesGraph.endpointName, Self.folderProbeName, Self.serverProbeName,
    ]
    #expect(expected.isSubset(of: Set(names)))
    let folderProbe = try #require(response.endpoints.first { $0.name == Self.folderProbeName })
    #expect(folderProbe.scope == .sessionFolder)
    #expect(folderProbe.schema == ProbeEndpoint.probeSchema)
  }

  /// The `initialize` response advertises the tunnel in `_meta.sah`, with
  /// the endpoints of the agent.
  @Test
  func initializeAdvertisesTheEndpointsOfTheTunnel() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let harness = await AgentClientHarness.makeRecording(agent: agent)

    let response = try await harness.connection.initialize(
      AgentClientHarness.makeInitializeRequest())

    let advertised = try #require(SAH.InitializeMeta.extract(from: response.meta))
    #expect(advertised.version == SAH.version)
    let names = Set(advertised.graphql.map(\.name))
    #expect(names.isSuperset(of: [SettingsGraph.endpointName, SnapshotsGraph.endpointName]))
  }

  /// `_sah/graphql/subscribe` sends each event of the stream of the
  /// endpoint in `_sah/graphql/next`, and `_sah/graphql/complete` at its
  /// end. The resolver gets the viewer of the calling connection.
  @Test
  func aSubscriptionSendsEachEventAndThenComplete() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-subscribe")
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-1")
    let recorder = try #require(fixture.external.graphQLNotifications)

    _ = try await fixture.external.subscribe(
      id: subscriptionId, endpoint: Self.folderProbeName, sessionId: fixture.externalSession,
      query: Self.probeQuery)
    let notifications = try await recorder.wait(for: "the end of the subscription") { recorded in
      recorded.contains(where: \.endsSubscription)
    }

    #expect(
      notifications == [
        .next(
          SAH.GraphQL.NextNotification(subscriptionId: subscriptionId, payload: ProbeEndpoint.event)
        ),
        .complete(SAH.GraphQL.CompleteNotification(subscriptionId: subscriptionId)),
      ])
    #expect(
      fixture.log.viewers.value.map { $0?.clientId } == [
        fixture.external.routedConnection.id.rawValue
      ])
  }

  /// A subscription on an unknown endpoint ends with one
  /// `_sah/graphql/error` coded `UNKNOWN_ENDPOINT`.
  @Test
  func aSubscriptionOnAnUnknownEndpointEndsWithTheUnknownEndpointCode() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-subscribe-unknown")
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-unknown")
    let recorder = try #require(fixture.device.graphQLNotifications)

    _ = try await fixture.device.subscribe(
      id: subscriptionId, endpoint: Self.unknownEndpointName, sessionId: fixture.deviceSession,
      query: Self.probeQuery)
    let notifications = try await recorder.wait(for: "the end of the subscription") { recorded in
      recorded.contains(where: \.endsSubscription)
    }

    let errors = notifications.compactMap { notification in
      if case .error(let error) = notification { error } else { nil }
    }
    #expect(notifications.count == 1)
    let error = try #require(errors.first)
    #expect(error.subscriptionId == subscriptionId)
    #expect(
      SAH.GraphQL.ExecutionResult(errors: error.payload).errorCodes == [
        "UNKNOWN_ENDPOINT"
      ])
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
      id: subscriptionId, endpoint: Self.folderProbeName, sessionId: fixture.deviceSession,
      query: Self.probeQuery)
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
    let externalRecorder = try #require(fixture.external.graphQLNotifications)

    _ = try await fixture.device.subscribe(
      id: subscriptionId, endpoint: Self.folderProbeName, sessionId: fixture.deviceSession,
      query: Self.probeQuery)
    _ = try await fixture.external.subscribe(
      id: subscriptionId, endpoint: Self.folderProbeName, sessionId: fixture.externalSession,
      query: Self.probeQuery)
    _ = try await deviceRecorder.wait(for: "the first device event") { !$0.isEmpty }
    _ = try await externalRecorder.wait(for: "the first external event") { !$0.isEmpty }
    try await fixture.device.connection.sendExtensionNotification(
      SAH.GraphQL.Method.unsubscribe,
      SAH.GraphQL.UnsubscribeNotification(subscriptionId: subscriptionId))
    _ = try await fixture.log.endedStreams.wait(for: "the end of the device stream") { $0 == 1 }
    await fixture.external.close()

    _ = try await fixture.log.endedStreams.wait(for: "the end of the external stream") { $0 == 2 }
    // The two subscribe calls run on two connections, so the endpoint can start the two
    // streams in either order: the test reads which viewers it saw, not their order.
    #expect(
      Set(fixture.log.viewers.value.map { $0?.clientId })
        == [
          fixture.device.routedConnection.id.rawValue,
          fixture.external.routedConnection.id.rawValue,
        ])
  }

  /// The close of a connection ends each subscription that it holds.
  @Test
  func theCloseOfAConnectionEndsItsSubscriptions() async throws {
    let fixture = try await TunnelFixture.make(
      label: "GraphQLTunnelTests-close", holdsStreams: true)
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-closed")
    let recorder = try #require(fixture.external.graphQLNotifications)

    _ = try await fixture.external.subscribe(
      id: subscriptionId, endpoint: Self.folderProbeName, sessionId: fixture.externalSession,
      query: Self.probeQuery)
    _ = try await recorder.wait(for: "the first event") { !$0.isEmpty }
    await fixture.external.close()

    _ = try await fixture.log.endedStreams.wait(for: "the end of the held stream") { $0 == 1 }
  }

  // MARK: - One agent, two connections, two folders (D88, D120)

  /// One agent serves two connections at the same time, each with a
  /// session in its own folder, over one `settings` endpoint (D88, D120,
  /// EXTRAS-9 rule 1): the `cursor` query of each connection, for the
  /// folder of its own session, gives the same cursor. The two connections
  /// are devices of the user, because an `external` connection reads no
  /// setting.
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
  /// `changes(after:)` for the folder of its own session, after its own
  /// cursor, and the `updateSetting` of the first device on the session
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
      id: subscriptionId, endpoint: SettingsGraph.endpointName, sessionId: second.session,
      query: Self.settingsChangesSubscription,
      variables: .object(["after": .string(after), "cwd": .string(second.folder.path)]))
    let mutation = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: fixture.deviceSession,
      query: Self.sessionSetMutation,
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

  /// An `external` connection cannot watch the settings: its subscription
  /// to `changes(after:)`, for the folder of its own session, ends at once,
  /// with the code `UNTRUSTED_CLIENT` and no change. The endpoint gives the
  /// refusal of the source as a GraphQL response with `errors`, thus the
  /// code comes in a `_sah/graphql/next` before the end, or in the
  /// `_sah/graphql/error` of the end.
  @Test
  func anExternalSettingsChangesSubscriptionEndsWithTheUntrustedClientCode() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-settings-external")
    let subscriptionId = SAH.GraphQL.SubscriptionId(rawValue: "subscription-settings-external")
    let recorder = try #require(fixture.external.graphQLNotifications)

    _ = try await fixture.external.subscribe(
      id: subscriptionId, endpoint: SettingsGraph.endpointName, sessionId: fixture.externalSession,
      query: Self.settingsChangesSubscription,
      variables: .object(["cwd": .string(fixture.externalFolder.path)]))
    let notifications = try await recorder.wait(for: "the end of the subscription") { recorded in
      recorded.contains(where: \.endsSubscription)
    }

    let codes = notifications.flatMap { notification -> [String] in
      switch notification {
      case .next(let next): next.payload.errorCodes
      case .error(let error): SAH.GraphQL.ExecutionResult(errors: error.payload).errorCodes
      case .complete: []
      }
    }
    #expect(Self.triggerChange(in: notifications) == nil)
    #expect(codes == [SettingsGraphError.untrustedClient.code])
  }

  /// The `snapshots` endpoint is one endpoint of the agent as well (D88,
  /// EXTRAS-9 rule 1): the `cursor` query of each of two connections, on
  /// the session of each in its own folder, gives the same cursor. The two
  /// connections are devices of the user, because the marks of the endpoint
  /// do not let an `external` connection read the `cursor`.
  @Test
  func twoConnectionsInTwoFoldersReadOneSnapshotsCursor() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-snapshots-cursor")
    let second = try await fixture.secondDevice(label: "GraphQLTunnelTests-snapshots-cursor")

    let device = try await fixture.device.execute(
      endpoint: SnapshotsGraph.endpointName, sessionId: fixture.deviceSession,
      query: Self.cursorQuery)
    let other = try await second.harness.execute(
      endpoint: SnapshotsGraph.endpointName, sessionId: second.session, query: Self.cursorQuery)

    #expect(device.errors == nil)
    #expect(other.errors == nil)
    let deviceCursor = try #require(device.cursor)
    #expect(other.cursor == deviceCursor)
  }

  /// The `snapshots` endpoint marks its `cursor` (Multitool 3192c6e2), and a
  /// mark lets each viewer select its field: the user removed the external
  /// client (2026-12-08, Extras `GraphQLFieldMark`). So the gate lets an
  /// `external` connection read the `cursor`.
  @Test
  func anExternalConnectionReadsTheSnapshotsCursor() async throws {
    let fixture = try await TunnelFixture.make(label: "GraphQLTunnelTests-snapshots-external")

    let external = try await fixture.external.execute(
      endpoint: SnapshotsGraph.endpointName, sessionId: fixture.externalSession,
      query: Self.cursorQuery)

    #expect(external.errorCodes.isEmpty, "\(external.errorCodes)")
  }

  // MARK: - Helpers

  /// ``triggerKeyPath`` as the JSON value of a variable or of a field.
  private static var triggerKeyPathValue: JSONValue {
    .array(triggerKeyPath.map(JSONValue.string))
  }

  /// Reads the cursor of the `settings` endpoint over the wire of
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
      endpoint: SettingsGraph.endpointName, sessionId: sessionId, query: settingsCursorQuery,
      variables: .object(["cwd": .string(folder.path)]))
    #expect(result.errors == nil)
    return try #require(result.cursor)
  }

  /// The first `changes` object of the `_sah/graphql/next` notifications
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
        return jsonObject(of: jsonObject(of: next.payload.data)?["changes"])
      }
      .first { $0["keyPath"] == triggerKeyPathValue }
  }
}

/// One agent with two bound connections, each with one session in its own
/// folder: a `userDevice` connection and an `external` one. A host tool
/// gives each session the two probe endpoints.
private struct TunnelFixture {
  /// The `userDevice` connection.
  let device: AgentClientHarness

  /// The `external` connection.
  let external: AgentClientHarness

  /// The session that ``device`` started.
  let deviceSession: SessionId

  /// The session that ``external`` started.
  let externalSession: SessionId

  /// The working directory of ``deviceSession``.
  let deviceFolder: URL

  /// The working directory of ``externalSession``: a different folder
  /// from ``deviceFolder``.
  let externalFolder: URL

  /// The record of the probe endpoints.
  let log: ProbeLog

  /// Makes the agent, registers the probe tool, binds the two
  /// connections, and opens one session on each.
  ///
  /// - Parameters:
  ///   - label: The prefix of the names of the session folders.
  ///   - holdsStreams: Whether the subscription stream of each probe stays
  ///     open after its first event.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent start or the wire throws.
  static func make(label: String, holdsStreams: Bool = false) async throws -> TunnelFixture {
    let agent = try await AgentClientHarness.makeAgent()
    let log = ProbeLog()
    await agent.registerHostTools([ProbeTool(log: log, holdsStreams: holdsStreams)])
    let device = await AgentClientHarness.makeRecording(agent: agent)
    let external = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    let deviceFolder = makeResolvedDirectory(label: "\(label)-device")
    let externalFolder = makeResolvedDirectory(label: "\(label)-external")
    let deviceSession = try await openSession(on: device, in: deviceFolder)
    let externalSession = try await openSession(on: external, in: externalFolder)
    return TunnelFixture(
      device: device, external: external, deviceSession: deviceSession,
      externalSession: externalSession,
      deviceFolder: deviceFolder, externalFolder: externalFolder, log: log)
  }

  /// Binds a second `userDevice` connection to the agent of ``device``,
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

/// The record of the probe endpoints: the viewer of each call, in order, and
/// the count of subscription streams that ended.
private final class ProbeLog: Sendable {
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

  /// The SDL of the probe schema.
  static let probeSchema = "type Query { probe: String }"

  /// The JSON text of the answer of each execute.
  static let answerText = #"{"data":{"probe":"ok"}}"#

  /// The JSON text of the one event of each subscription.
  static let eventText = #"{"data":{"probe":"event"}}"#

  /// The answer of each execute, as the tunnel gives it.
  static let answer = SAH.GraphQL.ExecutionResult(data: .object(["probe": .string("ok")]))

  /// The one event of each subscription, as the tunnel gives it.
  static let event = SAH.GraphQL.ExecutionResult(data: .object(["probe": .string("event")]))

  /// The name of the endpoint.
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

  /// Records the viewer, and gives a stream of one ``eventText``. The
  /// stream ends after the event unless ``holdsStreams``; its end counts
  /// in ``ProbeLog/endedStreams``.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    log.viewers.update { $0.append(viewer) }
    let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
    let log = log
    continuation.onTermination = { _ in log.endedStreams.update { $0 += 1 } }
    continuation.yield(Self.eventText)
    if !holdsStreams {
      continuation.finish()
    }
    return stream
  }
}

/// A host tool that gives the two probe endpoints, as a top-level tool of
/// each session.
private struct ProbeTool: GraphQLEndpointTool {
  /// The wire arguments; the tool reads nothing from them.
  @Generable
  struct Arguments {}

  let name = "graphql_probe"

  let description = "a host tool that gives the GraphQL probe endpoints"

  /// The session-folder probe and the server probe.
  let graphQLEndpoints: [any GraphQLEndpoint]

  /// Makes the tool over one log.
  ///
  /// - Parameters:
  ///   - log: Where the probes record each call.
  ///   - holdsStreams: Whether each subscription stream stays open.
  init(log: ProbeLog, holdsStreams: Bool) {
    graphQLEndpoints = [
      ProbeEndpoint(
        name: GraphQLTunnelTests.folderProbeName, scope: .sessionFolder, log: log,
        holdsStreams: holdsStreams),
      ProbeEndpoint(
        name: GraphQLTunnelTests.serverProbeName, scope: .server, log: log,
        holdsStreams: holdsStreams),
    ]
  }

  /// The model never calls the probe tool.
  func call(arguments _: Arguments) async throws -> String {
    ""
  }
}
