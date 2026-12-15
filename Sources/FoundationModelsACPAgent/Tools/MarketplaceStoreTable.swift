import Foundation
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Synchronization

/// The marketplace layers that a session starts and stops. ``MarketplaceLease``
/// conforms; a test gives a store that records its calls.
public protocol SessionMarketplaceStore: MarketplaceLayerProviding {
  /// Fetches each source when necessary, and serves the layers.
  func start() async

  /// Stops the use of the layers by the session.
  func stop() async
}

/// Logs that a marketplace list does not load. The sessions then keep the layers of
/// the last good list.
///
/// - Parameter error: The load error.
private func logListFailure(_ error: any Error) {
  ACPAgentTelemetry.logger(.configuration).warning(
    "The marketplace list does not load. The marketplace layers do not change.",
    metadata: ACPAgentTelemetry.errorMetadata(error))
}

/// The use of the marketplaces of one working directory by one session.
///
/// The skills registry and the agent registry of the session read their
/// marketplace layers through the lease, and the `marketplaces` group of the
/// session has its endpoint. The sessions of one working directory share the
/// store and the endpoint.
final class MarketplaceLease: SessionMarketplaceStore, Sendable {
  /// The store of the working directory.
  let store: FolderMarketplaceStore

  /// The `marketplaces` endpoint over ``store``, the error of its schema builder,
  /// or `nil` for a catalog that has no agent.
  let endpoint: Result<MarketplacesGraph, any Error>?

  /// Starts the stores of the list in force.
  private let startStores: @Sendable () async throws -> Void

  /// Gives the lease back, or `nil` after ``stop()``. Thus a second stop does not
  /// take the lease of a different session.
  ///
  /// The closure is in a ``LockedAsyncAction`` box, never bare: a bare closure in a
  /// `Mutex` gets a new pair of thunks at each read, and the chain can overflow the
  /// stack when it is freed (note 76, card ^r6h19t5).
  private let release: Mutex<LockedAsyncAction<Void, Void>?>

  /// Makes a lease.
  ///
  /// - Parameters:
  ///   - store: The store of the working directory.
  ///   - endpoint: The endpoint over the store, or `nil` (the default).
  ///   - startStores: Starts the stores of the list in force.
  ///   - release: Gives the lease back.
  init(
    store: FolderMarketplaceStore, endpoint: Result<MarketplacesGraph, any Error>? = nil,
    startStores: @escaping @Sendable () async throws -> Void,
    release: @escaping @Sendable () async -> Void
  ) {
    self.store = store
    self.endpoint = endpoint
    self.startStores = startStores
    self.release = Mutex(LockedAsyncAction { (_: Void) in await release() })
  }

  /// Makes the lease of a catalog that has no agent, over a fixed list.
  ///
  /// The list is the project list of the working directory, thus its data in the
  /// cache is not the data of the USER list.
  ///
  /// - Parameters:
  ///   - sources: The list.
  ///   - workingDirectory: The working directory of the session.
  ///   - cacheDirectory: The skills marketplace cache.
  ///   - environment: The environment that names the read-only seed folder.
  ///   - fetchTimeout: The time limit of a fetch.
  convenience init(
    of sources: [MarketplaceSource], workingDirectory: URL, cacheDirectory: URL,
    environment: [String: String], fetchTimeout: Duration
  ) {
    let store = FolderMarketplaceStore(
      user: SettingsProfileMarketplaces.makeLiveStore(
        over: MarketplaceRegistry(storage: InMemoryMarketplaceSourceStorage()),
        cacheDirectory: cacheDirectory, environment: environment, stack: DotfolderStack(layers: []),
        fetchTimeout: fetchTimeout),
      project: InMemoryMarketplaceSourceStorage(sources: sources), projectRoot: workingDirectory)
    self.init(store: store, startStores: { try await store.start() }, release: { await store.stop() })
  }

  /// The layers of the list in force, lowest precedence first.
  ///
  /// - Returns: The layers.
  func marketplaceLayers() -> [MarketplaceLayer] {
    store.marketplaceLayers()
  }

  /// One value for each change of the layers.
  var layerUpdates: AsyncStream<Void> {
    store.layerUpdates
  }

  /// Starts the stores of the list in force. A list that does not load gives no
  /// layer, and a correction of the list starts its store.
  func start() async {
    do {
      try await startStores()
    } catch {
      logListFailure(error)
    }
  }

  /// Gives the lease back. The last lease of a working directory stops its
  /// store.
  func stop() async {
    let release = release.withLock { release in
      defer { release = nil }
      return release
    }
    await release?(())
  }
}

/// The marketplace stores of the agent: one `LiveMarketplaceStore` for the list
/// of the USER level, and one `FolderMarketplaceStore` for each working
/// directory that a session uses.
///
/// The key of a store is the folder and not the content of its list, because a
/// write in one project must not change a second project. The table makes no
/// selection between the two lists: `FolderMarketplaceStore` has the rules.
public actor MarketplaceStoreTable {
  /// The store and the endpoint of one working directory.
  private struct Entry {
    /// The store.
    let store: FolderMarketplaceStore

    /// The one endpoint over ``store``, or the error of its schema builder. One
    /// endpoint has one change log, thus each session of the folder shares it.
    let endpoint: Result<MarketplacesGraph, any Error>

    /// The task that reads the lists again after a change of a settings file. It follows the
    /// session level of the folder while it runs (``SettingsStore/startWatching(cwd:)``), and
    /// releases it at its end (card `^dbhyex5`).
    let follow: Task<Void, Never>

    /// The count of the open leases.
    var leases = 0

    /// True when the launch sync of the host holds one of the leases (``launchStore(of:)``).
    var isHeldByLaunch = false

    /// True after the first start of ``store``.
    var isStarted = false
  }

  /// The settings store of the agent.
  private let settings: SettingsStore

  /// The store of the USER list. Each folder store reads it.
  nonisolated let user: LiveMarketplaceStore

  /// The dotfolder watch service of the host, through which the endpoint of each folder watches
  /// the facts file of the stack of ``user``.
  private let watchService: DotfolderWatchService

  /// The entry of each working directory, by its standardized path.
  private var entries: [String: Entry] = [:]

  /// The count of the open leases of the store of a working directory, or `0` when the table
  /// holds no store of it. Only a test reads it, to find the holder of a watch of the folder.
  ///
  /// - Parameter workingDirectory: The working directory.
  /// - Returns: The count.
  func leaseCount(of workingDirectory: URL) -> Int {
    entries[workingDirectory.standardizedFileURL.path]?.leases ?? 0
  }

  /// True after the first start of ``user``.
  private var isUserStarted = false

  /// The automatic passes that run now. The table owns them, thus the end of one
  /// session does not stop the pass that a different session waits for.
  private var passes: [UUID: Task<Void, Never>] = [:]

  /// True after ``stop()``.
  private var isStopped = false

  /// Makes the table.
  ///
  /// - Parameters:
  ///   - settings: The settings store of the agent.
  ///   - user: The store of the USER list.
  ///   - watchService: The dotfolder watch service of the host.
  init(settings: SettingsStore, user: LiveMarketplaceStore, watchService: DotfolderWatchService) {
    self.settings = settings
    self.user = user
    self.watchService = watchService
  }

  /// Gives the marketplaces of a working directory to one session.
  ///
  /// - Parameter workingDirectory: The working directory of the session.
  /// - Returns: The lease. The session starts it and stops it.
  func lease(of workingDirectory: URL) -> MarketplaceLease {
    let key = workingDirectory.standardizedFileURL.path
    var entry = entries[key] ?? makeEntry(of: workingDirectory, key: key)
    entry.leases += 1
    entries[key] = entry
    let store = entry.store
    return MarketplaceLease(
      store: store, endpoint: entry.endpoint,
      startStores: { [weak self] in
        try await self?.start(store, of: workingDirectory, key: key)
      },
      release: { [weak self] in await self?.release(key) })
  }

  /// The store that the launch sync of the host runs over: the USER store for no working
  /// directory, and the store of the working directory else, the same store that a session of
  /// the folder leases (``lease(of:)``). Thus the launch and the sessions use one store for each
  /// list.
  ///
  /// The launch holds one lease of the folder until ``stop()``, because a sync that a person
  /// skipped continues in the background, and the store must stay for it.
  ///
  /// - Parameter workingDirectory: The working directory of the launch, or `nil` for the list
  ///   of the user level.
  /// - Returns: The store.
  func launchStore(of workingDirectory: URL?) -> any LaunchMarketplaceStore {
    guard let workingDirectory else {
      return user
    }
    let key = workingDirectory.standardizedFileURL.path
    var entry = entries[key] ?? makeEntry(of: workingDirectory, key: key)
    if !entry.isHeldByLaunch {
      entry.isHeldByLaunch = true
      entry.leases += 1
    }
    entries[key] = entry
    return entry.store
  }

  /// Starts the stores of the list in force for a new session.
  ///
  /// The first start of a store does its automatic pass, and the caller waits for
  /// it. For a store that has started, the automatic pass runs again in a task of
  /// the table. Thus each new session reads the remote heads again, and it does not
  /// wait for the network.
  ///
  /// - Parameters:
  ///   - store: The store of the working directory.
  ///   - workingDirectory: The working directory.
  ///   - key: The standardized path of the working directory.
  /// - Throws: The load error of one of the two lists.
  private func start(
    _ store: FolderMarketplaceStore, of workingDirectory: URL, key: String
  ) async throws {
    let wasStarted = entries[key]?.isStarted ?? false
    let wasUserStarted = isUserStarted
    entries[key]?.isStarted = true
    try await store.start()
    let usesUserList = try await startUserStore(for: workingDirectory)
    if usesUserList ? wasUserStarted : wasStarted {
      updateAutomatically(store)
    }
  }

  /// Runs the automatic pass of the list in force of a store in a task of the
  /// table. A load error of the list goes to the log.
  ///
  /// - Parameter store: The store.
  private func updateAutomatically(_ store: FolderMarketplaceStore) {
    guard !isStopped else {
      return
    }
    let id = UUID()
    passes[id] = Task { [weak self] in
      do {
        try await store.updateAutomatically()
      } catch {
        logListFailure(error)
      }
      await self?.endPass(id)
    }
  }

  /// Forgets an automatic pass that ended.
  ///
  /// - Parameter id: The id of the pass.
  private func endPass(_ id: UUID) {
    passes[id] = nil
  }

  /// Stops each folder store and the store of the USER list, and cancels each
  /// automatic pass.
  ///
  /// The cancel comes before the stop of the stores: a pass that did not ask its store
  /// yet then starts no fetch. The call does not wait for the end of a pass, because
  /// libgit2 does not see a cancel while a remote does not answer. Thus a remote that
  /// hangs does not hold the shutdown.
  func stop() async {
    guard !isStopped else { return }
    isStopped = true
    for pass in passes.values {
      pass.cancel()
    }
    let open = entries.values
    entries = [:]
    for entry in open {
      await Self.end(entry)
    }
    await user.stop()
  }

  /// Ends the work of one entry: the follow of the settings, the store, and the watch of the
  /// facts file of the endpoint. The endpoint can live longer than the entry (the catalog of a
  /// closed session keeps it), and the process has one folder watcher, so the end stops that
  /// watch and does not wait for the release of the endpoint (card ^qytf60q).
  ///
  /// - Parameter entry: The entry.
  private static func end(_ entry: Entry) async {
    entry.follow.cancel()
    await entry.follow.value
    await entry.store.stop()
    if case .success(let endpoint) = entry.endpoint {
      await endpoint.stopWatching()
    }
  }

  /// The storage of the project list of a working directory.
  ///
  /// - Parameter workingDirectory: The working directory.
  /// - Returns: The storage.
  private nonisolated func projectStorage(of workingDirectory: URL) -> SettingsMarketplaceSourceStorage {
    SettingsMarketplaceSourceStorage(store: settings, level: .session(workingDirectory))
  }

  /// Makes the store of a working directory.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory.
  ///   - key: The standardized path of the working directory.
  /// - Returns: The entry, with no lease.
  private func makeEntry(of workingDirectory: URL, key: String) -> Entry {
    let store = FolderMarketplaceStore(
      user: user, project: projectStorage(of: workingDirectory), projectRoot: workingDirectory)
    let changes = settings.changes()
    let settings = settings
    let follow = Task { [weak self] in
      // The follow counts also when the read throws, thus the release below stays paired; a
      // level that cannot be read gives its error at the load of the list.
      try? await settings.startWatching(cwd: workingDirectory)
      for await change in changes where Self.canChangeTheList(change, inFolder: key) {
        do {
          try await store.load()
        } catch {
          logListFailure(error)
          continue
        }
        // The next change does not wait for the network.
        Task { _ = try? await self?.startUserStore(for: workingDirectory) }
      }
      // The cancel of the task ends the loop.
      await settings.release(cwd: workingDirectory)
    }
    return Entry(
      store: store,
      endpoint: Result {
        try MarketplacesGraph(store: store, watchService: watchService)
      },
      follow: follow)
  }

  /// Tells if a change of the settings can change the list in force of a
  /// working directory.
  ///
  /// - Parameters:
  ///   - change: The change.
  ///   - key: The standardized path of the working directory.
  /// - Returns: `true` for a change of the user level or of the level of the
  ///   folder that can change `tools.marketplaces`.
  private static func canChangeTheList(_ change: SettingsChange, inFolder key: String) -> Bool {
    if let folder = change.level.workingDirectory, folder.standardizedFileURL.path != key {
      return false
    }
    return change.keyPath.map(MarketplacesSettingKey.isRelated) ?? true
  }

  /// Starts the store of the USER list when a working directory has no project
  /// list. A store that has started stays as it is.
  ///
  /// A folder with a project list does not need the marketplaces of the user, thus
  /// a session there makes no network request for them.
  ///
  /// - Parameter workingDirectory: The working directory.
  /// - Returns: `true` when the folder has no project list.
  /// - Throws: The load error of one of the two lists.
  private func startUserStore(for workingDirectory: URL) async throws -> Bool {
    guard try await projectStorage(of: workingDirectory).storedSources() == nil else {
      return false
    }
    if !isStopped {
      isUserStarted = true
      try await user.start()
    }
    return true
  }

  /// Takes one lease back, and stops the store of a working directory that has
  /// no other lease. The store of the USER list stays.
  ///
  /// - Parameter key: The standardized path of the working directory.
  private func release(_ key: String) async {
    guard var entry = entries[key] else {
      return
    }
    entry.leases -= 1
    guard entry.leases == 0 else {
      entries[key] = entry
      return
    }
    entries[key] = nil
    await Self.end(entry)
  }
}
