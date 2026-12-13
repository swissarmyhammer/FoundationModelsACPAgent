import FolderWatch
import FolderWatchTestSupport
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
    ///   - factsWatcher: The folder watcher through which each endpoint watches the facts file of
    ///     the user, or `nil` (the default) for no watch of the file.
    /// - Throws: The error of the settings.
    init(
      label: String, user: [MarketplaceSource], transport: any GitTransport = SettingsProfileMarketplaces.makeTransport(),
      factsWatcher: FolderWatcher? = nil
    ) async throws {
      settings = try SettingsGraphFixture(label: label)
      cache = makeResolvedDirectory(label: "MarketplaceStoreTableTests-\(label)-cache")
      table = Self.makeTable(
        settings: settings.store, settingsFolders: settings.settingsFolders, cache: cache,
        transport: transport, factsWatcher: factsWatcher)
      try await SettingsMarketplaceSourceStorage(store: settings.store).saveSources(user)
    }

    /// Makes a table over a cache.
    ///
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - settingsFolders: The settings folders, whose user layer holds the facts file.
    ///   - cache: The marketplace cache.
    ///   - transport: The git transport.
    ///   - factsWatcher: The folder watcher through which each endpoint watches the facts file,
    ///     or `nil` for no watch of the file.
    /// - Returns: The table.
    static func makeTable(
      settings: SettingsStore, settingsFolders: SettingsFolders, cache: URL,
      transport: any GitTransport = SettingsProfileMarketplaces.makeTransport(), factsWatcher: FolderWatcher?
    ) -> MarketplaceStoreTable {
      MarketplaceStoreTable(
        settings: settings,
        user: SettingsProfileMarketplaces.makeLiveStore(
          over: MarketplaceRegistry(storage: SettingsMarketplaceSourceStorage(store: settings)),
          cacheDirectory: cache, environment: [:],
          stack: factsWatcher == nil
            ? DotfolderStack(layers: []) : SettingsProfileMarketplaces.factsStack(of: settingsFolders),
          fetchTimeout: .seconds(ToolsConfiguration.defaultMarketplaceFetchTimeoutSeconds),
          transport: transport),
        watchService: factsWatcher.map(HostDotfolderWatch.service(over:)) ?? HostDotfolderWatch.shared)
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
        marketplaceStores: table, agentConflictVersions: InertConflictVersionSource(),
        personNoticeSink: DroppingPersonNoticeSink())
    }

    /// Stops the table and the watch of the settings.
    func stop() async {
      await table.stop()
      await settings.store.stopWatching()
    }
  }

  /// A git transport whose remote can stop to answer. A call then waits for
  /// ``answer()`` and does not see a cancel, as `git_remote_connect` does with the
  /// stream of libgit2 on a server that sends nothing.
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
      return try await SettingsProfileMarketplaces.makeTransport().remoteHead(url: url, ref: ref, credentials: credentials)
    }

    func fetch(
      url: String, revision: String, intoBareRepository repositoryURL: URL,
      credentials: (@Sendable (URL) async -> MarketplaceCredential?)?
    ) async throws -> String {
      await waitForAnswer()
      return try await SettingsProfileMarketplaces.makeTransport().fetch(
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
  /// - Returns: The source.
  static func source(of repository: URL) -> MarketplaceSource {
    MarketplaceSource(
      SkillsMarketplaceTests.fileURLPrefix + repository.path,
      ref: SkillsMarketplaceTests.marketplaceBranch)
  }

  /// Commits one more skill.
  ///
  /// - Parameters:
  ///   - name: The name of the skill.
  ///   - repository: The repository.
  /// - Returns: The new head.
  /// - Throws: The error of git.
  static func commitSkill(named name: String, in repository: URL) async throws -> String {
    try await GitVerbSupport.commitFile(
      named: "skills/\(name)/SKILL.md", text: SkillsMarketplaceTests.document(named: name),
      message: "add \(name)", in: repository)
    return try await head(of: repository)
  }

  /// The head of a repository.
  ///
  /// - Parameter repository: The repository.
  /// - Returns: The commit.
  /// - Throws: The error of git.
  static func head(of repository: URL) async throws -> String {
    try await GitVerbSupport.gitOutput(["rev-parse", "HEAD"], in: repository)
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
    await TestWait.guarding("the layers of the session have the value") {
      for await _ in updates where isComplete(lease) {
        return
      }
    }
  }

  /// Waits until the skills of a session have a skill. The wait has no time limit.
  ///
  /// - Parameters:
  ///   - name: The name of the skill.
  ///   - updates: The command sets of the registry, from before the change.
  /// - Returns: `true` when the skill came, and `false` when the stream ended.
  static func waitForSkill(named name: String, in updates: AsyncStream<[SlashCommand]>) async
    -> Bool
  {
    await TestWait.guarding("the skill \(name) comes to the registry") {
      for await commands in updates where commands.map(\.name).contains(name) {
        return true
      }
      return false
    }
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

    try await fixture.settings.store.clear(
      at: MarketplacesSettingKey.keyPath, level: .session(folder))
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

  // MARK: - A running session

  /// A write of the facts file of the user by another store over the same home reaches the
  /// change feed of a running session (card `^p6r30tk`): the endpoint of the folder watches the
  /// file through the user layer of the configuration and the dotfolder watch service.
  @Test func aWriteOfTheFactsFileByAnotherStoreReachesARunningSession() async throws {
    let events = GivenFolderEvents()
    let markers = Task {
      while let folder = await events.nextMarker() {
        events.give(markerOf: URL(fileURLWithPath: folder, isDirectory: true))
      }
    }
    let watcher = FolderWatcher(events: events, groupingLatency: .nanoseconds(1), clock: GivenClock())
    let fixture = try await Fixture(
      label: "facts", user: [try Self.makeLocalMarketplace(named: "facts")], factsWatcher: watcher)
    let layerRoot = fixture.settings.settingsFolders.userConfigurationLayer.root
    try FileManager.default.createDirectory(at: layerRoot, withIntermediateDirectories: true)
    let lease = await fixture.start(fixture.settings.firstDirectory)
    await Self.wait(for: lease) { !Self.ids(of: $0).isEmpty }
    let id = try #require(Self.ids(of: lease).first)
    let endpoint = try #require(try lease.endpoint?.get())
    await Self.waitUntilLive(layerRoot, in: watcher)
    let cursor = try #require(
      try GraphQLReply(
        await endpoint.execute(query: "{ cursor }", variables: [:], operationName: nil, viewer: nil)
      ).data?["cursor"] as? String)
    var changes = try await endpoint.subscribe(
      query: #"subscription { changes(after: "\#(cursor)") { changed } }"#, variables: [:],
      operationName: nil, viewer: nil
    ).makeAsyncIterator()

    try CatalogItemFacts(layerRoot: layerRoot, nouns: MarketplacesGraph.endpointName)
      .setEnabled(false, of: id)
    events.give(
      changeAt: CatalogItemFacts.fileURL(layerRoot: layerRoot, nouns: MarketplacesGraph.endpointName))

    let change = try GraphQLReply(
      try #require(try await changes.nextWithDeadline("the next element of changes"))
    ).object("changes")
    #expect(change["changed"] as? [String] == [id])
    markers.cancel()
    await fixture.stop()
  }

  /// Waits until the watch of `folder` is live in `watcher`: an event of the folder itself proved
  /// the stream.
  ///
  /// - Parameters:
  ///   - folder: The watched folder.
  ///   - watcher: The folder watcher.
  static func waitUntilLive(_ folder: URL, in watcher: FolderWatcher) async {
    let path = folder.standardizedFileURL.path
    await TestWait.guarding("the watch of \(path) is live") {
      for await states in watcher.stateChanges()
      where states.contains(where: { $0.key.standardizedFileURL.path == path && $0.value == .live })
      {
        return
      }
    }
  }

  /// A marketplace that the list of the user gets after the start gives its skill to
  /// the running session.
  @Test func anAddedMarketplaceReachesARunningSession() async throws {
    let repository = try await SkillsMarketplaceTests.makeMarketplaceRepository()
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
    let repository = try await SkillsMarketplaceTests.makeMarketplaceRepository()
    let fixture = try await Fixture(label: "sync", user: [Self.source(of: repository)])
    let skills = await ToolCatalog.makeSkillsSource(context: try await fixture.makeContext())
    #expect(skills.registry.metadata().map(\.id).contains(SkillsMarketplaceTests.skillName))
    let updates = try #require(skills.registry.commandUpdates)
    _ = try await Self.commitSkill(named: "later-skill", in: repository)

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
    let repository = try await SkillsMarketplaceTests.makeMarketplaceRepository()
    let list = [Self.source(of: repository)]
    let fixture = try await Fixture(
      label: "again-\(hasProjectList)", user: hasProjectList ? [] : list)
    let folder = fixture.settings.firstDirectory
    if hasProjectList {
      try await fixture.project(folder).saveSources(list)
    }
    let old = try await Self.head(of: repository)
    let first = await fixture.start(folder)
    #expect(Self.commits(of: first) == [old])
    let new = try await Self.commitSkill(named: "later-skill", in: repository)

    await fixture.start(folder).stop()
    await Self.wait(for: first) { Self.commits(of: $0) == [new] }

    #expect(Self.commits(of: first) == [new])
    await fixture.stop()
  }

  /// A remote that does not answer holds no later session start, no end of a session
  /// and no stop of the table, while the automatic pass of the session waits for it.
  @Test func aRemoteThatHangsDoesNotHoldASessionOrTheStop() async throws {
    let repository = try await SkillsMarketplaceTests.makeMarketplaceRepository()
    let transport = HangingTransport()
    let fixture = try await Fixture(
      label: "hang", user: [Self.source(of: repository)], transport: transport)
    let folder = fixture.settings.firstDirectory
    let old = try await Self.head(of: repository)
    let first = await fixture.start(folder)
    #expect(Self.commits(of: first) == [old])
    transport.hang()

    let second = await fixture.start(folder)
    var waiting = transport.waiting.makeAsyncIterator()
    try #require(await waiting.nextWithDeadline("the next element of waiting") != nil)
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

  // MARK: - The launch store

  /// The launch sync of a folder runs over the store that a session of the folder leases, so the
  /// launch and the sessions use one store for the folder.
  @Test func theLaunchStoreOfAFolderIsTheStoreOfItsSessions() async throws {
    let fixture = try await Fixture(label: "launch-folder", user: [])
    let folder = fixture.settings.firstDirectory

    let launch = await fixture.table.launchStore(of: folder)
    let session = await fixture.start(folder)

    #expect(launch as AnyObject === session.store)
    await fixture.stop()
  }

  /// The last lease of a session does not end the store that the launch holds: a sync that a
  /// person skipped continues in the background, and only the stop of the table ends it.
  @Test func theLaunchHoldsTheStoreOfItsFolderUntilTheTableStops() async throws {
    let fixture = try await Fixture(label: "launch-held", user: [])
    let folder = fixture.settings.firstDirectory
    let launch = await fixture.table.launchStore(of: folder)
    let session = await fixture.start(folder)

    await session.stop()
    let next = await fixture.start(folder)

    #expect(launch as AnyObject === next.store)
    await fixture.stop()
  }

  /// The launch sync of no folder runs over the store of the user list, which each folder with no
  /// project list uses.
  @Test func theLaunchStoreOfNoFolderIsTheStoreOfTheUserList() async throws {
    let fixture = try await Fixture(label: "launch-user", user: [])

    let launch = await fixture.table.launchStore(of: nil)

    #expect(launch as AnyObject === fixture.table.user)
    await fixture.stop()
  }
}
