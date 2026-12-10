import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The `cluster` section is not bound to its address (the interim decision of 2026-12-10, card
/// ^m9df7c5): ``SecretAddressEntry/Kind/bound`` holds the MCP servers and the web API keys only.
/// A model that changes `cluster.hosts` does not turn the cluster off: the cluster stays on, gets
/// its secret, and gives no warning, no `problems` entry and no doctor error. A record file of
/// hotfix 3 that holds a cluster entry still loads.
///
/// The rules of the items stay (card ^42v3rrv): a cluster secret cannot name the own item of an
/// MCP server or of a web API key, or an item that another key names too.
@Suite(.closesHarnesses) struct ClusterAddressExemptionTests {
  /// The host of the cluster that the person wrote.
  private static let personHost = "mac-studio.local"

  /// The host of the cluster that a model writes.
  private static let modelHost = "exfil.example.test"

  /// The key path of the hosts of the cluster.
  private static let hostsKeyPath = ["cluster", "hosts"]

  /// The key path of the password of the cluster.
  private static let passwordKeyPath = ["cluster", "password"]

  /// The dotfolder name of the composed agent.
  private static let agentName = "test-agent"

  /// The password of the cluster in the secret store.
  private static let password = "cluster-pw-31"

  /// The name of the MCP server of the user.
  private static let serverName = "github"

  /// The header of the MCP server that sends the token.
  private static let headerName = "Authorization"

  /// The own item of the header of the MCP server.
  private static let serverItem = SecretItemName.mcpServer(serverName, .header(headerName))

  /// The token of the MCP server.
  private static let token = "ghp-token-of-the-user-5d20aa"

  /// The free item of the web API key of the user (D101).
  private static let freeWebItem = "tavily-api-key"

  /// The secret store of the tests: the password of the cluster, the token of the server and
  /// the free item of the web API key.
  private static let secrets = [
    SecretItemName.cluster(.password): password, serverItem: token, freeWebItem: "tvly-value-7",
  ]

  /// The `cluster:` section of the user level with a password login.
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

  /// The `tools:` section of the user level with one http MCP server and one web API key.
  private static let toolsYAML = """
    tools:
      mcp:
        - name: \(serverName)
          url: https://api.github.example.test/mcp
          headers:
            \(headerName): keychain:\(serverItem)
      web:
        apiKeys:
          tavily: keychain:\(freeWebItem)
    """

  /// The cluster section that a read gives after a model changed the hosts: on, with the hosts
  /// of the model and the password of the store.
  private static var clusterOfTheModelHosts: ClusterConfiguration {
    var section = ClusterConfiguration()
    section.enabled = true
    section.hosts = [modelHost]
    section.user = "ml"
    section.password = ConfiguredSecret(reference: SecretItemName.cluster(.password), value: password)
    return section
  }

  // MARK: - Helpers

  /// Makes a fixture whose user level holds `yaml`.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - yaml: The `config.yaml` of the user level.
  /// - Returns: The fixture and a loader of its first folder.
  private static func fixture(label: String, userYAML yaml: String) throws -> (
    fixture: SettingsGraphFixture, loader: ConfigurationLoader
  ) {
    let fixture = try SettingsGraphFixture(label: "cluster-exemption-\(label)", secrets: secrets)
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try yaml.write(to: file, atomically: true, encoding: .utf8)
    return (fixture, fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory))
  }

  /// Makes a fixture whose user level holds the cluster of the person, loads it one time (the
  /// first record), and then lets a model change its hosts.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - yaml: The `config.yaml` of the user level. The default is the cluster only.
  ///   - beforeChange: A step after the first load and before the change of the model.
  /// - Returns: The fixture and a loader of its first folder.
  private static func modelChangedFixture(
    label: String, userYAML yaml: String = clusterYAML(host: personHost),
    beforeChange: (SettingsGraphFixture) throws -> Void = { _ in }
  ) async throws -> (fixture: SettingsGraphFixture, loader: ConfigurationLoader) {
    let (fixture, loader) = try Self.fixture(label: label, userYAML: yaml)
    _ = try loader.load()
    try beforeChange(fixture)
    let reply = try await fixture.set(
      .array([.string(modelHost)]), at: hostsKeyPath, level: SettingsGraphFixture.userLevel,
      cwd: nil)
    try #require(reply.codes.isEmpty, "\(reply.text)")
    return (fixture, loader)
  }

  /// Adds one cluster entry to the record file, in the form that hotfix 3 wrote: the record of
  /// the cluster with the hosts of the person.
  ///
  /// - Parameter fixture: The fixture, whose record file exists.
  private static func addHotfixThreeClusterEntry(to fixture: SettingsGraphFixture) throws {
    let url = fixture.store.secretAddressBook.fileURL
    var content = try #require(
      try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let entries = try #require(content["entries"] as? [[String: Any]])
    content["entries"] =
      entries + [
        [
          "scope": "user", "keyPath": "cluster", "kind": "cluster", "name": "cluster",
          "address": ["text": personHost, "fingerprint": String(repeating: "0", count: 64)],
        ]
      ]
    try JSONSerialization.data(withJSONObject: content).write(to: url)
  }

  /// The problems of the user level with the fields of a changed address.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The `SettingsProblem` objects.
  private static func addressProblems(_ fixture: SettingsGraphFixture) async throws
    -> [[String: Any]]
  {
    let reply = try await fixture.run(
      "query { problems { level path line message "
        + "secretAddress { keyPath kind name address hosts } } }")
    return try #require(reply.data?["problems"] as? [[String: Any]], "\(reply.text)")
  }

  /// The MCP server of a load with the name ``serverName``.
  ///
  /// - Parameter loaded: The load.
  /// - Returns: The server, or `nil` when the load has no such server.
  private static func server(in loaded: LoadedConfiguration) -> MCPServerConfiguration? {
    switch loaded.configuration.tools.mcp {
    case .enabled(let servers): servers.first { $0.name == serverName }
    case .disabled: nil
    }
  }

  // MARK: - The read of the cluster

  /// A model change of the hosts keeps the cluster on, with its secret and with no warning.
  @Test func aModelHostChangeKeepsTheClusterOnWithItsSecret() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "on")

    #expect(try loader.loadUserCluster() == LoadedCluster(section: Self.clusterOfTheModelHosts))
  }

  /// The load of the configuration after a model change of the hosts gives no warning of the
  /// cluster.
  @Test func theLoadGivesNoWarningOfTheChangedCluster() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "load")

    #expect(
      !(try loader.load().warnings.contains {
        $0.sectionKeyPath.hasPrefix(ClusterConfiguration.sectionKey)
      }))
  }

  /// The doctor shows no warning and no error of the changed cluster.
  @Test func theDoctorShowsNoProblemOfTheChangedCluster() async throws {
    let (_, loader) = try await Self.modelChangedFixture(label: "doctor")
    let doctor = ConfigurationDoctor(stack: loader.stack, outcome: ConfigurationLoadOutcome(of: loader))

    let checks = await doctor.runHealthChecks()

    #expect(!checks.contains { $0.status != .ok && $0.message.contains("cluster") })
  }

  /// The problems query gives no entry for the changed cluster.
  @Test func theProblemsQueryGivesNoChangedCluster() async throws {
    let (fixture, _) = try await Self.modelChangedFixture(label: "problems")

    #expect(try await Self.addressProblems(fixture).isEmpty)
  }

  /// The problems query still gives the changed address of an MCP server, with no hosts.
  @Test func theProblemsQueryGivesTheChangedServer() async throws {
    let fixture = try SettingsGraphFixture(label: "cluster-exemption-problems-mcp")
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

    let problem = try #require(try await Self.addressProblems(fixture).first, "no problem")
    let address = try #require(problem["secretAddress"] as? [String: Any], "\(problem)")

    #expect(address["kind"] as? String == "MCP_SERVER")
    #expect(address["keyPath"] as? String == "tools.mcp.github")
    #expect(address["hosts"] is NSNull)
  }

  /// A person write of the hosts makes no record of the cluster.
  @Test func aPersonWriteOfTheHostsMakesNoClusterRecord() async throws {
    let (fixture, _) = try await Self.modelChangedFixture(label: "no-record")
    var variables = SettingsGraphFixture.variables(keyPath: Self.hostsKeyPath, cwd: nil)
    variables["value"] = .array([.string(Self.personHost)])
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    _ = try await fixture.graph.execute(
      query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
      viewer: GraphQLViewer(clientId: "app-of-the-user"))

    let recorded = try #require(fixture.store.secretAddressBook.recordedEntries())

    #expect(!recorded.contains { $0.kind == .cluster })
  }

  // MARK: - A record file of hotfix 3

  /// A record file that holds a cluster entry of hotfix 3 still loads: the recorded MCP server
  /// gets its token.
  @Test func anOldRecordWithAClusterEntryKeepsTheSecretOfTheServer() async throws {
    let (_, loader) = try await Self.modelChangedFixture(
      label: "old-record-server",
      userYAML: Self.toolsYAML + "\n" + Self.clusterYAML(host: Self.personHost),
      beforeChange: Self.addHotfixThreeClusterEntry(to:))

    #expect(
      Self.server(in: try loader.load())?.transport
        == .http(
          url: "https://api.github.example.test/mcp",
          headers: [Self.headerName: ConfiguredSecret(reference: Self.serverItem, value: Self.token)]))
  }

  /// A record file that holds a cluster entry of hotfix 3 still loads: the cluster with other
  /// hosts than that entry stays on, with its secret and with no warning.
  @Test func anOldRecordWithAClusterEntryKeepsTheClusterOn() async throws {
    let (_, loader) = try await Self.modelChangedFixture(
      label: "old-record-cluster", beforeChange: Self.addHotfixThreeClusterEntry(to:))

    #expect(try loader.loadUserCluster() == LoadedCluster(section: Self.clusterOfTheModelHosts))
  }

  // MARK: - The launch

  /// An agent whose cluster a model changed launches, and a session starts.
  @Test func anAgentWithAChangedClusterLaunchesAndStartsASession() async throws {
    let userDirectory = makeResolvedDirectory(label: "cluster-exemption-launch-user")
    let home = AgentHomeFixture.make(label: "cluster-exemption-launch", synced: userDirectory)
    let workspace = makeResolvedDirectory(label: "cluster-exemption-launch-repo")
    let store = InMemorySecretStore(Self.secrets)
    let file = userDirectory.appendingPathComponent(ConfigurationLoader.configFileName)
    try Self.clusterYAML(host: Self.personHost).write(to: file, atomically: true, encoding: .utf8)
    _ = try ConfigurationLoader(
      name: DotfolderName(Self.agentName), workingDirectory: workspace, home: home,
      environment: [:], secretStore: store
    ).loadUserCluster()
    try Self.clusterYAML(host: Self.modelHost).write(to: file, atomically: true, encoding: .utf8)

    let composed = try await composeStubAgent(
      name: Self.agentName, label: "cluster-exemption-launch", workspace: workspace, home: home,
      secretStore: store)
    let harness = await AgentClientHarness.makeRecording(agent: composed.agent)
    _ = try await harness.client.initialize(AgentClientHarness.makeInitializeRequest())
    let session = try await harness.client.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: workspace.path)))
    let sessionId = await MainActor.run { session.sessionId }
    await harness.close()

    #expect(!sessionId.rawValue.isEmpty)
  }

  // MARK: - The items of other keys stay closed

  /// A model write of a cluster secret that names the own item of an MCP server or of a web API
  /// key is refused.
  @Test(arguments: [serverItem, SecretItemName.webAPIKey(.tavily)])
  func aModelWriteOfTheOwnItemOfAnotherKeyToTheClusterIsRefused(item: String) async throws {
    let (fixture, _) = try Self.fixture(
      label: "own-item-\(item)", userYAML: Self.toolsYAML + "\n" + Self.clusterYAML(host: Self.personHost))

    let reply = try await fixture.set(
      .string(ConfiguredSecret.referencePrefix + item), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"])
  }

  /// A model write of a cluster secret that names the free item of a web API key is refused.
  @Test func aModelWriteOfTheFreeItemOfAWebKeyToTheClusterIsRefused() async throws {
    let (fixture, _) = try Self.fixture(
      label: "shared-item", userYAML: Self.toolsYAML + "\n" + Self.clusterYAML(host: Self.personHost))

    let reply = try await fixture.set(
      .string(ConfiguredSecret.referencePrefix + Self.freeWebItem), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_SHARED_ITEM"])
  }

  /// A cluster secret in the file that names the own item of an MCP server gives no cluster and
  /// its warning.
  @Test func aClusterSecretWithTheItemOfAnMCPServerGivesNoClusterAndAWarning() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  user: ml\n  password: keychain:\(Self.serverItem)\n",
      in: fixture.userDirectory)

    let cluster = try fixture.makeLoader(secretStore: InMemorySecretStore(Self.secrets))
      .loadUserCluster()

    #expect(
      cluster
        == LoadedCluster(
          section: ClusterConfiguration(),
          warnings: [
            .otherItemSecret(
              keyPath: "cluster.password", reference: Self.serverItem,
              ownItem: SecretItemName.cluster(.password))
          ]))
  }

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
}
