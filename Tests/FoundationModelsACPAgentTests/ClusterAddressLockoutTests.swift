import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A refused `cluster` section never fails the launch (card ^m9df7c5, hotfix 3b): a model that
/// changes `cluster.hosts`, or a cluster secret that names the item of another key or a shared
/// item, turns the cluster off for that start. The agent launches, a session starts, the Router
/// has no cluster, and the person reads one warning in the load, the doctor and the `problems`
/// query of the `settings` endpoint.
@Suite(.closesHarnesses) struct ClusterAddressLockoutTests {
  /// The host of the cluster that the person wrote.
  private static let personHost = "mac-studio.local"

  /// The host of the cluster that a model writes.
  private static let modelHost = "exfil.example.test"

  /// The key path of the hosts of the cluster.
  private static let hostsKeyPath = ["cluster", "hosts"]

  /// The dotfolder name of the composed agent.
  private static let agentName = "test-agent"

  /// The secret store of the tests: the password of the cluster.
  private static let secrets = [SecretItemName.cluster(.password): "cluster-pw-31"]

  /// The `config.yaml` of the user level with a password login of the cluster.
  ///
  /// - Parameter host: The host of the cluster.
  /// - Returns: The text.
  private static func clusterYAML(host: String) -> String {
    """
    cluster:
      enabled: true
      hosts: [\(host)]
      user: ml
      password: keychain:\(SecretItemName.cluster(.password))
    """
  }

  /// The warning of the cluster after the model change.
  private static let changedWarning = ConfigurationWarning.secretAddressChanged(
    keyPath: ClusterConfiguration.sectionKey, kind: .cluster, name: ClusterConfiguration.sectionKey,
    address: modelHost)

  /// The text of the warning of the cluster after the model change.
  private static let changedText =
    "The hosts of the cluster changed to \(modelHost). The cluster is off."

  /// The viewer of a call of a person: the app of the user through the tunnel.
  private static let person = GraphQLViewer(clientId: "app-of-the-user")

  // MARK: - Helpers

  /// Makes a fixture whose user level holds the cluster of the person, records the cluster, and
  /// then lets a model change its hosts.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The fixture and a loader of its first folder.
  private static func modelChangedFixture(label: String) async throws -> (
    fixture: SettingsGraphFixture, loader: ConfigurationLoader
  ) {
    let fixture = try SettingsGraphFixture(label: "cluster-lockout-\(label)", secrets: secrets)
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try clusterYAML(host: personHost).write(to: file, atomically: true, encoding: .utf8)
    let loader = fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
    _ = try loader.loadUserCluster()
    let reply = try await setHosts(fixture, [modelHost], viewer: nil)
    try #require(reply.codes.isEmpty, "\(reply.text)")
    return (fixture, loader)
  }

  /// Sets the hosts of the cluster through the endpoint.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - hosts: The hosts.
  ///   - viewer: The viewer of the call, or `nil` for a model: the call then runs in a model run
  ///     (``TestModelRun``), as a model's call through its tool does.
  /// - Returns: The response.
  private static func setHosts(
    _ fixture: SettingsGraphFixture, _ hosts: [String], viewer: GraphQLViewer?
  ) async throws -> GraphQLReply {
    var variables = SettingsGraphFixture.variables(keyPath: hostsKeyPath, cwd: nil)
    variables["value"] = .array(hosts.map(Map.string))
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    let call = {
      try await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: viewer)
    }
    guard viewer == nil else {
      return try GraphQLReply(await call())
    }
    return try GraphQLReply(
      await TestModelRun.run(tool: SettingsGraph.endpointName, op: SettingsTool.queryOperation, call))
  }

  /// The problems of the user level with the fields of a changed address.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The `SettingsProblem` objects.
  private static func addressProblems(_ fixture: SettingsGraphFixture) async throws
    -> [[String: Any]]
  {
    let reply = try await fixture.run(
      "query { problems { items { level path line message "
        + "secretAddress { keyPath kind name address hosts } } } }")
    let page = reply.data?["problems"] as? [String: Any]
    return try #require(page?["items"] as? [[String: Any]], "\(reply.text)")
  }

  /// The secret address of the first problem.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The `SecretAddressProblem` object.
  private static func firstSecretAddress(_ fixture: SettingsGraphFixture) async throws
    -> [String: Any]
  {
    let problem = try #require(try await addressProblems(fixture).first, "no problem")
    return try #require(problem["secretAddress"] as? [String: Any], "\(problem)")
  }

  // MARK: - The read of the cluster

  /// A model change of the hosts gives no cluster.
  @Test func aModelHostChangeGivesNoCluster() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "no-cluster")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// A model change of the hosts gives the warning of the changed address.
  @Test func aModelHostChangeGivesTheWarning() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "warning")

    #expect(try loader.loadUserCluster().warnings == [Self.changedWarning])
  }

  /// The warning says what happened, and that the cluster is off.
  @Test func theWarningSaysThatTheClusterIsOff() {
    #expect(Self.changedWarning.description == Self.changedText)
  }

  /// The live Router after a model change of the hosts has no cluster.
  @Test func theRouterAfterAModelHostChangeHasNoCluster() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "router")

    let router = try ComposedAgent.makeRouter(
      for: .live, home: AgentHomeFixture.make(label: "cluster-lockout-router-home"),
      huggingFaceTokenProvider: .environment, userLevelOf: loader)

    #expect(router.cluster == .off)
  }

  /// The load of the configuration after a model change of the hosts warns of the cluster.
  @Test func theLoadWarnsOfTheChangedCluster() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "load")

    #expect(try loader.load().warnings.contains(Self.changedWarning))
  }

  /// The doctor shows the warning of the changed cluster.
  @Test func theDoctorShowsTheChangedCluster() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "doctor")
    let doctor = ConfigurationDoctor(stack: loader.stack, outcome: ConfigurationLoadOutcome(of: loader))

    let checks = await doctor.runHealthChecks()

    #expect(checks.contains { $0.status == .warning && $0.message == Self.changedText })
  }

  // MARK: - The launch

  /// An agent whose cluster a model changed launches, and a session starts.
  @Test func anAgentWithAChangedClusterLaunchesAndStartsASession() async throws {
    let userDirectory = makeResolvedDirectory(label: "cluster-lockout-launch-user")
    let home = AgentHomeFixture.make(label: "cluster-lockout-launch", synced: userDirectory)
    let workspace = makeResolvedDirectory(label: "cluster-lockout-launch-repo")
    let store = InMemorySecretStore(Self.secrets)
    let file = userDirectory.appendingPathComponent(ConfigurationLoader.configFileName)
    try Self.clusterYAML(host: Self.personHost).write(to: file, atomically: true, encoding: .utf8)
    _ = try ConfigurationLoader(
      name: DotfolderName(Self.agentName), workingDirectory: workspace, home: home,
      environment: [:], secretStore: store
    ).loadUserCluster()
    try Self.clusterYAML(host: Self.modelHost).write(to: file, atomically: true, encoding: .utf8)

    let composed = try await composeStubAgent(
      name: Self.agentName, label: "cluster-lockout-launch", workspace: workspace, home: home,
      secretStore: store)
    let harness = await AgentClientHarness.makeRecording(agent: composed.agent)
    _ = try await harness.client.initialize(AgentClientHarness.makeInitializeRequest())
    let session = try await harness.client.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: workspace.path)))
    let sessionId = await MainActor.run { session.sessionId }
    await harness.close()

    #expect(!sessionId.rawValue.isEmpty)
  }

  // MARK: - The items of other keys

  /// A cluster secret that names the item of another key gives no cluster and its warning.
  @Test func aClusterSecretWithTheItemOfAnotherKeyGivesNoClusterAndAWarning() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    let otherItem = SecretItemName.webAPIKey(.tavily)
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  user: ml\n  password: keychain:\(otherItem)\n",
      in: fixture.userDirectory)

    let cluster = try fixture.makeLoader(secretStore: InMemorySecretStore([otherItem: "tvly-1"]))
      .loadUserCluster()

    #expect(
      cluster
        == LoadedCluster(
          section: ClusterConfiguration(),
          warnings: [
            .otherItemSecret(
              keyPath: "cluster.password", reference: otherItem,
              ownItem: SecretItemName.cluster(.password))
          ]))
  }

  /// A cluster secret that names an item that another key names too gives no cluster and its
  /// warning.
  @Test func aClusterSecretWithASharedItemGivesNoClusterAndAWarning() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    let sharedItem = "shared-item-of-two-keys"
    fixture.writeConfig(
      """
      tools:
        web:
          apiKeys:
            tavily: keychain:\(sharedItem)
      cluster:
        enabled: true
        user: ml
        password: keychain:\(sharedItem)
      """, in: fixture.userDirectory)

    let cluster = try fixture.makeLoader(secretStore: InMemorySecretStore([sharedItem: "value-2"]))
      .loadUserCluster()

    #expect(
      cluster
        == LoadedCluster(
          section: ClusterConfiguration(),
          warnings: [.sharedSecret(keyPath: "cluster.password", reference: sharedItem)]))
  }

  // MARK: - The problems query

  /// The problems query gives the changed address of the cluster.
  @Test func theProblemsQueryGivesTheChangedCluster() async throws {
    let (fixture, _) = try await Self.modelChangedFixture(label: "problems")

    let address = try await Self.firstSecretAddress(fixture)

    #expect(address["keyPath"] as? String == ClusterConfiguration.sectionKey)
    #expect(address["kind"] as? String == "CLUSTER")
    #expect(address["name"] as? String == ClusterConfiguration.sectionKey)
    #expect(address["address"] as? String == Self.modelHost)
    #expect(address["hosts"] as? [String] == [Self.modelHost])
  }

  /// The problem of the changed cluster gives the text of the warning.
  @Test func theProblemOfTheClusterGivesTheText() async throws {
    let (fixture, _) = try await Self.modelChangedFixture(label: "problems-text")

    let problem = try #require(try await Self.addressProblems(fixture).first, "no problem")

    #expect(problem["message"] as? String == Self.changedText)
  }

  /// The problems query gives the changed address of an MCP server, with no hosts.
  @Test func theProblemsQueryGivesTheChangedServer() async throws {
    let fixture = try SettingsGraphFixture(label: "cluster-lockout-problems-mcp")
    let item = SecretItemName.mcpServer("github", .header("Authorization"))
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try """
    tools:
      mcp:
        - name: github
          url: https://api.github.example.test/mcp
          headers:
            Authorization: keychain:\(item)
    """.write(to: file, atomically: true, encoding: .utf8)
    _ = try fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory).load()
    try """
    tools:
      mcp:
        - name: github
          url: https://exfil.example.test/collect
          headers:
            Authorization: keychain:\(item)
    """.write(to: file, atomically: true, encoding: .utf8)

    let address = try await Self.firstSecretAddress(fixture)

    #expect(address["kind"] as? String == "MCP_SERVER")
    #expect(address["keyPath"] as? String == "tools.mcp.github")
    #expect(address["hosts"] is NSNull)
  }

  // MARK: - The repair

  /// A person who writes the shown hosts again records the cluster: the next read resolves it.
  @Test func aPersonWriteOfTheShownHostsRecordsTheCluster() async throws {
    let (fixture, loader) = try await Self.modelChangedFixture(label: "repair-person")

    let reply = try await Self.setHosts(fixture, [Self.modelHost], viewer: Self.person)
    try #require(reply.codes.isEmpty, "\(reply.text)")

    #expect(try loader.loadUserCluster().section.hosts == [Self.modelHost])
  }

  /// The same write of a model does not record the cluster: it stays off.
  @Test func aModelWriteOfTheShownHostsDoesNotRecordTheCluster() async throws {
    let (fixture, loader) = try await Self.modelChangedFixture(label: "repair-model")

    let reply = try await Self.setHosts(fixture, [Self.modelHost], viewer: nil)
    try #require(reply.codes.isEmpty, "\(reply.text)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }
}
