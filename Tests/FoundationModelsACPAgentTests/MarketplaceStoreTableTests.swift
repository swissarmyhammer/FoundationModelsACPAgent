import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The marketplace stores of the agent: one store for the list of the user, and
/// one store for each working directory (D249). A project list replaces the list
/// of the user in its folder only.
@Suite(.closesHarnesses) struct MarketplaceStoreTableTests {
  // MARK: - Fixtures

  /// The settings, the table and the local marketplaces of one test.
  struct Fixture {
    /// The settings store and the two working directories.
    let settings: SettingsGraphFixture

    /// The marketplace cache.
    let cache: URL

    /// The table under test.
    let table: MarketplaceStoreTable

    /// Makes the settings and the table.
    ///
    /// - Parameters:
    ///   - label: The label of the temporary folders.
    ///   - user: The list of the user.
    ///   - transport: The git transport of the table.
    /// - Throws: The error of the settings.
    init(
      label: String, user: [MarketplaceSource], transport: any GitTransport = LibGit2Transport()
    ) async throws {
      settings = try SettingsGraphFixture(label: label)
      cache = makeResolvedDirectory(label: "MarketplaceStoreTableTests-\(label)-cache")
      table = Self.makeTable(settings: settings.store, cache: cache, transport: transport)
      try await SettingsMarketplaceSourceStorage(store: settings.store).saveSources(user)
    }

    /// Makes a table over a cache.
    ///
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - cache: The marketplace cache.
    ///   - transport: The git transport.
    /// - Returns: The table.
    static func makeTable(
      settings: SettingsStore, cache: URL, transport: any GitTransport = LibGit2Transport()
    ) -> MarketplaceStoreTable {
      MarketplaceStoreTable(
        settings: settings,
        user: ProfileMarketplaces.makeLiveStore(
          over: MarketplaceRegistry(storage: SettingsMarketplaceSourceStorage(store: settings)),
          cacheDirectory: cache, environment: [:], transport: transport))
    }

    /// The storage of the project list of a folder.
    ///
    /// - Parameter folder: The working directory.
    /// - Returns: The storage.
    func project(_ folder: URL) -> SettingsMarketplaceSourceStorage {
      SettingsMarketplaceSourceStorage(store: settings.store, level: .session(folder))
    }

    /// Takes and starts a lease, as a session does.
    ///
    /// - Parameter folder: The working directory.
    /// - Returns: The lease.
    func start(_ folder: URL) async -> MarketplaceLease {
      let lease = await table.lease(of: folder)
      await lease.start()
      return lease
    }

    /// Writes the `config.yaml` of a folder as a person does, and reads it again.
    ///
    /// - Parameters:
    ///   - yaml: The text.
    ///   - root: The folder of the file.
    /// - Throws: The error of the write.
    func writeByHand(_ yaml: String, in root: URL) async throws {
      try ConfigFileFixture.write(yaml, in: root)
      await settings.store.reload(ConfigCommandFixture.configURL(in: root))
    }

    /// Makes the context of a session over the table.
    ///
    /// - Returns: The context, in the first working directory.
    /// - Throws: The error of the profile.
    func makeContext() async throws -> CatalogContext {
      var configuration = StubProfileConfiguration.configuration
      configuration.tools.codeContext = .disabled
      return CatalogContext(
        workingDirectory: settings.firstDirectory, configuration: configuration,
        profile: try await makeStubProfile(
          cacheDirectory: makeResolvedDirectory(label: "MarketplaceStoreTableTests-models")),
        settingsFolders: settings.settingsFolders, mode: .open, environment: [:],
        marketplaceStores: table, agentConflictVersions: InertConflictVersionSource())
    }

    /// Stops the table and the watch of the settings.
    func stop() async {
      await table.stop()
      await settings.store.stopWatching()
    }
  }

  /// A git transport whose remote can stop to answer. A call then waits for
  /// ``answer()`` and does not see a cancel, as `git_remote_connect` does.
  final class HangingTransport: GitTransport {
    /// Gives one value for each call that waits.
    let waiting: AsyncStream<Void>

    /// The continuation of ``waiting``.
    private let calls: AsyncStream<Void>.Continuation

    /// The gate of the answer. It ends with ``answer()``.
    private let gate: AsyncStream<Void>

    /// The continuation of ``gate``.
    private let gateContinuation: AsyncStream<Void>.Continuation

    /// True after ``hang()``.
    private let hangs = Mutex(false)

    /// Makes a transport whose remote answers.
    init() {
      (waiting, calls) = AsyncStream.makeStream()
      (gate, gateContinuation) = AsyncStream.makeStream()
    }

    /// Lets each later call wait.
    func hang() {
      hangs.withLock { $0 = true }
    }

    /// Lets each call that waits continue.
    func answer() {
      gateContinuation.finish()
    }

    /// Waits for ``answer()`` when the remote does not answer.
    private func waitForAnswer() async {
      guard hangs.withLock({ $0 }) else {
        return
      }
      calls.yield()
      // A task of its own does not get the cancel of the caller.
      await Task { [gate] in for await _ in gate {} }.value
    }

    func remoteHead(
      url: String, ref: String, credentials: (@Sendable (URL) async -> MarketplaceCredential?)?
    ) async throws -> String {
      await waitForAnswer()
      return try await LibGit2Transport().remoteHead(url: url, ref: ref, credentials: credentials)
    }

    func fetch(
      url: String, revision: String, intoBareRepository repositoryURL: URL,
      credentials: (@Sendable (URL) async -> MarketplaceCredential?)?
    ) async throws -> String {
      await waitForAnswer()
      return try await LibGit2Transport().fetch(
        url: url, revision: revision, intoBareRepository: repositoryURL, credentials: credentials)
    }
  }

  /// Makes a local folder marketplace with one skill. It needs no fetch.
  ///
  /// - Parameter name: The name of the folder, which is the id of the marketplace.
  /// - Returns: The source.
  /// - Throws: The error of the write.
  static func makeLocalMarketplace(named name: String) throws -> MarketplaceSource {
    let folder = makeResolvedDirectory(label: "MarketplaceStoreTableTests-\(name)")
      .appendingPathComponent(name, isDirectory: true)
    try writeSkillFixture(
      id: "\(name)-skill", markdown: SkillsMarketplaceTests.document(named: "\(name)-skill"),
      under: folder.appendingPathComponent("skills", isDirectory: true))
    return MarketplaceSource(SkillsMarketplaceTests.fileURLPrefix + folder.path)
  }

  /// The source of a local git marketplace.
  ///
  /// - Parameters:
  ///   - repository: The repository.
  ///   - sha: The pinned commit, or `nil`.
  /// - Returns: The source.
  static func source(of repository: URL, sha: String? = nil) -> MarketplaceSource {
    var source = MarketplaceSource(
      SkillsMarketplaceTests.fileURLPrefix + repository.path,
      ref: SkillsMarketplaceTests.marketplaceBranch)
    source.sha = sha
    return source
  }

  /// Commits one more skill.
  ///
  /// - Parameters:
  ///   - name: The name of the skill.
  ///   - repository: The repository.
  /// - Returns: The new head.
  /// - Throws: The error of git.
  static func commitSkill(named name: String, in repository: URL) throws -> String {
    try GitVerbSupport.commitFile(
      named: "skills/\(name)/SKILL.md", text: SkillsMarketplaceTests.document(named: name),
      message: "add \(name)", in: repository)
    return try head(of: repository)
  }

  /// The head of a repository.
  ///
  /// - Parameter repository: The repository.
  /// - Returns: The commit.
  /// - Throws: The error of git.
  static func head(of repository: URL) throws -> String {
    try GitVerbSupport.gitOutput(["rev-parse", "HEAD"], in: repository)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The ids of the marketplaces that a session reads.
  ///
  /// - Parameter lease: The lease of the session.
  /// - Returns: The ids, in list order.
  static func ids(of lease: MarketplaceLease) -> [String] {
    lease.marketplaceLayers().map(\.provenance.id)
  }

  /// The commits of the marketplaces that a session reads.
  ///
  /// - Parameter lease: The lease of the session.
  /// - Returns: The commits, in list order.
  static func commits(of lease: MarketplaceLease) -> [String?] {
    lease.marketplaceLayers().map(\.provenance.sha)
  }

  /// Waits until the layers of a session have a value. The wait has no time limit.
  ///
  /// - Parameters:
  ///   - lease: The lease of the session.
  ///   - isComplete: Tells if the layers have the value.
  static func wait(for lease: MarketplaceLease, until isComplete: (MarketplaceLease) -> Bool) async {
    let updates = lease.layerUpdates
    guard !isComplete(lease) else {
      return
    }
    for await _ in updates where isComplete(lease) {
      return
    }
  }

  /// Waits until the skills of a session have a skill. The wait has no time limit.
  ///
  /// - Parameters:
  ///   - name: The name of the skill.
  ///   - updates: The command sets of the registry, from before the change.
  /// - Returns: `true` when the skill came, and `false` when the stream ended.
  static func waitForSkill(named name: String, in updates: AsyncStream<[SlashCommand]>) async -> Bool {
    for await commands in updates where commands.map(\.name).contains(name) {
      return true
    }
    return false
  }

  // MARK: - The list in force

  /// A project list replaces the list of the user in its folder only, and an empty
  /// project list turns the marketplaces off there. A folder with no list follows
  /// the list of the user.
  @Test func aProjectListReplacesTheUserListInItsFolderOnly() async throws {
    let first = try Self.makeLocalMarketplace(named: "first")
    let second = try Self.makeLocalMarketplace(named: "second")
    let fixture = try await Fixture(label: "replace", user: [first])
    let empty = makeResolvedDirectory(label: "MarketplaceStoreTableTests-empty")
    try await fixture.project(fixture.settings.firstDirectory).saveSources([second])
    try await fixture.project(empty).saveSources([])

    let project = await fixture.start(fixture.settings.firstDirectory)
    let follower = await fixture.start(fixture.settings.secondDirectory)
    let off = await fixture.start(empty)

    #expect(Self.ids(of: project) == ["second"])
    #expect(Self.ids(of: follower) == ["first"])
    #expect(Self.ids(of: off) == [])
    await fixture.stop()
  }

  /// A change of the list of the user reaches the folder with no project list, and a
  /// reset of the project list gives the list of the user again.
  @Test func theFolderFollowsTheListOfTheUser() async throws {
    let first = try Self.makeLocalMarketplace(named: "first")
    let second = try Self.makeLocalMarketplace(named: "second")
    let fixture = try await Fixture(label: "follow", user: [first])
    let folder = fixture.settings.firstDirectory
    try await fixture.project(folder).saveSources([])
    let lease = await fixture.start(folder)
    #expect(Self.ids(of: lease) == [])

    #expect(try await fixture.project(folder).resetSources() == [])
    await Self.wait(for: lease) { Self.ids(of: $0) == ["first"] }
    try await SettingsMarketplaceSourceStorage(store: fixture.settings.store)
      .saveSources([first, second])
    await Self.wait(for: lease) { Self.ids(of: $0) == ["first", "second"] }

    #expect(Self.ids(of: lease) == ["first", "second"])
    await fixture.stop()
  }

  // MARK: - A change by hand

  /// A change of the settings file by hand reaches the open session: the project
  /// file, and the file of the user.
  @Test func aChangeByHandReachesTheOpenSession() async throws {
    let first = try Self.makeLocalMarketplace(named: "first")
    let second = try Self.makeLocalMarketplace(named: "second")
    let fixture = try await Fixture(label: "hand", user: [first])
    let folder = fixture.settings.firstDirectory
    let root = try fixture.settings.sessionRoot(of: folder)
    let lease = await fixture.start(folder)
    #expect(Self.ids(of: lease) == ["first"])

    try await fixture.writeByHand(Self.yaml(of: [second]), in: root)
    await Self.wait(for: lease) { Self.ids(of: $0) == ["second"] }
    #expect(Self.ids(of: lease) == ["second"])
    try await fixture.writeByHand("", in: root)
    await Self.wait(for: lease) { Self.ids(of: $0) == ["first"] }
    #expect(Self.ids(of: lease) == ["first"])
    try await fixture.writeByHand(Self.yaml(of: [second, first]), in: try fixture.settings.userRoot)
    await Self.wait(for: lease) { Self.ids(of: $0) == ["second", "first"] }

    #expect(Self.ids(of: lease) == ["second", "first"])
    await fixture.stop()
  }

  /// A project file that does not load is an error and not "no list": the layers of
  /// the project list stay, and the list of the user does not replace them. A
  /// correction of the file applies.
  @Test func aFileThatDoesNotLoadIsAnErrorAndNotNoList() async throws {
    let first = try Self.makeLocalMarketplace(named: "first")
    let second = try Self.makeLocalMarketplace(named: "second")
    let fixture = try await Fixture(label: "damaged", user: [first])
    let folder = fixture.settings.firstDirectory
    let root = try fixture.settings.sessionRoot(of: folder)
    try await fixture.project(folder).saveSources([second])
    let lease = await fixture.start(folder)

    try await fixture.writeByHand("tools: [", in: root)
    await #expect(throws: SettingsLoadError.self) {
      try await fixture.project(folder).storedSources()
    }
    await #expect(throws: SettingsLoadError.self) { try await lease.store.load() }
    #expect(Self.ids(of: lease) == ["second"])
    let other = await fixture.start(folder)
    #expect(Self.ids(of: other) == ["second"])

    try await fixture.writeByHand(Self.yaml(of: [second, first]), in: root)
    await Self.wait(for: lease) { Self.ids(of: $0) == ["second", "first"] }
    #expect(Self.ids(of: lease) == ["second", "first"])
    await fixture.stop()
  }

  /// The `config.yaml` text of a list.
  ///
  /// - Parameter sources: The list.
  /// - Returns: The text.
  private static func yaml(of sources: [MarketplaceSource]) -> String {
    "tools:\n  marketplaces:\n" + sources.map { "    - url: \"\($0.url)\"\n" }.joined()
  }

  // MARK: - The data of each list

  /// Two folders with different lists of one repository keep their own version in
  /// the one cache, also after a restart: the pin of one folder does not change the
  /// version of the other folder.
  @Test func twoFoldersKeepTheirOwnVersion() async throws {
    let repository = try SkillsMarketplaceTests.makeMarketplaceRepository()
    let old = try Self.head(of: repository)
    let new = try Self.commitSkill(named: "second-skill", in: repository)
    let fixture = try await Fixture(label: "data", user: [])
    let (pinned, moving) = (fixture.settings.firstDirectory, fixture.settings.secondDirectory)
    try await fixture.project(pinned).saveSources([Self.source(of: repository, sha: old)])
    try await fixture.project(moving).saveSources([Self.source(of: repository)])
    let leases = [await fixture.start(pinned), await fixture.start(moving)]
    #expect(leases.map(Self.commits(of:)) == [[old], [new]])
    await fixture.table.stop()

    let newest = try Self.commitSkill(named: "third-skill", in: repository)
    let table = Fixture.makeTable(settings: fixture.settings.store, cache: fixture.cache)
    let restarted = [await table.lease(of: moving), await table.lease(of: pinned)]
    for lease in restarted {
      await lease.start()
    }

    #expect(restarted.map(Self.commits(of:)) == [[newest], [old]])
    await table.stop()
    await fixture.stop()
  }

  // MARK: - A running session

  /// A marketplace that the list of the user gets after the start gives its skill to
  /// the running session.
  @Test func anAddedMarketplaceReachesARunningSession() async throws {
    let repository = try SkillsMarketplaceTests.makeMarketplaceRepository()
    let fixture = try await Fixture(label: "added", user: [])
    let skills = await ToolCatalog.makeSkillsSource(context: try await fixture.makeContext())
    #expect(!skills.registry.metadata().map(\.id).contains(SkillsMarketplaceTests.skillName))
    let updates = try #require(skills.registry.commandUpdates)

    try await SettingsMarketplaceSourceStorage(store: fixture.settings.store)
      .saveSources([Self.source(of: repository)])

    #expect(await Self.waitForSkill(named: SkillsMarketplaceTests.skillName, in: updates))
    await skills.marketplaces?.stop()
    await skills.registry.stopWatching()
    await fixture.stop()
  }

  /// A sync of the store of the user gives the new skill to the running session of a
  /// folder with no project list.
  @Test func aSyncReachesARunningSession() async throws {
    let repository = try SkillsMarketplaceTests.makeMarketplaceRepository()
    let fixture = try await Fixture(label: "sync", user: [Self.source(of: repository)])
    let skills = await ToolCatalog.makeSkillsSource(context: try await fixture.makeContext())
    #expect(skills.registry.metadata().map(\.id).contains(SkillsMarketplaceTests.skillName))
    let updates = try #require(skills.registry.commandUpdates)
    _ = try Self.commitSkill(named: "later-skill", in: repository)

    let events = try await fixture.table.user.update()

    #expect(events.map { if case .updated = $0 { true } else { false } } == [true])
    #expect(await Self.waitForSkill(named: "later-skill", in: updates))
    await skills.marketplaces?.stop()
    await skills.registry.stopWatching()
    await fixture.stop()
  }

  /// A new session reads the remote heads again, also when the store of its list
  /// started for an earlier session: the store of the user, and the store of a
  /// project list. The end of the new session does not stop the pass.
  @Test(arguments: [false, true])
  func aNewSessionReadsTheRemoteHeadsAgain(hasProjectList: Bool) async throws {
    let repository = try SkillsMarketplaceTests.makeMarketplaceRepository()
    let list = [Self.source(of: repository)]
    let fixture = try await Fixture(
      label: "again-\(hasProjectList)", user: hasProjectList ? [] : list)
    let folder = fixture.settings.firstDirectory
    if hasProjectList {
      try await fixture.project(folder).saveSources(list)
    }
    let old = try Self.head(of: repository)
    let first = await fixture.start(folder)
    #expect(Self.commits(of: first) == [old])
    let new = try Self.commitSkill(named: "later-skill", in: repository)

    await fixture.start(folder).stop()
    await Self.wait(for: first) { Self.commits(of: $0) == [new] }

    #expect(Self.commits(of: first) == [new])
    await fixture.stop()
  }

  /// A remote that does not answer holds no later session start, no end of a session
  /// and no stop of the table, while the automatic pass of the session waits for it.
  @Test func aRemoteThatHangsDoesNotHoldASessionOrTheStop() async throws {
    let repository = try SkillsMarketplaceTests.makeMarketplaceRepository()
    let transport = HangingTransport()
    let fixture = try await Fixture(
      label: "hang", user: [Self.source(of: repository)], transport: transport)
    let folder = fixture.settings.firstDirectory
    let old = try Self.head(of: repository)
    let first = await fixture.start(folder)
    #expect(Self.commits(of: first) == [old])
    transport.hang()

    let second = await fixture.start(folder)
    var waiting = transport.waiting.makeAsyncIterator()
    try #require(await waiting.next() != nil)
    await second.stop()
    await fixture.table.stop()

    #expect(Self.commits(of: first) == [old])
    transport.answer()
    await fixture.stop()
  }

  // MARK: - The leases

  /// The sessions of one folder share one store. The last lease ends the store, and a
  /// second stop of one lease does not take the lease of another session. The store
  /// of the user stays: a session of a different folder still follows its list.
  @Test func theLastLeaseOfAFolderEndsItsStore() async throws {
    let first = try Self.makeLocalMarketplace(named: "first")
    let second = try Self.makeLocalMarketplace(named: "second")
    let fixture = try await Fixture(label: "lease", user: [first])
    let folder = fixture.settings.firstDirectory
    let one = await fixture.start(folder)
    let two = await fixture.start(folder)
    let other = await fixture.start(fixture.settings.secondDirectory)
    #expect(one.store === two.store)
    #expect(one.store !== other.store)
    let endpoints = try [one, two, other].map { try #require($0.endpoint).get() }
    #expect(endpoints.map(\.scope) == [.sessionFolder, .sessionFolder, .sessionFolder])
    #expect(endpoints[0] === endpoints[1])
    #expect(endpoints[0] !== endpoints[2])

    await one.stop()
    await one.stop()
    let three = await fixture.start(folder)
    #expect(three.store === two.store)
    await two.stop()
    await three.stop()
    let four = await fixture.start(folder)
    #expect(four.store !== three.store)
    await four.stop()

    try await SettingsMarketplaceSourceStorage(store: fixture.settings.store).saveSources([second])
    await Self.wait(for: other) { Self.ids(of: $0) == ["second"] }
    #expect(Self.ids(of: other) == ["second"])
    await fixture.stop()
  }
}
