import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The key `tools.marketplaces` and its old name `tools.skills.marketplaces`
/// (``MarketplacesSettingKey``): the reads of the two names, the finding of a
/// file that has the two names, and the writes, which go to the new name.
@Suite struct MarketplacesSettingKeyTests {
  /// The source of a user file.
  private static let first = MarketplaceSource("https://example.com/first.git")

  /// The source of a project file, or of the second key of a file.
  private static let second = MarketplaceSource("https://example.com/second.git")

  /// The new key with the source ``first``.
  private static let newKeyYAML = "tools:\n  marketplaces: [{url: \"\(first.url)\"}]\n"

  /// The old key with the source ``second``.
  private static let oldKeyYAML = "tools:\n  skills:\n    marketplaces: [{url: \"\(second.url)\"}]\n"

  /// The two keys in one file.
  private static let bothKeysYAML = """
    tools:
      marketplaces: [{url: "\(first.url)"}]
      skills:
        marketplaces: [{url: "\(second.url)"}]
    """

  /// The finding of a file with the two keys.
  ///
  /// - Parameter layer: The layer of the file.
  /// - Returns: The finding.
  private static func replacedKey(layer: ConfigurationLayerName) -> ConfigurationWarning {
    .replacedKey(
      keyPath: "tools.skills.marketplaces", newKeyPath: "tools.marketplaces", layer: layer)
  }

  // MARK: - The load

  /// A file with the old key loads, with no warning, and the new key has the
  /// layer of the file as its source.
  @Test func theOldKeyLoads() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(Self.oldKeyYAML)

    #expect(loaded.configuration.tools.marketplaces == [Self.second])
    #expect(loaded.warnings == [])
    #expect(loaded.sources["tools.marketplaces"] == .project)
    #expect(loaded.sources["tools.skills.marketplaces"] == nil)
  }

  /// A user file in the form that AgentViewKit writes gives the profiles of its
  /// marketplace: the old key with one local folder, whose URL ends with a slash
  /// and which has a `profiles` folder and no git repository. The read does not
  /// change the file.
  @Test func theOldKeyWithALocalFolderGivesItsProfiles() throws {
    let path = ProfileMarketplaceFixture.folder.path(percentEncoded: false)
    let url = "file://" + (path.hasSuffix("/") ? path : path + "/")
    let text = "profile: small\ntools:\n  skills:\n    marketplaces: [{url: \"\(url)\"}]\n"
    let folders = try SettingsProfileMarketplacesTests.makeSettingsFolders(configYAML: text)
    let cwd = makeResolvedDirectory(label: "MarketplacesSettingKeyTests-cwd")

    let loaded = try ConfigurationLoader(settingsFolders: folders, workingDirectory: cwd).load()
    let entries = ProfileLayers(settingsFolders: folders).list(cwd: cwd)

    #expect(loaded.configuration.tools.marketplaces == [MarketplaceSource(url)])
    #expect(loaded.warnings == [])
    #expect(
      loaded.configuration.profile.definition?.standard
        == (try ProfileMarketplaceFixture.profile(named: "small").standard))
    #expect(entries.compactMap { $0.profile?.name } == ProfileMarketplaceFixture.profileNames)
    #expect(
      Set(entries.map(\.marketplaceId)) == [ProfileMarketplaceFixture.marketplaceId])
    let file = ConfigCommandFixture.configURL(in: folders.home.synced)
    #expect(try String(contentsOf: file, encoding: .utf8) == text)
  }

  /// The list of the project layer wins over the list of the user layer, with
  /// each of the two keys in each layer.
  @Test(arguments: [
    (newKeyYAML, oldKeyYAML, second), (oldKeyYAML, newKeyYAML, first),
  ])
  func theHigherLayerWins(userText: String, projectText: String, expected: MarketplaceSource) throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(userText, in: fixture.userDirectory)

    let loaded = try fixture.loadProjectConfig(projectText)

    #expect(loaded.configuration.tools.marketplaces == [expected])
    #expect(loaded.warnings == [])
  }

  /// In a file with the two keys, the new key wins, and the load gives one
  /// warning that names the two keys and the layer.
  @Test func aFileWithTheTwoKeysGivesAWarningAndTheNewKeyWins() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(Self.bothKeysYAML)

    #expect(loaded.configuration.tools.marketplaces == [Self.first])
    #expect(loaded.warnings == [Self.replacedKey(layer: .project)])
    #expect(
      loaded.warnings.map(\.description) == [
        "config.yaml of the project layer: the file has \"tools.marketplaces\" and its old name "
          + "\"tools.skills.marketplaces\"; the value of \"tools.marketplaces\" applies, and "
          + "\"tools.skills.marketplaces\" is ignored"
      ])
  }

  /// An other key beside the old key is still an unknown key of the skills
  /// section.
  @Test func anUnknownKeyBesideTheOldKeyIsAnError() throws {
    #expect(throws: ConfigurationError.unknownKey(section: "tools.skills", key: "watch")) {
      try ConfigurationLoaderTests.Fixture().loadProjectConfig(
        "tools:\n  skills:\n    marketplaces: []\n    watch: true\n")
    }
  }

  /// An empty file of a layer sets no key, thus the list of the lower layer
  /// stays.
  @Test func anEmptyProjectFileKeepsTheListOfTheUserLayer() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(Self.newKeyYAML, in: fixture.userDirectory)

    let loaded = try fixture.loadProjectConfig("")

    #expect(loaded.configuration.tools.marketplaces == [Self.first])
  }

  // MARK: - The settings store

  /// The text of the user file of a store.
  ///
  /// - Parameter fixture: The fixture of the store.
  /// - Returns: The text.
  private static func userText(in fixture: SettingsStoreTests.Fixture) throws -> String {
    try String(contentsOf: ConfigCommandFixture.configURL(in: fixture.userRoot), encoding: .utf8)
  }

  /// Makes a store over a user file.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - userText: The text of the user file.
  /// - Returns: The fixture of the store.
  private static func fixture(_ label: String, userText: String) throws -> SettingsStoreTests.Fixture {
    let fixture = try SettingsStoreTests.Fixture(label: "marketplaces-key-\(label)")
    let file = ConfigCommandFixture.configURL(in: try fixture.userRoot)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try userText.write(to: file, atomically: true, encoding: .utf8)
    return fixture
  }

  /// A read with the old key path and a read with the new key path give the
  /// list of a file that has the old key, and a read does not change the file.
  @Test(arguments: [MarketplacesSettingKey.keyPath, MarketplacesSettingKey.oldKeyPath])
  func aReadWithEachKeyPathGivesTheList(keyPath: [String]) async throws {
    let fixture = try Self.fixture("read", userText: Self.oldKeyYAML)

    let setting = try #require(try await fixture.store.value(at: keyPath, cwd: nil))

    #expect(try setting.value.decoded(as: [MarketplaceSource].self) == [Self.second])
    #expect(setting.level == .user)
    #expect(try Self.userText(in: fixture) == Self.oldKeyYAML)
  }

  /// A write with each key path goes to the new key, and removes the old key
  /// from the file. The change names the new key path.
  @Test(arguments: [MarketplacesSettingKey.keyPath, MarketplacesSettingKey.oldKeyPath])
  func aWriteGoesToTheNewKey(keyPath: [String]) async throws {
    let fixture = try Self.fixture("write", userText: Self.oldKeyYAML)
    var changes = fixture.store.changes().makeAsyncIterator()

    try await fixture.store.set(
      .array([Self.first.yamlValue]), at: keyPath, level: .user, byChildRun: false)

    let expected = YAMLValue.dictionary([
      "tools": .dictionary(["marketplaces": .array([.dictionary(["url": .string(Self.first.url)])])])
    ])
    #expect(try YAMLValue.parse(Self.userText(in: fixture)) == expected)
    #expect(
      await changes.next()
        == SettingsChange(level: .user, keyPath: MarketplacesSettingKey.keyPath))
  }

  /// A write of an other key does not change the old key of the file.
  @Test func aWriteOfAnOtherKeyKeepsTheOldKey() async throws {
    let fixture = try Self.fixture("other", userText: Self.oldKeyYAML)

    try await fixture.store.set(
      .string("dark"), at: ["theme"], level: .user, byChildRun: false)

    let root = try YAMLValue.parse(Self.userText(in: fixture))
    #expect(root.value(at: ["theme"]) == .string("dark"))
    #expect(
      root.value(at: MarketplacesSettingKey.oldKeyPath)
        == .array([.dictionary(["url": .string(Self.second.url)])]))
    #expect(root.value(at: MarketplacesSettingKey.keyPath) == nil)
  }

  /// A clear removes the two keys of the file, thus the default list applies.
  @Test func aClearRemovesTheTwoKeys() async throws {
    let fixture = try Self.fixture("clear", userText: Self.bothKeysYAML)
    let storage = SettingsMarketplaceSourceStorage(store: fixture.store)

    try await fixture.store.clear(
      at: MarketplacesSettingKey.keyPath, level: .user, byChildRun: false)

    #expect(try await storage.loadSources() == ToolsConfiguration.defaultMarketplaces)
    let root = try YAMLValue.parse(Self.userText(in: fixture))
    #expect(root.value(at: MarketplacesSettingKey.keyPath) == nil)
    #expect(root.value(at: MarketplacesSettingKey.oldKeyPath) == nil)
  }

  /// The merged settings of the store have the warning of a file with the two
  /// keys, as a load has it.
  @Test func theMergedSettingsHaveTheWarning() async throws {
    let fixture = try Self.fixture("warning", userText: Self.bothKeysYAML)

    let merged = try await fixture.store.merged(for: fixture.firstDirectory)

    #expect(merged.configuration.tools.marketplaces == [Self.first])
    #expect(merged.warnings.contains(Self.replacedKey(layer: .user)))
  }

  /// The difference of two trees names the new key path for a list at the old
  /// key, and a move of the list to the new key is no difference.
  @Test func aDifferenceNamesTheNewKeyPath() throws {
    let none = YAMLValue.null
    let old = try YAMLValue.parse(Self.oldKeyYAML)

    #expect(SettingsTreeDifference.ids(from: none, to: old).added == ["tools.marketplaces"])
    let moved = MarketplacesSettingKey.resolving(old).root
    let ids = SettingsTreeDifference.ids(from: old, to: moved)
    #expect(moved != old)
    #expect(ids.added == [])
    #expect(ids.changed == [])
    #expect(ids.removed == [])
  }
}
