import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The item names of the cluster secrets are bound (review of 7ed85c9e, finding F1): a cluster
/// secret that names a free item (D101) resolves only when a person wrote that item name for
/// that key, or when the first load of the home recorded it. The hosts stay unbound.
///
/// The attack of the review: a model with a file write edits the user `config.yaml` one time. It
/// removes a web API key whose item has a free name, names that item in a cluster secret, and
/// sets the hosts to its own host. The store never sees the edit; the load must refuse it.
@Suite(.closesHarnesses) struct ClusterItemRecordTests {
  /// The free item of the web API key of the user.
  private static let webItem = "tavily-api-key"

  /// The value of ``webItem``.
  private static let webValue = "tvly-value-of-the-user-81"

  /// A free item that a person sets for the cluster.
  private static let personItem = "my-cluster-login"

  /// Another free item, which a file edit sets later.
  private static let otherItem = "other-cluster-login"

  /// The host of the model.
  private static let evilHost = "evil.example.test"

  /// The host of the person.
  private static let personHost = "mac-studio.local"

  /// The viewer of a call of a person: the app of the user through the tunnel.
  private static let person = GraphQLViewer(clientId: "app-of-the-user")

  /// The value of each item in the store.
  private static let secrets: [String: String] = Dictionary(
    uniqueKeysWithValues: ClusterConfiguration.secretKeys.map { (SecretItemName.cluster($0), "own-\($0.stringValue)") }
      + [(webItem, webValue), (personItem, "person-value-3"), (otherItem, "other-value-4")])

  /// The `cluster:` section of the user level, with `reference` in the secret key `key`.
  ///
  /// - Parameters:
  ///   - key: The secret key.
  ///   - reference: The item name that the key names.
  ///   - host: The host of the cluster.
  /// - Returns: The text. A password login for `password`, else an SSH login with a key file.
  static func clusterYAML(key: ClusterConfiguration.CodingKeys, reference: String, host: String) -> String {
    let login =
      key == .password
      ? "  user: ml\n  password: keychain:\(reference)\n"
      : "  sshKey: ~/.ssh/id_cluster\n  \(key.stringValue): keychain:\(reference)\n"
    return "cluster:\n  enabled: true\n  hosts: [\(host)]\n" + login
  }

  /// The `tools:` section with the web API key that names ``webItem``.
  private static let webYAML = "tools:\n  web:\n    apiKeys:\n      tavily: keychain:\(webItem)\n"

  /// Makes a fixture whose user level holds `yaml`, and loads it one time (the first record).
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - yaml: The `config.yaml` of the user level.
  /// - Returns: The fixture and a loader of its first folder.
  private static func loadedFixture(label: String, userYAML yaml: String) throws -> (
    fixture: SettingsGraphFixture, loader: ConfigurationLoader
  ) {
    let fixture = try SettingsGraphFixture(label: "cluster-item-\(label)", secrets: secrets)
    try write(yaml, in: fixture)
    let loader = fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
    _ = try loader.load()
    return (fixture, loader)
  }

  /// Writes the user `config.yaml` by hand, as a file write of a model does.
  ///
  /// - Parameters:
  ///   - yaml: The text.
  ///   - fixture: The fixture.
  private static func write(_ yaml: String, in fixture: SettingsGraphFixture) throws {
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try yaml.write(to: file, atomically: true, encoding: .utf8)
  }

  /// Writes the user `config.yaml` by hand, and lets the store of the app read it.
  ///
  /// - Parameters:
  ///   - yaml: The text.
  ///   - fixture: The fixture.
  private static func handEdit(_ yaml: String, in fixture: SettingsGraphFixture) async throws {
    try write(yaml, in: fixture)
    await fixture.store.reload(
      try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName))
  }

  /// Writes the whole `cluster` section through the endpoint for a person, with the hosts of
  /// the person.
  ///
  /// - Parameters:
  ///   - login: The login keys of the section and their values.
  ///   - fixture: The fixture.
  private static func personSetCluster(
    _ login: [String: String], in fixture: SettingsGraphFixture
  ) async throws {
    var section: Map = ["enabled": .bool(true), "hosts": .array([.string(personHost)])]
    for (key, value) in login.sorted(by: { $0.key < $1.key }) {
      section[key] = .string(value)
    }
    var variables = SettingsGraphFixture.variables(
      keyPath: [ClusterConfiguration.sectionKey], cwd: nil)
    variables["value"] = section
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    let reply = try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: person))
    try #require(reply.codes.isEmpty, "\(reply.text)")
  }

  /// Makes the attack of the review for one secret key: the first load records the user level
  /// with the web key and the own item of the key; then one hand edit removes the web key, puts
  /// its item in the key, and sets the hosts to the host of the model.
  ///
  /// - Parameters:
  ///   - key: The secret key.
  ///   - label: The label of the folders.
  /// - Returns: The fixture and its loader.
  private static func attackedFixture(key: ClusterConfiguration.CodingKeys, label: String) throws
    -> (fixture: SettingsGraphFixture, loader: ConfigurationLoader)
  {
    let (fixture, loader) = try loadedFixture(
      label: label,
      userYAML: webYAML + clusterYAML(key: key, reference: SecretItemName.cluster(key), host: personHost))
    try write(clusterYAML(key: key, reference: webItem, host: evilHost), in: fixture)
    return (fixture, loader)
  }

  // MARK: - The attack of the review (conditions 1 and 2)

  /// The file edit is refused for each secret key: the cluster section that the Router gets is
  /// off, and it has no resolved secret.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func theFileEditToAFreedItemIsRefused(key: ClusterConfiguration.CodingKeys) throws {
    let (_, loader) = try Self.attackedFixture(key: key, label: "attack-\(key.stringValue)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// The refusal gives a warning of the key, so a person can see it.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func theFileEditToAFreedItemGivesAWarning(key: ClusterConfiguration.CodingKeys) throws {
    let (_, loader) = try Self.attackedFixture(key: key, label: "attack-warning-\(key.stringValue)")

    #expect(
      try loader.loadUserCluster().warnings.map(\.sectionKeyPath)
        == ["\(ClusterConfiguration.sectionKey).\(key.stringValue)"])
  }

  // MARK: - What a person and a first load keep (D101)

  /// A person's write of a free name for the cluster password loads with its secret.
  @Test func aPersonFreeNameLoads() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "person",
      userYAML: Self.clusterYAML(
        key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost))
    var variables = SettingsGraphFixture.variables(keyPath: ["cluster", "password"], cwd: nil)
    variables["value"] = .string(ConfiguredSecret.referencePrefix + Self.personItem)
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    let reply = try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: Self.person))
    try #require(reply.codes.isEmpty, "\(reply.text)")

    #expect(try loader.loadUserCluster().section.password?.value == Self.secrets[Self.personItem])
  }

  /// A free name that a hand wrote before the first load loads with its secret.
  @Test func aFirstLoadHandWrittenNameLoads() throws {
    let (_, loader) = try Self.loadedFixture(
      label: "first-load",
      userYAML: Self.clusterYAML(key: .password, reference: Self.personItem, host: Self.personHost))

    #expect(try loader.loadUserCluster().section.password?.value == Self.secrets[Self.personItem])
  }

  /// A later file edit to another free name is refused: the cluster is off.
  @Test func aLaterFileEditToAnotherFreeNameIsRefused() throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "later-edit",
      userYAML: Self.clusterYAML(key: .password, reference: Self.personItem, host: Self.personHost))
    try Self.write(
      Self.clusterYAML(key: .password, reference: Self.otherItem, host: Self.personHost), in: fixture)

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  // MARK: - Finding F3

  /// A reference that was already in the file, shared with a web key at the first load, stays
  /// refused when a model then clears the web key: the first record did not record it.
  @Test func aSharedReferenceStaysRefusedWhenAModelClearsTheOtherKey() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "shared",
      userYAML: Self.webYAML
        + Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.personHost))
    let cleared = try await fixture.clear(
      SettingsGraphFixture.tavilyKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)
    try #require(cleared.codes.isEmpty, "\(cleared.text)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// The same file edit after the first load, and then a PERSON clears the web key: the write
  /// ends the sharing, but it does not name the cluster key, so it records nothing.
  @Test func aSharedReferenceStaysRefusedWhenAPersonClearsTheOtherKey() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "shared-person",
      userYAML: Self.webYAML
        + Self.clusterYAML(
          key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost))
    try await Self.handEdit(
      Self.webYAML + Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.evilHost),
      in: fixture)

    var variables = SettingsGraphFixture.variables(
      keyPath: SettingsGraphFixture.tavilyKeyPath, cwd: nil)
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    let cleared = try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.clearMutation, variables: variables, operationName: nil,
        viewer: Self.person))
    try #require(cleared.codes.isEmpty, "\(cleared.text)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// A PERSON moves the MCP server that holds the item of the cluster to the Trash: the write
  /// ends the sharing, and records no cluster item.
  @Test func aSharedReferenceStaysRefusedWhenAPersonTrashesTheOtherServer() async throws {
    let secrets = InMemoryWritableSecretStore(Self.secrets)
    let fixture = try SettingsGraphFixture(label: "cluster-item-shared-trash", secretStore: secrets)
    let serverYAML = """
      tools:
        mcp:
          - name: tracker
            url: https://tracker.example.test/mcp
            headers:
              Authorization: keychain:\(Self.webItem)

      """
    try Self.write(
      serverYAML
        + Self.clusterYAML(
          key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost),
      in: fixture)
    let loader = fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
    _ = try loader.load()
    try await Self.handEdit(
      serverYAML + Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.evilHost),
      in: fixture)
    let registry = MCPServerRegistry(
      storage: SettingsMCPServerStorage(store: fixture.store, secrets: secrets),
      reservedNames: [], secrets: AgentMCPServerSecrets(writer: secrets))

    _ = try await SettingsPersonWrite.run(as: Self.person) {
      try await registry.trash(named: "tracker", at: Date())
    }

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// A person who writes the whole cluster section with a new free name records it.
  @Test func aPersonSectionWriteOfANewReferenceLoads() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "section",
      userYAML: Self.clusterYAML(
        key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost))

    try await Self.personSetCluster(
      ["user": "ml", "password": ConfiguredSecret.referencePrefix + Self.personItem], in: fixture)

    #expect(try loader.loadUserCluster().section.password?.value == Self.secrets[Self.personItem])
  }

  /// A person who writes the whole cluster section and keeps the reference of a key records
  /// nothing for that key, also when the write ends the sharing of its item.
  @Test func aPersonSectionWriteThatKeepsAReferenceDoesNotRecordIt() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "section-kept",
      userYAML: Self.clusterYAML(
        key: .sshKeyPassphrase, reference: SecretItemName.cluster(.sshKeyPassphrase),
        host: Self.personHost))
    try await Self.handEdit(
      Self.clusterYAML(key: .sshKeyPassphrase, reference: Self.otherItem, host: Self.evilHost)
        + "  adminPassword: keychain:\(Self.otherItem)\n",
      in: fixture)

    try await Self.personSetCluster(
      [
        "sshKey": "~/.ssh/id_cluster",
        "sshKeyPassphrase": ConfiguredSecret.referencePrefix + Self.otherItem,
        "adminPassword": ConfiguredSecret.referencePrefix + SecretItemName.cluster(.adminPassword),
      ], in: fixture)

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// A file edit names a free item in the cluster password and breaks another field, so the
  /// section does not decode. A person then writes the whole section to correct that field,
  /// and keeps the reference: the write records nothing for the password.
  @Test func aPersonCorrectionOfABrokenSectionDoesNotRecordTheItemOfAFileEdit() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "broken-section",
      userYAML: Self.clusterYAML(
        key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost))
    try await Self.handEdit(
      Self.clusterYAML(key: .password, reference: Self.otherItem, host: Self.evilHost)
        + "  policy: sometimes\n",
      in: fixture)

    try await Self.personSetCluster(
      ["user": "ml", "password": ConfiguredSecret.referencePrefix + Self.otherItem], in: fixture)

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  // MARK: - What a person sees (condition 3)

  /// The doctor shows the refusal in a row whose text names no item; its correction names the
  /// item.
  @Test func theDoctorRowOfTheRefusalNamesTheItemInTheCorrectionOnly() async throws {
    let (_, loader) = try Self.attackedFixture(key: .password, label: "doctor")
    let checks = await ConfigurationDoctor(
      stack: loader.stack, outcome: ConfigurationLoadOutcome(of: loader)
    ).runHealthChecks()

    let row = try #require(checks.first { $0.message.contains("cluster") }, "\(checks)")

    #expect(!row.message.contains(Self.webItem) && row.fix?.contains(Self.webItem) == true, "\(row)")
  }

  /// The doctor row of the cluster names the hosts of the cluster now.
  @Test func theDoctorRowOfTheClusterNamesTheHostsNow() async throws {
    let (fixture, loader) = try Self.attackedFixture(key: .password, label: "doctor-hosts")
    let doctor = SecretAddressDoctor(
      home: fixture.store.settingsFolders.home, clusterHosts: { try? loader.userClusterHosts() })

    let checks = await doctor.runHealthChecks()

    #expect(checks.contains { $0.message.contains(Self.evilHost) }, "\(checks)")
  }

  /// A new session of a device of the user gets a notice of the refusal, with no item name and
  /// no secret value in its text.
  @Test func aNewSessionGetsANoticeOfTheRefusalWithNoItem() async throws {
    let userDirectory = makeResolvedDirectory(label: "ClusterItemRecordTests-notice-user")
    try ConfigFileFixture.write(
      Self.webYAML
        + Self.clusterYAML(key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost),
      in: userDirectory)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "ClusterItemRecordTests-notice-cache"),
      userDirectory: userDirectory, secretStore: InMemorySecretStore(Self.secrets),
      userDeviceTokens: Set([TestBearerToken.userDevice]))
    _ = agent.settingsStore.secretAddressBook.takePendingNotice()
    _ = try agent.settingsStore.makeConfigurationLoader(workingDirectory: userDirectory).load()
    try ConfigFileFixture.write(
      Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.evilHost), in: userDirectory)
    let harness = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.userDevice))
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let cwd = makeResolvedDirectory(label: "ClusterItemRecordTests-notice-repo")
    let session = try await harness.connection.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: cwd.path)))
    let updates = await agent.sessions[session.sessionId]?.history.replayedTranscriptUpdates ?? []
    await harness.close()
    let texts = updates.compactMap { update -> String? in
      guard case .notice(let notice) = update else { return nil }
      return notice.title + "\n" + (notice.description ?? "")
    }

    let notice = try #require(texts.first { $0.contains("cluster") }, "\(texts)")
    #expect(!notice.contains(Self.webItem) && !notice.contains(Self.webValue), "\(notice)")
  }

  // MARK: - Finding F5

  /// The one list of the secret keys of the cluster is the list that the store and the read use:
  /// a read resolves each key of it.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func theReadResolvesEachSecretKeyOfTheOneList(key: ClusterConfiguration.CodingKeys) throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      Self.clusterYAML(key: key, reference: SecretItemName.cluster(key), host: Self.personHost),
      in: fixture.userDirectory)

    let section = try fixture.makeLoader(secretStore: InMemorySecretStore(Self.secrets)).loadUserCluster().section

    #expect(section.loginSecrets.first { $0.key == key }?.secret?.value == "own-\(key.stringValue)")
  }

  /// The keys of the own-item rule of a model are the keys of the one list.
  @Test func theModelRuleCoversEachSecretKeyOfTheOneList() {
    #expect(
      SecretItemName.modelOwnItemKeyPaths
        == Set(ClusterConfiguration.secretKeys.map { "\(ClusterConfiguration.sectionKey).\($0.stringValue)" }))
  }
}
