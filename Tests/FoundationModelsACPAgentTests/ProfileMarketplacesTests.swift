import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsSkills
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The marketplace layer of the profiles (D226): the `profiles` folder of
/// each marketplace of the merged list, and the first clone that the first
/// model choice waits for.
///
/// No test uses the network: a local folder marketplace is read directly,
/// and a git marketplace is a local repository behind a `file://` URL.
@Suite struct ProfileMarketplacesTests {
  /// The dotfolder name of the settings folders of each test.
  static let dotfolderName = "profile-marketplaces-test"

  /// The branch of the local git marketplace.
  static let branch = SkillsToolOptions.defaultMarketplaceRef

  /// Makes settings folders whose user layer holds `configYAML`.
  ///
  /// - Parameter configYAML: The user-layer `config.yaml`.
  /// - Returns: The settings folders over a throwaway custom home.
  /// - Throws: The write error, or `DotfolderNameError`.
  static func makeSettingsFolders(configYAML: String) throws -> SettingsFolders {
    let user = makeResolvedDirectory(label: "ProfileMarketplacesTests-user")
    try ConfigFileFixture.write(configYAML, in: user)
    return SettingsFolders(
      name: try DotfolderName(dotfolderName),
      home: AgentHomeFixture.make(label: "ProfileMarketplacesTests", synced: user),
      environment: [:])
  }

  /// Makes a local git marketplace on ``branch`` that holds one profile
  /// file, `profiles/small.yaml`.
  ///
  /// - Returns: The `config.yaml` text whose one marketplace is the
  ///   repository.
  /// - Throws: The folder creation, the write, or a git command error.
  static func makeGitMarketplaceConfig() throws -> String {
    let repository = makeResolvedDirectory(label: "ProfileMarketplacesTests-repo")
      .appendingPathComponent("skills.git", isDirectory: true)
    try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
    try GitVerbSupport.makeRepository(in: repository, branch: branch)
    try GitVerbSupport.commitFile(
      named: "profiles/small.yaml", text: "requires: \"0.1.0\"\n", message: "add a profile",
      in: repository)
    return """
      tools:
        skills:
          marketplaces:
            - url: file://\(repository.path)
              ref: \(branch)
      """
  }

  /// Runs the first clone of the user level and gives each step.
  ///
  /// - Parameter marketplaces: The layer.
  /// - Returns: The steps, in order.
  static func cloneSteps(of marketplaces: ProfileMarketplaces) async -> [ProfileMarketplaceProgress] {
    let steps = Mutex<[ProfileMarketplaceProgress]>([])
    await marketplaces.cloneMissing(cwd: nil) { step in
      steps.withLock { $0.append(step) }
    }
    return steps.withLock { $0 }
  }

  // MARK: - The list and the folders

  /// The list of the user level is the merged `tools.skills.marketplaces`.
  @Test func theSourcesAreTheMergedList() throws {
    let folders = try Self.makeSettingsFolders(configYAML: ProfileMarketplaceFixture.toolsYAML())

    #expect(
      ProfileMarketplaces(settingsFolders: folders).sources(cwd: nil)
        == [ProfileMarketplaceFixture.source])
  }

  /// The folder of a local folder marketplace is its `profiles` folder.
  @Test func theFolderOfALocalMarketplaceIsItsProfilesFolder() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")

    let found = ProfileMarketplaces(settingsFolders: folders).folders(
      of: [ProfileMarketplaceFixture.source])

    #expect(
      found.map(\.standardizedFileURL.path) == [
        ProfileMarketplaceFixture.folder.appendingPathComponent("profiles").standardizedFileURL.path
      ])
  }

  /// The marketplace with the highest precedence, the last of the list,
  /// comes first.
  @Test func theLastMarketplaceComesFirst() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")
    let other = makeResolvedDirectory(label: "ProfileMarketplacesTests-other")

    let found = ProfileMarketplaces(settingsFolders: folders).folders(
      of: [ProfileMarketplaceFixture.source, MarketplaceSource("file://" + other.path)])

    #expect(found.first?.deletingLastPathComponent().lastPathComponent == other.lastPathComponent)
  }

  /// An empty list has no folder.
  @Test func anEmptyListHasNoFolder() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")

    #expect(ProfileMarketplaces(settingsFolders: folders).folders(of: []).isEmpty)
  }

  // MARK: - The first clone

  /// A local folder marketplace needs no clone, thus the first clone makes
  /// no step.
  @Test func aLocalMarketplaceNeedsNoClone() async throws {
    let folders = try Self.makeSettingsFolders(configYAML: ProfileMarketplaceFixture.toolsYAML())

    #expect(await Self.cloneSteps(of: ProfileMarketplaces(settingsFolders: folders)).isEmpty)
  }

  /// A git marketplace with no snapshot is cloned: the first step names
  /// the marketplace, and the last step tells that the store installed a
  /// snapshot.
  @Test func aMissingGitMarketplaceIsClonedWithItsSteps() async throws {
    let folders = try Self.makeSettingsFolders(configYAML: Self.makeGitMarketplaceConfig())

    let steps = await Self.cloneSteps(of: ProfileMarketplaces(settingsFolders: folders))

    #expect(steps.count == 2)
    #expect(steps.first.map { if case .cloning = $0 { true } else { false } } == true)
    #expect(
      steps.last.map { if case .finished(.updated) = $0 { true } else { false } } == true)
  }

  /// After the first clone, a second call makes no step: the snapshot is on
  /// the disk.
  @Test func aClonedMarketplaceIsNotClonedAgain() async throws {
    let folders = try Self.makeSettingsFolders(configYAML: Self.makeGitMarketplaceConfig())
    let marketplaces = ProfileMarketplaces(settingsFolders: folders)
    _ = await Self.cloneSteps(of: marketplaces)

    #expect(await Self.cloneSteps(of: marketplaces).isEmpty)
  }

  /// The first model choice of a host with no default profile in its
  /// marketplace layer is `small` (D203 (d)).
  @Test func theFallbackWithNoMarketplaceProfileIsSmall() async throws {
    let folders = try Self.makeSettingsFolders(
      configYAML: "tools:\n  skills:\n    marketplaces: []\n")

    let name = await ProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == DefaultProfiles.smallestName)
  }

  /// The first model choice reads the default profiles of the marketplace
  /// layer: where each one fits, the choice is `large`.
  @Test func theFallbackReadsTheMarketplaceProfiles() async throws {
    let folders = try Self.makeSettingsFolders(configYAML: ProfileMarketplaceFixture.toolsYAML())

    let name = await ProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == DefaultProfiles.largestName)
  }
}
