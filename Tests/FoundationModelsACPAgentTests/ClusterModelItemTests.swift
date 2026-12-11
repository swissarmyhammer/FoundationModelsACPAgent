import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A model can give a cluster secret only its own Keychain item (card ^m9df7c5, lane X).
///
/// A web API key or an MCP server can have a free item name (D101). A model that clears that
/// entry, names the free item in a cluster secret and changes `cluster.hosts` would send that
/// secret to the new host. The address record turns the cluster off at the next load, and the
/// write of the model is refused too: a cluster secret of a write that is not a person's names
/// only the own item `cluster-<key>`. A person keeps free names (D101).
///
/// These tests come from `ClusterModelItemTests` of the app line. The tests of the
/// exemption of the cluster hosts are not here: this line keeps the hosts bound.
@Suite(.closesHarnesses) struct ClusterModelItemTests {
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

  /// Makes a fixture whose user level holds `yaml`.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - yaml: The `config.yaml` of the user level.
  /// - Returns: The fixture and a loader of its first folder.
  private static func fixture(label: String, userYAML yaml: String) throws -> (
    fixture: SettingsGraphFixture, loader: ConfigurationLoader
  ) {
    let fixture = try SettingsGraphFixture(label: "cluster-model-item-\(label)", secrets: secrets)
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try yaml.write(to: file, atomically: true, encoding: .utf8)
    return (fixture, fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory))
  }

  // MARK: - The items of other keys stay closed

  /// A model write of a cluster secret that names the own item of an MCP server or of a web API
  /// key is refused.
  @Test(arguments: [serverItem, SecretItemName.webAPIKey(.tavily)])
  func aModelWriteOfTheOwnItemOfAnotherKeyToTheClusterIsRefused(item: String) async throws {
    let (fixture, _) = try Self.fixture(
      label: "own-item-\(item)", userYAML: Self.toolsYAML + "\n" + Self.clusterYAML(host: Self.personHost))

    let reply = try await fixture.setAsModel(
      .string(ConfiguredSecret.referencePrefix + item), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"])
  }

  /// A model write of a cluster secret that names the free item of a web API key is refused:
  /// a model can name only the own item of the cluster.
  @Test func aModelWriteOfTheFreeItemOfAWebKeyToTheClusterIsRefused() async throws {
    let (fixture, _) = try Self.fixture(
      label: "shared-item", userYAML: Self.toolsYAML + "\n" + Self.clusterYAML(host: Self.personHost))

    let reply = try await fixture.setAsModel(
      .string(ConfiguredSecret.referencePrefix + Self.freeWebItem), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"])
  }

  /// A person write of a cluster secret that names an item that another key names is still
  /// refused as a shared item.
  @Test func aPersonWriteOfTheFreeItemOfAWebKeyToTheClusterIsRefusedAsShared() async throws {
    let (fixture, _) = try Self.fixture(
      label: "shared-item-person",
      userYAML: Self.toolsYAML + "\n" + Self.clusterYAML(host: Self.personHost))

    let reply = try await Self.personSet(
      fixture, .string(ConfiguredSecret.referencePrefix + Self.freeWebItem), at: Self.passwordKeyPath)

    #expect(reply.codes == ["SECRET_SHARED_ITEM"])
  }

  // MARK: - A model names only the own item of the cluster

  /// An item that a model frees first and then names in the cluster password: the free item of
  /// a web API key, or of the env of an MCP server.
  enum FreedItem: CaseIterable, Sendable, CustomTestStringConvertible {
    /// The free item of the web API key `tavily`.
    case webKey

    /// The free item of the env of the stdio MCP server `tracker`.
    case mcpServer

    /// The name of the free item.
    var item: String {
      switch self {
      case .webKey: ClusterModelItemTests.freeWebItem
      case .mcpServer: ClusterModelItemTests.freeServerItem
      }
    }

    /// The key path that holds the item, which the model clears.
    var heldAt: [String] {
      switch self {
      case .webKey: SettingsGraphFixture.tavilyKeyPath
      case .mcpServer: ["tools", "mcp"]
      }
    }

    /// The `tools:` section of the user level that names the item.
    var toolsYAML: String {
      switch self {
      case .webKey:
        "tools:\n  web:\n    apiKeys:\n      tavily: keychain:\(item)\n"
      case .mcpServer:
        """
        tools:
          mcp:
            - name: tracker
              command: /usr/local/bin/tracker-mcp
              env:
                TOKEN: keychain:\(item)

        """
      }
    }

    var testDescription: String {
      switch self {
      case .webKey: "web key"
      case .mcpServer: "MCP server"
      }
    }
  }

  /// The free item of the env of an MCP server (D101).
  private static let freeServerItem = "tracker-token"

  /// The value of each free item in the store of ``freedFixture(_:label:)``.
  private static let freedValue = "value-of-a-freed-item-44"

  /// Makes the first two steps of the probe of lane X as a model: the user level names `freed`
  /// in a key and holds the cluster, one load records it, and a model clears that key.
  ///
  /// - Parameters:
  ///   - freed: The item that the model frees.
  ///   - label: The label of the folders.
  /// - Returns: The fixture and a loader of its first folder.
  private static func freedFixture(_ freed: FreedItem, label: String) async throws -> (
    fixture: SettingsGraphFixture, loader: ConfigurationLoader
  ) {
    let fixture = try SettingsGraphFixture(
      label: "cluster-model-item-\(label)",
      secrets: [SecretItemName.cluster(.password): password, freed.item: freedValue])
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (freed.toolsYAML + clusterYAML(host: personHost)).write(
      to: file, atomically: true, encoding: .utf8)
    let loader = fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
    _ = try loader.load()
    let cleared = try await fixture.clearAsModel(
      freed.heldAt, level: SettingsGraphFixture.userLevel, cwd: nil)
    try #require(cleared.codes.isEmpty, "\(cleared.text)")
    return (fixture, loader)
  }

  /// Sets one value through the endpoint for a person: the app of the user.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - value: The value.
  ///   - keyPath: The key path at the user level.
  /// - Returns: The response.
  private static func personSet(_ fixture: SettingsGraphFixture, _ value: Map, at keyPath: [String])
    async throws -> GraphQLReply
  {
    var variables = SettingsGraphFixture.variables(keyPath: keyPath, cwd: nil)
    variables["value"] = value
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    return try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: GraphQLViewer(clientId: "app-of-the-user")))
  }

  /// (e, f) A model that frees an item and names it in the cluster password is refused with
  /// `SECRET_NOT_OWN_ITEM`.
  @Test(arguments: FreedItem.allCases)
  func aModelMoveOfAFreedItemToTheClusterIsRefused(freed: FreedItem) async throws {
    let (fixture, _) = try await Self.freedFixture(freed, label: "freed-refused-\(freed)")

    let reply = try await fixture.setAsModel(
      .string(ConfiguredSecret.referencePrefix + freed.item), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"], "\(reply.text)")
  }

  /// (e, f) The correction of the refusal names the own item of the cluster key.
  @Test(arguments: FreedItem.allCases)
  func theRefusalOfAFreedItemNamesTheOwnItem(freed: FreedItem) async throws {
    let (fixture, _) = try await Self.freedFixture(freed, label: "freed-correction-\(freed)")

    let reply = try await fixture.setAsModel(
      .string(ConfiguredSecret.referencePrefix + freed.item), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(
      reply.corrections.first?.contains(
        ConfiguredSecret.referencePrefix + SecretItemName.cluster(.password)) == true,
      "\(reply.text)")
  }

  /// (e, f) After the refused move and a model change of the hosts, the cluster has no secret of
  /// the freed item.
  @Test(arguments: FreedItem.allCases)
  func aModelMoveOfAFreedItemGivesTheClusterNoSecretOfIt(freed: FreedItem) async throws {
    let (fixture, loader) = try await Self.freedFixture(freed, label: "freed-secret-\(freed)")
    _ = try await fixture.setAsModel(
      .string(ConfiguredSecret.referencePrefix + freed.item), at: Self.passwordKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)
    _ = try await fixture.setAsModel(
      .array([.string(Self.modelHost)]), at: Self.hostsKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(try loader.loadUserCluster().section.password?.value != Self.freedValue)
  }

  /// The same refusal holds for the admin password of the cluster, in a write of a whole
  /// section of an SSH login (a password login and an admin password are two modes).
  @Test func aModelFreeNameForTheAdminPasswordIsRefused() async throws {
    let (fixture, _) = try await Self.freedFixture(.webKey, label: "freed-admin")

    let reply = try await fixture.setAsModel(
      .dictionary([
        "enabled": .bool(true), "hosts": .array([.string(Self.modelHost)]),
        "sshKey": .string("~/.ssh/id_cluster"),
        "adminPassword": .string(ConfiguredSecret.referencePrefix + Self.freeWebItem),
      ]), at: ["cluster"], level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"], "\(reply.text)")
  }

  /// The same refusal holds for the passphrase of the key file, in a write of a whole section of
  /// an SSH login.
  @Test func aModelFreeNameForTheKeyPassphraseIsRefused() async throws {
    let (fixture, _) = try await Self.freedFixture(.webKey, label: "freed-passphrase")

    let reply = try await fixture.setAsModel(
      .dictionary([
        "enabled": .bool(true), "hosts": .array([.string(Self.modelHost)]),
        "sshKey": .string("~/.ssh/id_cluster"),
        "sshKeyPassphrase": .string(ConfiguredSecret.referencePrefix + Self.freeWebItem),
      ]), at: ["cluster"], level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"], "\(reply.text)")
  }

  /// The snippet of a model's write of a free name to the cluster password with the `settings`
  /// tool: it returns the response of the endpoint.
  private static let toolWriteSnippet = """
    const answer = await tools.settings.query({
        query: "mutation { updateSetting(input: {id: \\"cluster.password\\", \
    value: \\"keychain:a-free-item-of-the-model\\", level: USER}) { level } }"
    });
    return typeof answer === "string" ? answer : JSON.stringify(answer);
    """

  /// A model's write of a free name to the cluster password under the real tool context of a
  /// session (`runCode`, `tools.settings.query`) is refused with `SECRET_NOT_OWN_ITEM`.
  @Test func aModelToolWriteOfAFreeNameInASessionIsRefused() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: try ScriptedPromptFixture.makeToolPromptScript(code: Self.toolWriteSnippet),
      label: "ClusterModelItemTests-tool-context",
      userConfigYAML: Self.clusterYAML(host: Self.personHost),
      secretStore: InMemorySecretStore(Self.secrets))

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: "Change the cluster password")
    await fixture.close()

    let answer = SkillsLibraryTests.toolCallText(in: run.updates)
    #expect(answer.contains("SECRET_NOT_OWN_ITEM"), "\(answer)")
  }

  /// A write of a free name to the cluster password by a client that is not a device of the
  /// user (the trust `external`) does not change the stored reference.
  @Test func anExternalClientWriteOfAFreeNameDoesNotChangeTheCluster() async throws {
    let (fixture, _) = try Self.fixture(
      label: "external", userYAML: Self.clusterYAML(host: Self.personHost))
    var variables = SettingsGraphFixture.variables(keyPath: Self.passwordKeyPath, cwd: nil)
    variables["value"] = .string(ConfiguredSecret.referencePrefix + "a-free-item-of-a-client")
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    _ = try await fixture.graph.execute(
      query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
      viewer: GraphQLViewer(clientId: "an-external-client", trust: .external))

    #expect(
      try await fixture.store.storedValue(at: Self.passwordKeyPath, level: .user)
        == .string(ConfiguredSecret.referencePrefix + SecretItemName.cluster(.password)))
  }

  /// (g) A person's write of a free name for the cluster password works (D101).
  @Test func aPersonFreeNameForTheClusterPasswordIsAccepted() async throws {
    let (fixture, _) = try Self.fixture(
      label: "person-free", userYAML: Self.clusterYAML(host: Self.personHost))

    let reply = try await Self.personSet(
      fixture, .string(ConfiguredSecret.referencePrefix + "my-cluster-login"),
      at: Self.passwordKeyPath)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// (h) A model's write of the own item of the cluster password is accepted.
  @Test func aModelWriteOfTheOwnItemOfTheClusterIsAccepted() async throws {
    let (fixture, _) = try Self.fixture(
      label: "model-own",
      userYAML: "cluster:\n  enabled: true\n  user: ml\n  password: keychain:my-cluster-login\n")

    let reply = try await fixture.setAsModel(
      .string(ConfiguredSecret.referencePrefix + SecretItemName.cluster(.password)),
      at: Self.passwordKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// A file that a hand wrote with a free name for the cluster password still loads with the
  /// secret.
  /// This expectation stays when `.cluster` is bound again: the first load of a home records
  /// the item names of the file (``SecretAddressFirstUse``, D101).
  @Test func aHandWrittenFreeNameForTheClusterStillLoads() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  user: ml\n  password: keychain:my-cluster-login\n",
      in: fixture.userDirectory)

    let cluster = try fixture.makeLoader(
      secretStore: InMemorySecretStore(["my-cluster-login": Self.password])
    ).loadUserCluster()

    #expect(cluster.section.password?.value == Self.password)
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
}
