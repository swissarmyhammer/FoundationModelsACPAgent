import Foundation
import FoundationModelsCodeContext
import FoundationModelsRouter

/// The hold of one session on the code context of its working directory.
///
/// The context can be shared: the sessions of one working directory hold
/// one context, and each holds its own lease. ``release`` gives this lease
/// back; the context stops at the release of its last lease.
struct CodeContextLease: Sendable {
  /// The code context that the lease holds.
  let context: CodeContext<ProcessLanguageServerConnection>

  /// Gives the lease back. A second call is not allowed.
  let release: @Sendable () async -> Void
}

/// The one registry of the code contexts of the process (task ^sxgcjds):
/// the sessions of one working directory share one code context, thus one
/// file watcher, one index loop, one fleet of language servers and one
/// database pool.
///
/// The registry keeps one `CodeContextManager` for each set of the pieces
/// that a manager gives every context it opens (``ManagerSettings``): the
/// embedder, the language server install, and the home whose local root
/// holds the index. A manager has one embedder by the rule of the code
/// context package, so a session whose profile has another embedder, or
/// whose `semanticSearch` is off, gets another manager. The manager keys
/// each root with `CodeContextManager.rootKey(for:)`, and a session in a
/// folder inside an open root leases the context of that root.
///
/// The index of each context is in ``AgentHome/codeContextIndexDirectory(of:)``
/// of the home, never in the working directory, which can be in a synced
/// folder.
///
/// The registry drops a manager when its last lease is given back, so no
/// manager keeps the embedder of a profile after the last session of that
/// profile closed.
actor CodeContextLeases {
  /// The one registry of the process.
  static let shared = CodeContextLeases()

  /// The pieces that one manager gives each code context it opens.
  struct ManagerSettings: Sendable {
    /// The resolved profile of the session. Its flash slot is the selection
    /// model of each context, the same slot that serves `searchTools`.
    let profile: LanguageModelProfile

    /// The embedder of each context, or `nil` when `semanticSearch` is
    /// off: the embedding slot of the resolved profile of the session.
    let embedder: RoutedEmbedder?

    /// The language server install of each context.
    let autoInstall: LspAutoInstall

    /// The home whose local root holds the index of each context.
    let home: AgentHome

    /// The key of the manager these settings make.
    var key: ManagerKey {
      ManagerKey(
        profile: ObjectIdentifier(profile),
        embedder: embedder.map(ObjectIdentifier.init), autoInstall: autoInstall,
        localRoot: home.local)
    }

    /// The selection factory of each context: the one factory that
    /// ``ToolCatalog/makeSearchSelection(profile:)`` makes for `searchTools`,
    /// thus one model serves `searchTools` and `search code`.
    ///
    /// The model holds no lock over a tool call. Router holds the model
    /// lock over the call into the model only, and `search code` runs after
    /// the model call of the calling session returned. The selection
    /// session takes the lock in its turn, and the host adds no lock of its
    /// own.
    var selection: SelectionFactory {
      ToolCatalog.makeSearchSelection(profile: profile)
    }

    /// The embedder that each context of the manager embeds with.
    var pooledEmbedder: (any PooledEmbedding)? {
      embedder.map(ProfileEmbedding.init(embedder:))
    }
  }

  /// The identity of one manager: two sessions share a manager when their
  /// settings give the same key.
  struct ManagerKey: Hashable, Sendable {
    /// The identity of the profile, whose flash slot is the selection model
    /// of each context. A manager has one selection model.
    let profile: ObjectIdentifier

    /// The identity of the embedding handle, or `nil` for no embedder.
    let embedder: ObjectIdentifier?

    /// The language server install of each context.
    let autoInstall: LspAutoInstall

    /// The local root of the home, which holds the index of each context.
    let localRoot: URL

    /// Whether two keys name one manager: the same profile, the same
    /// embedder, the same language server install and the same local root.
    ///
    /// - Parameters:
    ///   - lhs: One key.
    ///   - rhs: The other key.
    /// - Returns: Whether the keys name one manager.
    static func == (lhs: ManagerKey, rhs: ManagerKey) -> Bool {
      lhs.profile == rhs.profile && lhs.embedder == rhs.embedder
        && lhs.autoInstall == rhs.autoInstall
        && lhs.localRoot == rhs.localRoot
    }

    /// Hashes the profile, the embedder and the local root. `LspAutoInstall` is
    /// `Equatable` only, and equal keys always have equal embedders and
    /// equal local roots, so the hash stays consistent with `==`.
    ///
    /// - Parameter hasher: The hasher to feed.
    func hash(into hasher: inout Hasher) {
      hasher.combine(profile)
      hasher.combine(embedder)
      hasher.combine(localRoot)
    }
  }

  /// One manager and the count of its leases.
  private struct Entry {
    /// The manager, made once by the first lease of its key. The task
    /// lets a second acquire that comes during the make wait for the
    /// same manager.
    let manager: Task<CodeContextManager<ProcessLanguageServerConnection>, Never>

    /// The count of the leases on any context of the manager, the
    /// acquires still in progress included.
    var leaseCount: Int
  }

  /// The managers that hold at least one lease, by key.
  private var entries: [ManagerKey: Entry] = [:]

  /// Leases the code context of `root`, and opens and starts it when no
  /// context of the same manager covers `root`.
  ///
  /// A root inside an open root leases the context of that open root. A
  /// root that is a parent of an open root cannot share: the open context
  /// covers only its own folder. That session gets a context of its own,
  /// which no other session leases and which stops at its release.
  ///
  /// - Parameters:
  ///   - root: The working directory of the session.
  ///   - settings: The settings of the manager of the context.
  /// - Returns: The lease.
  /// - Throws: Whatever the open or the start of the context throws.
  func acquire(root: URL, settings: ManagerSettings) async throws -> CodeContextLease {
    let key = settings.key
    let manager = reserveLease(of: settings)
    let context: CodeContext<ProcessLanguageServerConnection>
    do {
      context = try await manager.value.acquire(root: root)
    } catch CodeContextError.overlappingRoot {
      giveBackLease(of: key)
      return try await makeUnsharedLease(root: root, settings: settings)
    } catch {
      giveBackLease(of: key)
      throw error
    }
    return CodeContextLease(context: context) { await self.release(root: root, key: key) }
  }

  /// Shuts down each manager at the end of the process (card ^30w4z4s): each manager closes each
  /// open context (`CodeContextManager.shutdown()`). After the call returns, no callback of
  /// CodeContext starts work (CodeContext f631d98), so the host can stop its folder watcher.
  ///
  /// The lease counts stay: a release of a held lease after the call is a no-op of its manager
  /// (`CodeContextManager.release(root:)` of a closed root), and it drops the manager at its last
  /// lease.
  func shutdown() async {
    for entry in entries.values {
      await entry.manager.value.shutdown()
    }
  }

  /// Counts one more lease on the manager of `settings`, and makes the
  /// manager when it has no entry.
  ///
  /// The count goes up before the first suspension of the acquire, so a
  /// release that runs during the acquire never drops the manager.
  ///
  /// - Parameter settings: The settings of the manager.
  /// - Returns: The task that makes the manager.
  private func reserveLease(
    of settings: ManagerSettings
  ) -> Task<CodeContextManager<ProcessLanguageServerConnection>, Never> {
    let key = settings.key
    if var entry = entries[key] {
      entry.leaseCount += 1
      entries[key] = entry
      return entry.manager
    }
    let manager = Task { await Self.makeManager(settings: settings) }
    entries[key] = Entry(manager: manager, leaseCount: 1)
    return manager
  }

  /// Gives back one lease of the context of `root`, and drops the manager
  /// when that was its last lease.
  ///
  /// The manager stops the context at the last lease of the context. The
  /// count goes down after that release, so an acquire for the same root
  /// that comes during the stop uses the same manager, which opens a new
  /// context only after the old one stopped.
  ///
  /// - Parameters:
  ///   - root: The root that the lease acquired.
  ///   - key: The key of the manager of the lease.
  private func release(root: URL, key: ManagerKey) async {
    guard let entry = entries[key] else {
      reportMissingManager()
      return
    }
    await entry.manager.value.release(root: root)
    giveBackLease(of: key)
  }

  /// Records that a release found no manager for its key. A held lease
  /// keeps its manager in the table, so this state is unexpected. The debug
  /// build stops, and the log records it in a release build.
  private func reportMissingManager() {
    assertionFailure("no manager for the key of a held lease")
    ACPAgentTelemetry.logger(.codeContext).error(
      "A lease was released for a manager that the table does not hold.")
  }

  /// Counts one lease less on the manager of `key`, and drops the manager
  /// at zero. A manager at zero holds no open context: each context it
  /// opened came from an acquire, and each acquire gave its lease back.
  ///
  /// - Parameter key: The key of the manager.
  private func giveBackLease(of key: ManagerKey) {
    guard var entry = entries[key] else {
      reportMissingManager()
      return
    }
    entry.leaseCount -= 1
    entries[key] = entry.leaseCount > 0 ? entry : nil
  }

  /// Opens and starts a code context that no other session shares, for a
  /// root that the manager cannot open because it is a parent of an open
  /// root. Its index is in the same folder as a shared context of that
  /// root would have.
  ///
  /// - Parameters:
  ///   - root: The working directory of the session.
  ///   - settings: The settings of the context.
  /// - Returns: The lease, whose release stops the context.
  /// - Throws: Whatever the open or the start of the context throws. After
  ///   a failed start the context is stopped.
  private func makeUnsharedLease(root: URL, settings: ManagerSettings) async throws
    -> CodeContextLease
  {
    let context = try await CodeContext(
      rootDirectory: root,
      embedder: settings.pooledEmbedder,
      selection: settings.selection,
      autoInstall: settings.autoInstall,
      eventSource: Self.makeEventSource(),
      indexDirectory: settings.home.codeContextIndexDirectory(of: root))
    do {
      try await context.start()
    } catch {
      await context.stop()
      throw error
    }
    return CodeContextLease(context: context) { await context.stop() }
  }

  /// Makes the manager of `settings`: each context it opens gets the
  /// embedder, the selection model and the language server install of `settings`, and keeps
  /// its index in the local root of the home of `settings`.
  ///
  /// - Parameter settings: The settings of the manager.
  /// - Returns: The manager, with no open root.
  private static func makeManager(
    settings: ManagerSettings
  ) async -> CodeContextManager<ProcessLanguageServerConnection> {
    let home = settings.home
    return await CodeContextManager(
      embedder: settings.pooledEmbedder,
      selection: settings.selection,
      autoInstall: settings.autoInstall,
      eventSource: makeEventSource(),
      indexDirectory: { root in home.codeContextIndexDirectory(of: root) })
  }

  /// The file events of the index of each code context: the one folder watcher of the process
  /// (``HostFolderWatcher/shared``), so the index watch adds no FSEvents stream of its own
  /// (CodeContext 2d48d2c; card `^qytf60q`).
  ///
  /// - Returns: The event source.
  private static func makeEventSource() -> FSEventsFileEventSource {
    FSEventsFileEventSource(watcher: HostFolderWatcher.shared)
  }
}
