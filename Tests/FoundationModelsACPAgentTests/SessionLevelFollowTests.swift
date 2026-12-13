import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The session level of a folder is watched only while a follower follows it (card `^dbhyex5`).
///
/// Each closed session left three watched folders: the settings store, the profile store and the
/// library kept a watch of each session folder that they read. Now a read of a session level reads
/// its file and watches nothing; a follower (an open session, a settings subscription, the
/// marketplaces of a folder) holds the watch, and its release ends it. The count is the folders of
/// the one folder watcher (`FolderWatcher.states`), over fake folder events, thus it is exact: no
/// other suite shares the watcher.
@Suite(.closesHarnesses) struct SessionLevelFollowTests {
  // MARK: - The watcher

  /// A folder watcher over fake events whose markers make each folder live at once.
  struct Watcher {
    /// The fake events.
    let events: GivenFolderEvents

    /// The watcher.
    let watcher: FolderWatcher

    /// The task that gives the event of each marker.
    let markers: Task<Void, Never>

    /// The grouping latency of the watcher. The clock never moves, thus the latency has no
    /// effect; it must only be more than zero (the precondition of `FolderWatcher`).
    private static let groupingLatency = Duration.nanoseconds(1)

    /// Makes the watcher.
    init() {
      let events = GivenFolderEvents()
      self.events = events
      watcher = FolderWatcher(events: events, groupingLatency: Self.groupingLatency, clock: GivenClock())
      markers = Task {
        while let folder = await events.nextMarker() {
          events.give(markerOf: URL(fileURLWithPath: folder, isDirectory: true))
        }
      }
    }

    /// The standardized path of each watched folder.
    var watchedPaths: Set<String> {
      Set(watcher.states.keys.map(\.standardizedFileURL.path))
    }

    /// Waits until `folder` is a watched folder.
    ///
    /// - Parameter folder: The folder.
    func waitUntilWatched(_ folder: URL) async {
      let path = folder.standardizedFileURL.path
      _ = await TestWait.first(of: watcher.stateChanges(), "\(path) is a watched folder") {
        states in states.keys.contains(where: { $0.standardizedFileURL.path == path })
      }
    }

    /// Waits until `folder` is not a watched folder.
    ///
    /// - Parameter folder: The folder.
    func waitUntilNotWatched(_ folder: URL) async {
      let path = folder.standardizedFileURL.path
      _ = await TestWait.first(of: watcher.stateChanges(), "\(path) is not a watched folder") {
        states in !states.keys.contains(where: { $0.standardizedFileURL.path == path })
      }
    }
  }

  // MARK: - The store

  /// A settings store over a temporary home, whose watches go through a fake watcher.
  struct StoreFixture {
    /// The settings folders.
    let settingsFolders: SettingsFolders

    /// The watcher of the store.
    let watcher: Watcher

    /// The store.
    let store: SettingsStore

    /// Makes the folders, the watcher and the store, and waits until the store watches the user
    /// level.
    ///
    /// - Parameter label: The label of the temporary folders.
    /// - Throws: The error of the settings folders or of the read of the user level.
    init(label: String) async throws {
      settingsFolders = try SettingsFoldersFixture.make(label: "SessionLevelFollowTests-\(label)")
      watcher = Watcher()
      store = SettingsStore(
        settingsFolders: settingsFolders, secretStore: InMemorySecretStore(),
        watchService: HostDotfolderWatch.service(over: watcher.watcher))
      try await store.startWatching(cwd: nil)
      await watcher.waitUntilWatched(try userRoot)
    }

    /// The folder of the user level.
    var userRoot: URL {
      get throws {
        try #require(
          SettingsFoldersFixture.layerRoot(
            of: .user, in: settingsFolders,
            workingDirectory: makeResolvedDirectory(label: "SessionLevelFollowTests-user-cwd")))
      }
    }

    /// Makes a working folder and gives the folder of its session level.
    ///
    /// - Parameter label: The label of the folder.
    /// - Returns: The working folder and its session root.
    /// - Throws: A failed requirement when the stack has no project layer.
    func folder(_ label: String) throws -> (cwd: URL, root: URL) {
      let cwd = makeResolvedDirectory(label: "SessionLevelFollowTests-\(label)")
      let root = try #require(
        SettingsFoldersFixture.layerRoot(of: .project, in: settingsFolders, workingDirectory: cwd))
      return (cwd, root)
    }
  }

  /// A read of a session level watches no folder: the store reads the file again at each read.
  @Test func aReadOfASessionLevelWatchesNoFolder() async throws {
    let fixture = try await StoreFixture(label: "read")
    let (cwd, root) = try fixture.folder("read-cwd")

    _ = try await fixture.store.merged(for: cwd)
    _ = try await fixture.store.loadErrors(cwd: cwd)

    #expect(!fixture.watcher.watchedPaths.contains(root.standardizedFileURL.path))
  }

  /// N folders that each get a follower and its release leave the watched folders at the base.
  @Test func followsAndReleasesOfNFoldersLeaveTheBase() async throws {
    let fixture = try await StoreFixture(label: "census")
    let base = fixture.watcher.watchedPaths

    for index in 0..<Self.folderCount {
      let (cwd, root) = try fixture.folder("census-\(index)")
      try await fixture.store.startWatching(cwd: cwd)
      await fixture.watcher.waitUntilWatched(root)
      await fixture.store.release(cwd: cwd)
    }

    #expect(fixture.watcher.watchedPaths == base)
  }

  /// Two followers of one folder: the folder stays watched after the first release, and the
  /// second release ends the watch.
  @Test func twoFollowersOfOneFolderKeepTheWatchUntilTheLastRelease() async throws {
    let fixture = try await StoreFixture(label: "two")
    let (cwd, root) = try fixture.folder("two-cwd")
    try await fixture.store.startWatching(cwd: cwd)
    try await fixture.store.startWatching(cwd: cwd)
    await fixture.watcher.waitUntilWatched(root)

    await fixture.store.release(cwd: cwd)
    let afterFirst = fixture.watcher.watchedPaths.contains(root.standardizedFileURL.path)
    await fixture.store.release(cwd: cwd)

    #expect(afterFirst)
    #expect(!fixture.watcher.watchedPaths.contains(root.standardizedFileURL.path))
  }

  /// A folder that is removed before its release still ends its watch: the release finds the
  /// folder by the key of its follow and reads no file system (``FolderFollows``).
  @Test func theReleaseOfARemovedFolderEndsItsWatch() async throws {
    let fixture = try await StoreFixture(label: "removed")
    let (cwd, root) = try fixture.folder("removed-cwd")
    try await fixture.store.startWatching(cwd: cwd)
    await fixture.watcher.waitUntilWatched(root)

    try FileManager.default.removeItem(at: cwd)
    await fixture.store.release(cwd: cwd)

    #expect(!fixture.watcher.watchedPaths.contains(root.standardizedFileURL.path))
  }

  /// The end of a `changes(after:cwd:)` stream of the `settings` endpoint releases the session
  /// level that it followed.
  @Test func theEndOfAChangesStreamReleasesTheFolder() async throws {
    let fixture = try await StoreFixture(label: "stream")
    let (cwd, root) = try fixture.folder("stream-cwd")
    let graph = try SettingsGraph(store: fixture.store)
    let reader = Task {
      let stream = try await graph.subscribe(
        query: SettingsGraphFixture.changesSubscription,
        variables: ["after": .string(await fixture.store.changeCursor()), "cwd": .string(cwd.path)],
        operationName: nil, viewer: nil)
      try await TestWait.guarding("the stream loop over _ in stream") {
        for try await _ in stream {}
      }
    }
    await fixture.watcher.waitUntilWatched(root)

    reader.cancel()

    await fixture.watcher.waitUntilNotWatched(root)
    #expect(!fixture.watcher.watchedPaths.contains(root.standardizedFileURL.path))
  }

  // MARK: - The agent

  /// N sessions that open and close in N folders leave the watched folders of the agent at the
  /// base: the watched folders after one warm open and close.
  @Test func opensAndClosesOfNSessionsLeaveTheBase() async throws {
    let watcher = Watcher()
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "SessionLevelFollowTests-agent-cache"),
      userDirectory: makeResolvedDirectory(label: "SessionLevelFollowTests-agent-user"),
      folderWatcher: watcher.watcher)
    try await Self.openAndClose(on: agent, in: "agent-warm")
    let base = watcher.watchedPaths

    for index in 0..<Self.folderCount {
      try await Self.openAndClose(on: agent, in: "agent-\(index)")
    }

    #expect(watcher.watchedPaths == base)
  }

  /// The number of folders of a census test: more than one, so a watch that stays for each
  /// closed session shows as a growth.
  static let folderCount = 3

  /// Opens one session in a new folder and closes it.
  ///
  /// - Parameters:
  ///   - agent: The agent.
  ///   - label: The label of the folder.
  /// - Throws: Whatever the wire throws.
  static func openAndClose(on agent: RoutedACPAgent, in label: String) async throws {
    let session = try await DeviceSessionFixture.open(
      on: agent, workingDirectory: makeResolvedDirectory(label: "SessionLevelFollowTests-\(label)"))
    _ = try await session.harness.connection.closeSession(
      CloseSessionRequest(sessionId: session.sessionId))
  }
}
