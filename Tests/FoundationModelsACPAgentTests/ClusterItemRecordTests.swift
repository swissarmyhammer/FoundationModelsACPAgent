import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The item names of the cluster secrets are bound beside the address of the cluster (card
/// ^znrqqn1, item 4): a cluster secret that names a free item (D101) resolves only when a person
/// wrote that item name for that key, or when the first load of the home recorded it.
///
/// The address of the cluster holds the references too, so a file edit alone is refused by the
/// address. But a person who saves the hosts again records the whole address, also a reference
/// that the write does not name. Without the record of the item, that save would send a secret
/// that a model moved to the cluster.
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
    uniqueKeysWithValues: ClusterConfiguration.secretKeys.map {
      (SecretItemName.cluster($0), "own-\($0.stringValue)")
    } + [(webItem, webValue), (personItem, "person-value-3"), (otherItem, "other-value-4")])

  /// The `cluster:` section of the user level, with `reference` in the secret key `key`.
  ///
  /// - Parameters:
  ///   - key: The secret key.
  ///   - reference: The item name that the key names.
  ///   - host: The host of the cluster.
  /// - Returns: The text. A password login for `password`, else an SSH login with a key file.
  private static func clusterYAML(
    key: ClusterConfiguration.CodingKeys, reference: String, host: String
  ) -> String {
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
    try ConfigFileFixture.write(yaml, in: try fixture.userRoot)
    let loader = fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
    _ = try loader.load()
    return (fixture, loader)
  }

  /// Writes the user `config.yaml` by hand, as a file write of a model does, and lets the store
  /// of the app read it.
  ///
  /// - Parameters:
  ///   - yaml: The text.
  ///   - fixture: The fixture.
  private static func handEdit(_ yaml: String, in fixture: SettingsGraphFixture) async throws {
    let root = try fixture.userRoot
    try ConfigFileFixture.write(yaml, in: root)
    await fixture.store.reload(root.appendingPathComponent(ConfigurationLoader.configFileName))
  }

  /// Sets one value of the user level through the endpoint for a person.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - keyPath: The key path.
  ///   - fixture: The fixture.
  private static func personSet(
    _ value: Map, at keyPath: [String], in fixture: SettingsGraphFixture
  ) async throws {
    var variables = SettingsGraphFixture.variables(keyPath: keyPath, cwd: nil)
    variables["value"] = value
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    let reply = try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: person))
    try #require(reply.codes.isEmpty, "\(reply.text)")
  }

  /// A person saves the hosts of the person at `cluster.hosts`.
  ///
  /// - Parameter fixture: The fixture.
  private static func personSavesTheHosts(in fixture: SettingsGraphFixture) async throws {
    try await personSet(
      .array([.string(personHost)]),
      at: [ClusterConfiguration.sectionKey, ClusterConfiguration.CodingKeys.hosts.stringValue],
      in: fixture)
  }

  /// A person writes the whole `cluster` section, with the hosts of the person.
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
    try await personSet(section, at: [ClusterConfiguration.sectionKey], in: fixture)
  }

  /// The first load records the cluster with the own item of the key and the web key; then one
  /// hand edit removes the web key and puts its item in the key. The hosts do not change.
  ///
  /// - Parameters:
  ///   - key: The secret key.
  ///   - label: The label of the folders.
  /// - Returns: The fixture and its loader.
  private static func swappedItemFixture(key: ClusterConfiguration.CodingKeys, label: String)
    async throws -> (fixture: SettingsGraphFixture, loader: ConfigurationLoader)
  {
    let (fixture, loader) = try loadedFixture(
      label: label,
      userYAML: webYAML
        + clusterYAML(key: key, reference: SecretItemName.cluster(key), host: personHost))
    try await handEdit(clusterYAML(key: key, reference: webItem, host: personHost), in: fixture)
    return (fixture, loader)
  }

  // MARK: - An unchanged host with a swapped item (item 4)

  /// The load refuses the swapped item for each secret key, with the same hosts.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func aSwappedItemWithTheSameHostsIsRefused(key: ClusterConfiguration.CodingKeys) async throws {
    let (_, loader) = try await Self.swappedItemFixture(key: key, label: "swap-\(key.stringValue)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// The refusal names the secret key, so a person can see which item changed.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func theRefusalOfASwappedItemNamesTheKey(key: ClusterConfiguration.CodingKeys) async throws {
    let (_, loader) = try await Self.swappedItemFixture(
      key: key, label: "swap-warning-\(key.stringValue)")

    #expect(
      try loader.loadUserCluster().warnings.map(\.sectionKeyPath)
        .contains("\(ClusterConfiguration.sectionKey).\(key.stringValue)"))
  }

  /// A person who saves the same hosts again confirms the hosts, not the item that the file edit
  /// put in the key: the cluster stays off.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func aPersonSaveOfTheSameHostsDoesNotRecordASwappedItem(key: ClusterConfiguration.CodingKeys)
    async throws
  {
    let (fixture, loader) = try await Self.swappedItemFixture(
      key: key, label: "swap-hosts-\(key.stringValue)")

    try await Self.personSavesTheHosts(in: fixture)

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  // MARK: - What a person and a first load keep (D101)

  /// A person who writes the free name to the key, and then saves the hosts, gets the secret.
  @Test func aPersonFreeNameAndThenTheHostsLoad() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "person",
      userYAML: Self.clusterYAML(
        key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost))
    try await Self.personSet(
      .string(ConfiguredSecret.referencePrefix + Self.personItem), at: ["cluster", "password"],
      in: fixture)

    try await Self.personSavesTheHosts(in: fixture)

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
  @Test func aLaterFileEditToAnotherFreeNameIsRefused() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "later-edit",
      userYAML: Self.clusterYAML(key: .password, reference: Self.personItem, host: Self.personHost))
    try await Self.handEdit(
      Self.clusterYAML(key: .password, reference: Self.otherItem, host: Self.personHost),
      in: fixture)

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

  // MARK: - A shared item

  /// A reference that was shared with a web key at the first load stays refused when a model then
  /// clears the web key: the first record did not record the item.
  @Test func aSharedReferenceStaysRefusedWhenAModelClearsTheOtherKey() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "shared",
      userYAML: Self.webYAML
        + Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.personHost))
    let cleared = try await fixture.clearAsModel(
      SettingsGraphFixture.tavilyKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)
    try #require(cleared.codes.isEmpty, "\(cleared.text)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// A hand edit shares the item of the web key, and then a person clears the web key and saves
  /// the hosts: no write names the cluster key, so its item is not recorded.
  @Test func aSharedReferenceStaysRefusedWhenAPersonClearsTheOtherKey() async throws {
    let (fixture, loader) = try Self.loadedFixture(
      label: "shared-person",
      userYAML: Self.webYAML
        + Self.clusterYAML(
          key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost))
    try await Self.handEdit(
      Self.webYAML
        + Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.personHost),
      in: fixture)
    var variables = SettingsGraphFixture.variables(
      keyPath: SettingsGraphFixture.tavilyKeyPath, cwd: nil)
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    let cleared = try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.clearMutation, variables: variables, operationName: nil,
        viewer: Self.person))
    try #require(cleared.codes.isEmpty, "\(cleared.text)")

    try await Self.personSavesTheHosts(in: fixture)

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// A person moves the MCP server that holds the item of the cluster to the Trash: the write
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
    try ConfigFileFixture.write(
      serverYAML
        + Self.clusterYAML(
          key: .password, reference: SecretItemName.cluster(.password), host: Self.personHost),
      in: try fixture.userRoot)
    let loader = fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
    _ = try loader.load()
    try await Self.handEdit(
      serverYAML + Self.clusterYAML(key: .password, reference: Self.webItem, host: Self.personHost),
      in: fixture)
    let registry = MCPServerRegistry(
      storage: SettingsMCPServerStorage(store: fixture.store, secrets: secrets),
      reservedNames: [], secrets: AgentMCPServerSecrets(writer: secrets))
    _ = try await SettingsPersonWrite.run(as: Self.person) {
      try await registry.trash(named: "tracker", at: Date())
    }

    try await Self.personSavesTheHosts(in: fixture)

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  // MARK: - A section write that keeps a reference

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

  // MARK: - What a person sees

  /// The doctor shows the refusal in a row whose text names no item; its correction names the
  /// item.
  @Test func theDoctorRowOfTheRefusalNamesTheItemInTheCorrectionOnly() async throws {
    let (_, loader) = try await Self.swappedItemFixture(key: .password, label: "doctor")
    let checks = await ConfigurationDoctor(
      stack: loader.stack, outcome: ConfigurationLoadOutcome(of: loader)
    ).runHealthChecks()

    let row = try #require(
      checks.first { $0.message.contains("cluster.password") }, "\(checks)")

    #expect(!row.message.contains(Self.webItem) && row.fix?.contains(Self.webItem) == true, "\(row)")
  }

  /// Makes the attack of the review for one secret key: the first load records the user level
  /// with the web key and the own item of the key; then one hand edit removes the web key, puts
  /// its item in the key, and sets the hosts to the host of the model.
  ///
  /// - Parameters:
  ///   - key: The secret key.
  ///   - label: The label of the folders.
  /// - Returns: The fixture and its loader.
  /// - Throws: Whatever the fixture, the write or the load throws.
  private static func attackedFixture(
    key: ClusterConfiguration.CodingKeys, label: String
  ) async throws -> (fixture: SettingsGraphFixture, loader: ConfigurationLoader) {
    let (fixture, loader) = try loadedFixture(
      label: label,
      userYAML: webYAML
        + clusterYAML(key: key, reference: SecretItemName.cluster(key), host: personHost))
    try await handEdit(clusterYAML(key: key, reference: webItem, host: evilHost), in: fixture)
    return (fixture, loader)
  }

  // MARK: - The attack of the review: one file edit

  /// The file edit is refused for each secret key: the cluster section that the Router gets is
  /// off, and it has no resolved secret.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func theFileEditToAFreedItemIsRefused(key: ClusterConfiguration.CodingKeys) async throws {
    let (_, loader) = try await Self.attackedFixture(key: key, label: "attack-\(key.stringValue)")

    #expect(try loader.loadUserCluster().section == ClusterConfiguration())
  }

  /// The refusal of the file edit gives a warning of the key, so a person can see it. The edit
  /// changes the hosts too, so this line, which binds the hosts, warns of the section also.
  @Test(arguments: ClusterConfiguration.secretKeys)
  func theFileEditToAFreedItemGivesAWarning(key: ClusterConfiguration.CodingKeys) async throws {
    let (_, loader) = try await Self.attackedFixture(
      key: key, label: "attack-warning-\(key.stringValue)")

    let paths = try loader.loadUserCluster().warnings.map(\.sectionKeyPath)

    #expect(paths.contains("\(ClusterConfiguration.sectionKey).\(key.stringValue)"), "\(paths)")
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
