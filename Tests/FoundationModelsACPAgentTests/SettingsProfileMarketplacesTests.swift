import CGitConfigIsolation
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsSkills
import Synchronization
import Testing
import Marketplace

@testable import FoundationModelsACPAgent

/// The marketplace layer of the profiles (D226): the `profiles` folder of
/// each marketplace of the merged list, and the first clone that the first
/// model choice waits for.
///
/// No test uses the network: a local folder marketplace is read directly,
/// and a git marketplace is a local repository behind a `file://` URL.
@Suite struct SettingsProfileMarketplacesTests {
  /// The dotfolder name of the settings folders of each test.
  static let dotfolderName = "profile-marketplaces-test"

  /// The branch of the local git marketplace.
  static let branch = ToolsConfiguration.defaultMarketplaceRef

  /// The scheme of a local marketplace URL.
  static let fileScheme = "file://"

  /// The skills folder of a marketplace repository: the layer root of a
  /// local folder marketplace with no `path`.
  static let skillsFolderName = "skills"

  /// The subfolder that the `path` of a local folder marketplace names.
  static let libraryFolderName = "library"

  /// The profile file of the local git marketplace.
  static let gitProfileFileName = "small.yaml"

  /// A host that opened the stores of a launch and starts no agent ends them with ``LaunchStores/close()``:
  /// the lease of a launch store is gone, and a second call, or a call after the stop of the table, is safe.
  @Test func theLaunchStoresCloseOnceAndAgainWithNoHarm() async throws {
    let folders = try Self.makeSettingsFolders(configYAML: "")
    let stores = Self.makeLaunchStores(over: folders)
    let folder = makeResolvedDirectory(label: "launch-stores-close")
    _ = await stores.marketplaceStores.launchStore(of: folder)
    #expect(await stores.marketplaceStores.leaseCount(of: folder) == 1)

    await stores.close()
    #expect(await stores.marketplaceStores.leaseCount(of: folder) == 0)
    await stores.close()
    await stores.marketplaceStores.stop()
    #expect(await stores.marketplaceStores.leaseCount(of: folder) == 0)
  }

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

  /// The format file that Extras writes in each snapshot. Extras keeps
  /// the name internal. A snapshot with no format file is in the old
  /// format.
  static let snapshotFormatFileName = ".snapshot-format"

  /// A local git marketplace and the configuration that names it.
  struct GitMarketplace {
    /// The folder of the repository.
    let repository: URL

    /// The `config.yaml` text whose one marketplace is the repository.
    let configYAML: String
  }

  /// Makes a local git marketplace on ``branch`` that holds one profile
  /// file, `profiles/small.yaml`.
  ///
  /// - Returns: The repository and its configuration.
  /// - Throws: The folder creation, the write, or a git command error.
  static func makeGitMarketplace() async throws -> GitMarketplace {
    let repository = makeResolvedDirectory(label: "ProfileMarketplacesTests-repo")
      .appendingPathComponent("skills.git", isDirectory: true)
    try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
    try await GitVerbSupport.makeRepository(in: repository, branch: branch)
    try await GitVerbSupport.commitFile(
      named: "\(ProfileFile.folderName)/\(gitProfileFileName)", text: "standard:\n  - mlx-community/Qwen3-4B-4bit\nrequires: \"0.1.0\"\n",
      message: "add a profile", in: repository)
    return GitMarketplace(
      repository: repository,
      configYAML: """
        tools:
          marketplaces:
            - url: \(fileScheme)\(repository.path)
              ref: \(branch)
        """)
  }

  /// Makes a local git marketplace on ``branch`` that holds one profile
  /// file, `profiles/small.yaml`.
  ///
  /// - Returns: The `config.yaml` text whose one marketplace is the
  ///   repository.
  /// - Throws: The folder creation, the write, or a git command error.
  static func makeGitMarketplaceConfig() async throws -> String {
    try await makeGitMarketplace().configYAML
  }

  /// Makes the snapshot of a `profiles` folder look as an older writer of
  /// Extras wrote it: no format file and no `profiles` folder.
  ///
  /// - Parameter profilesFolder: The `profiles` folder of the layer: a
  ///   path through the `current` link of the marketplace.
  /// - Throws: The error of a delete.
  static func makeOldFormat(profilesFolder: URL) throws {
    let snapshot = profilesFolder.deletingLastPathComponent().resolvingSymlinksInPath()
    for name in [snapshotFormatFileName, ProfileFile.folderName] {
      try FileManager.default.removeItem(at: snapshot.appendingPathComponent(name))
    }
  }

  /// Makes the stores of a launch over settings folders, with no watch of a folder.
  ///
  /// - Parameters:
  ///   - folders: The settings folders.
  ///   - transport: The git transport of the marketplace stores. The default is the transport
  ///     of the host.
  /// - Returns: The stores. The caller stops them with ``stop(_:)``.
  static func makeLaunchStores(
    over folders: SettingsFolders,
    transport: any GitTransport = SettingsProfileMarketplaces.makeTransport()
  ) -> LaunchStores {
    LaunchStores(
      settingsFolders: folders, secretStore: nil, watchService: nil, transport: transport)
  }

  /// Stops the marketplace stores and the watch of the settings of a launch.
  ///
  /// - Parameter stores: The stores of the launch.
  static func stop(_ stores: LaunchStores) async {
    await stores.close()
  }

  /// Runs the sync at launch of a list and gives each step of its store.
  ///
  /// - Parameters:
  ///   - marketplaces: The layer.
  ///   - cwd: The working directory, or `nil` (the default) for the user level.
  /// - Returns: The steps of the store, in order.
  static func cloneSteps(
    of marketplaces: SettingsProfileMarketplaces, cwd: URL? = nil
  ) async -> [ProfileMarketplaceProgress] {
    let steps = Mutex<[ProfileMarketplaceProgress]>([])
    let launch = MarketplaceLaunchSync { step in
      if case .sync(let progress) = step {
        steps.withLock { $0.append(progress) }
      }
    }
    let stores = makeLaunchStores(over: marketplaces.settingsFolders)
    await marketplaces.syncAtLaunch(cwd: cwd, launch: launch, stores: stores.marketplaceStores)
    await stop(stores)
    return steps.withLock { $0 }
  }

  // MARK: - The list and the folders

  /// The list of the user level is the merged `tools.marketplaces`.
  @Test func theSourcesAreTheMergedList() throws {
    let folders = try Self.makeSettingsFolders(configYAML: ProfileMarketplaceFixture.toolsYAML())

    #expect(
      SettingsProfileMarketplaces(settingsFolders: folders).sources(cwd: nil)
        == [ProfileMarketplaceFixture.source])
  }

  /// The folder of a local folder marketplace is its `profiles` folder.
  @Test func theFolderOfALocalMarketplaceIsItsProfilesFolder() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")

    let found = SettingsProfileMarketplaces(settingsFolders: folders).folders(
      of: [ProfileMarketplaceFixture.source])

    #expect(
      found.map(\.standardizedFileURL.path) == [
        ProfileMarketplaceFixture.folder.appendingPathComponent("profiles").standardizedFileURL.path
      ])
  }

  /// A local folder marketplace with no `path` in the layout of a
  /// marketplace repository: its layer root is its `skills` folder, but its
  /// `profiles` folder is at the root of the folder, beside `skills`.
  @Test func aLocalMarketplaceWithNoPathHasItsProfilesBesideItsSkills() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")
    let marketplace = makeResolvedDirectory(label: "ProfileMarketplacesTests-layout")
    try FileManager.default.createDirectory(
      at: marketplace.appendingPathComponent(Self.skillsFolderName, isDirectory: true),
      withIntermediateDirectories: true)

    let found = SettingsProfileMarketplaces(settingsFolders: folders).folders(
      of: [MarketplaceSource(Self.fileScheme + marketplace.path)])

    #expect(
      found.map(\.standardizedFileURL.path) == [
        marketplace.appendingPathComponent(ProfileFile.folderName).standardizedFileURL.path
      ])
  }

  /// A local folder marketplace with a `path` has its `profiles` folder in
  /// the folder that the `path` names.
  @Test func aLocalMarketplaceWithAPathHasItsProfilesInThePathFolder() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")
    let marketplace = makeResolvedDirectory(label: "ProfileMarketplacesTests-path")
    let library = marketplace.appendingPathComponent(Self.libraryFolderName, isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)

    let found = SettingsProfileMarketplaces(settingsFolders: folders).folders(
      of: [MarketplaceSource(Self.fileScheme + marketplace.path, path: Self.libraryFolderName)])

    #expect(
      found.map(\.standardizedFileURL.path) == [
        library.appendingPathComponent(ProfileFile.folderName).standardizedFileURL.path
      ])
  }

  /// The marketplace with the highest precedence, the last of the list,
  /// comes first.
  @Test func theLastMarketplaceComesFirst() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")
    let other = makeResolvedDirectory(label: "ProfileMarketplacesTests-other")

    let found = SettingsProfileMarketplaces(settingsFolders: folders).folders(
      of: [ProfileMarketplaceFixture.source, MarketplaceSource(Self.fileScheme + other.path)])

    #expect(found.first?.deletingLastPathComponent().lastPathComponent == other.lastPathComponent)
  }

  /// An empty list has no folder.
  @Test func anEmptyListHasNoFolder() throws {
    let folders = try Self.makeSettingsFolders(configYAML: "{}\n")

    #expect(SettingsProfileMarketplaces(settingsFolders: folders).folders(of: []).isEmpty)
  }

  // MARK: - The first clone

  /// A local folder marketplace needs no clone, thus the first clone makes
  /// no step.
  @Test func aLocalMarketplaceNeedsNoClone() async throws {
    let folders = try Self.makeSettingsFolders(configYAML: ProfileMarketplaceFixture.toolsYAML())

    #expect(await Self.cloneSteps(of: SettingsProfileMarketplaces(settingsFolders: folders)).isEmpty)
  }

  /// A git marketplace with no snapshot is cloned: the first step names
  /// the marketplace, and the last step tells that the store installed a
  /// snapshot.
  @Test func aMissingGitMarketplaceIsClonedWithItsSteps() async throws {
    let folders = try await Self.makeSettingsFolders(configYAML: Self.makeGitMarketplaceConfig())

    let steps = await Self.cloneSteps(of: SettingsProfileMarketplaces(settingsFolders: folders))

    #expect(steps.count == 2)
    #expect(steps.first.map { if case .cloning = $0 { true } else { false } } == true)
    #expect(
      steps.last.map { if case .finished(.updated) = $0 { true } else { false } } == true)
  }

  /// The launch in a folder with a project list syncs that list, and gives its
  /// profiles. The data of the user list does not change. With an empty project
  /// list, the launch syncs nothing.
  @Test func theLaunchSyncsTheProjectListInItsOwnData() async throws {
    let folders = try Self.makeSettingsFolders(
      configYAML: try await Self.makeGitMarketplaceConfig() + "\n      alias: of-the-user\n")
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    let project = makeResolvedDirectory(label: "ProfileMarketplacesTests-project")
    let root = project.appendingPathComponent(".\(Self.dotfolderName)", isDirectory: true)
    try ConfigFileFixture.write("tools:\n  marketplaces: []\n", in: root)
    #expect(marketplaces.sources(cwd: project) == [])
    #expect(await Self.cloneSteps(of: marketplaces, cwd: project).isEmpty)

    let marketplace = try await Self.makeGitMarketplace()
    try ConfigFileFixture.write(marketplace.configYAML + "\n      alias: of-the-project\n", in: root)
    let steps = await Self.cloneSteps(of: marketplaces, cwd: project)

    let head = try await MarketplaceStoreTableTests.head(of: marketplace.repository)
    #expect(
      steps == [
        .cloning(ids: ["of-the-project"]),
        .finished(.updated(id: "of-the-project", from: nil, to: head)),
      ])
    let entries = ProfileLayers(settingsFolders: folders).list(cwd: project)
    #expect(entries.map(\.marketplaceId) == ["of-the-project"])
    #expect(ProfileLayers(settingsFolders: folders).list(cwd: nil).isEmpty)
    #expect(
      MarketplaceStore.listings(
        of: marketplaces.sources(cwd: nil), cacheDirectory: folders.home.skillsMarketplaceCacheDirectory
      ).map(\.currentSha) == [nil])
  }

  /// A project list with the same fields as the user list gives the profiles of the
  /// snapshot of the user before its first sync, and a list with other fields
  /// gives none.
  @Test func aNewProjectListGivesTheSnapshotOfTheUserForEqualFields() async throws {
    let marketplace = try await Self.makeGitMarketplace()
    let folders = try Self.makeSettingsFolders(configYAML: marketplace.configYAML)
    #expect(await Self.cloneSteps(of: SettingsProfileMarketplaces(settingsFolders: folders)).count == 2)
    let project = makeResolvedDirectory(label: "ProfileMarketplacesTests-equal")
    let root = project.appendingPathComponent(".\(Self.dotfolderName)", isDirectory: true)

    try ConfigFileFixture.write(marketplace.configYAML, in: root)
    let equal = ProfileLayers(settingsFolders: folders).names(cwd: project)
    try ConfigFileFixture.write(
      marketplace.configYAML.replacingOccurrences(of: "ref: \(Self.branch)", with: "ref: other"), in: root)
    let other = ProfileLayers(settingsFolders: folders).names(cwd: project)

    #expect(equal == ["small"])
    #expect(other == [])
  }

  /// A sync that replaces a snapshot between the read of the layers and the read of
  /// the files does not hide a profile: the read runs one more time.
  @Test func aSnapshotThatGoesAwayDuringTheReadIsReadAgain() throws {
    let folders = try Self.makeSettingsFolders(configYAML: ProfileMarketplaceFixture.toolsYAML())
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    let gone = MarketplaceLayer(
      layer: DotfolderStack.Layer(
        source: .marketplace,
        root: makeResolvedDirectory(label: "ProfileMarketplacesTests-gone")
          .appendingPathComponent("gone", isDirectory: true)),
      provenance: MarketplaceProvenance(
        id: ProfileMarketplaceFixture.marketplaceId, url: ProfileMarketplaceFixture.source.url))
    var reads = [[gone]]

    let entries = ProfileLayers(settingsFolders: folders).marketplaceEntries {
      reads.popLast() ?? marketplaces.layers(of: [ProfileMarketplaceFixture.source], projectRoot: nil)
    }

    #expect(entries.map(\.name) == ProfileMarketplaceFixture.profileNames)
  }

  /// After the first clone, the `profiles` folder of a git marketplace is
  /// the `profiles` folder of its snapshot, and it holds the profile file
  /// of the repository.
  @Test func aClonedGitMarketplaceGivesTheProfilesOfItsSnapshot() async throws {
    let folders = try await Self.makeSettingsFolders(configYAML: Self.makeGitMarketplaceConfig())
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    _ = await Self.cloneSteps(of: marketplaces)

    let found = try #require(marketplaces.folders(of: marketplaces.sources(cwd: nil)).first)

    #expect(
      FileManager.default.fileExists(
        atPath: found.appendingPathComponent(Self.gitProfileFileName).path))
  }

  /// After the first clone, a second call makes no step: the snapshot is on
  /// the disk.
  @Test func aClonedMarketplaceIsNotClonedAgain() async throws {
    let folders = try await Self.makeSettingsFolders(configYAML: Self.makeGitMarketplaceConfig())
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    _ = await Self.cloneSteps(of: marketplaces)

    #expect(await Self.cloneSteps(of: marketplaces).isEmpty)
  }

  /// An install whose snapshot an older writer of Extras wrote has no
  /// `profiles` folder. The launch (the first model choice) writes the
  /// snapshot again from the cached repository, with no network: the
  /// remote is gone, and the profiles are there after the launch.
  @Test func anOldFormatSnapshotGivesItsProfilesAfterTheLaunchWithNoNetwork() async throws {
    let marketplace = try await Self.makeGitMarketplace()
    let folders = try Self.makeSettingsFolders(configYAML: marketplace.configYAML)
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    _ = await Self.cloneSteps(of: marketplaces)
    let profilesFolder = try #require(marketplaces.folders(of: marketplaces.sources(cwd: nil)).first)
    try Self.makeOldFormat(profilesFolder: profilesFolder)
    try FileManager.default.removeItem(at: marketplace.repository)

    let stores = Self.makeLaunchStores(over: folders)
    _ = await marketplaces.firstModelChoice(
      cwd: nil, using: ProfileFitStub.allFit, launch: MarketplaceLaunchSync(),
      stores: stores.marketplaceStores)
    await Self.stop(stores)

    #expect(
      FileManager.default.fileExists(
        atPath: profilesFolder.appendingPathComponent(Self.gitProfileFileName).path))
  }

  /// A clone of a commit with no `profiles` folder moves to the remote head
  /// at the next launch, and gives the profiles of the head. The update is a
  /// step of the launch.
  @Test func aStaleCloneMovesToTheRemoteHeadAtLaunch() async throws {
    let repository = makeResolvedDirectory(label: "ProfileMarketplacesTests-stale")
      .appendingPathComponent("skills.git", isDirectory: true)
    try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
    try await GitVerbSupport.makeRepository(in: repository, branch: Self.branch)
    try await GitVerbSupport.commitFile(
      named: "README.md", text: "No profiles yet.\n", message: "start", in: repository)
    let folders = try Self.makeSettingsFolders(
      configYAML: """
        tools:
          marketplaces:
            - url: \(Self.fileScheme)\(repository.path)
              ref: \(Self.branch)
        """)
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    _ = await Self.cloneSteps(of: marketplaces)
    let profilesFolder = try #require(
      marketplaces.folders(of: marketplaces.sources(cwd: nil)).first)
    let profileFile = profilesFolder.appendingPathComponent(Self.gitProfileFileName)
    #expect(!FileManager.default.fileExists(atPath: profileFile.path))
    try await GitVerbSupport.commitFile(
      named: "\(ProfileFile.folderName)/\(Self.gitProfileFileName)",
      text: "standard:\n  - mlx-community/Qwen3-4B-4bit\nrequires: \"0.1.0\"\n",
      message: "add a profile", in: repository)

    let steps = await Self.cloneSteps(of: marketplaces)

    #expect(steps.count == 1)
    #expect(steps.first.map { if case .finished(.updated) = $0 { true } else { false } } == true)
    #expect(FileManager.default.fileExists(atPath: profileFile.path))
  }

  /// When the remote is gone, the launch keeps the clone that the machine
  /// has, and reports the failure with the kept version: the host can tell
  /// why the profiles are not current.
  @Test func aLaunchWithNoRemoteKeepsTheCloneAndReportsTheFailure() async throws {
    let marketplace = try await Self.makeGitMarketplace()
    let folders = try Self.makeSettingsFolders(configYAML: marketplace.configYAML)
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    _ = await Self.cloneSteps(of: marketplaces)
    let profilesFolder = try #require(
      marketplaces.folders(of: marketplaces.sources(cwd: nil)).first)
    try FileManager.default.removeItem(at: marketplace.repository)

    let steps = await Self.cloneSteps(of: marketplaces)

    #expect(steps.count == 1)
    guard case .finished(.failed(_, let error, let keptVersion, _)) = steps.first else {
      Issue.record("The launch gave no failure: \(steps)")
      return
    }
    #expect(!error.isEmpty)
    #expect(keptVersion != nil)
    #expect(
      FileManager.default.fileExists(
        atPath: profilesFolder.appendingPathComponent(Self.gitProfileFileName).path))
  }

  /// A store of the agent reads no git config file of the user or of the
  /// system: the search path of each config level is empty. In the App
  /// Sandbox, the read of `~/.gitconfig` failed each remote read.
  @Test func theStoreReadsNoGitConfigFile() async throws {
    let folders = try await Self.makeSettingsFolders(configYAML: Self.makeGitMarketplaceConfig())
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)
    _ = marketplaces.folders(of: marketplaces.sources(cwd: nil))

    #expect(SettingsProfileMarketplaces.gitConfigIsolation == 0)
    for level in Self.gitConfigLevels {
      var buffer = [CChar](repeating: 1, count: Self.searchPathBufferSize)
      let length = fmacp_git_config_search_path(level, &buffer, UInt(buffer.count))
      #expect(length == 0, "level \(level)")
    }
  }

  /// The `git_config_level_t` values of libgit2 that have a search path:
  /// program data, system, XDG and global.
  static let gitConfigLevels: [Int32] = [1, 2, 3, 4]

  /// The size of the buffer of a read of a search path.
  static let searchPathBufferSize = 4096
}
