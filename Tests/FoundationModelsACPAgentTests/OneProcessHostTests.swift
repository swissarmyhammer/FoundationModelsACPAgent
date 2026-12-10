import Darwin
import FolderWatch
import Foundation
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsKanban
import Testing

@testable import FoundationModelsACPAgent

/// One process has ONE folder watcher and ONE Kanban host (the user's decision; card `^qytf60q`).
///
/// The agent composes its router, its registries and the `kanban` tool of each session over
/// ``HostFolderWatcher/shared``, and the app reads `HostKanban.shared` for its board views. The
/// counts of FolderWatch are of the whole process, and other suites of the test process make
/// watchers at the same time (`FolderWatchDoctorCountTests` makes a second one on purpose). Thus
/// the check runs in an exit test: a child process that does only this work.
@Suite("One folder watcher and one Kanban host for each process")
struct OneProcessHostTests {
  @Test("the composed agent and the app path share one Kanban host and one folder watcher")
  func theAgentAndTheAppShareOneHostAndOneWatcher() async throws {
    let result = await #expect(processExitsWith: .success, observing: [\.standardErrorContent]) {
      try await OneProcessHostMeasurement.run()
    }
    let report = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
    #expect(report.contains("system folder watchers "), "\(report)")
  }

  @Test("a full session has one folder watcher of the system and at most three FSEvents streams")
  func aFullSessionHasOneWatcherAndAtMostThreeStreams() async throws {
    let result = await #expect(processExitsWith: .success, observing: [\.standardErrorContent]) {
      try await FullSessionMeasurement.run()
    }
    let report = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
    #expect(report.contains("system folder watchers "), "\(report)")
  }
}

/// The measurement in the child process of the exit test.
private enum OneProcessHostMeasurement {
  /// Composes an agent, opens the `kanban` tool of a session through the public factory, reads the
  /// Kanban host of the app path, and ends the process with a failure when the process has more
  /// than one Kanban host or not exactly one folder watcher of the system. The report goes to the
  /// standard error. The child makes no harness, so the test needs no slot of the harness gate.
  ///
  /// - Throws: What the composition or the factory throws.
  static func run() async throws {
    let label = "OneProcessHostTests"
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName, cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"))
    // The kanban tool is always on: the roster has no switch for it.
    let tools = ToolsConfiguration()
    let context = SessionToolContext(
      workingDirectory: makeResolvedDirectory(label: "\(label)-folder"),
      agentName: AgentClientHarness.dotfolderName, sessionTag: "onehost1", tools: tools)
    let mounts = try await KanbanOperationTool.sessionToolFactory.make(context)

    // The app path: the board views read the boards through the source over the host.
    let appHost = KanbanBoardContentSource().host
    let oneHost = appHost === HostKanban.shared
    let oneWatcher = HostKanban.shared.folderWatcher === HostFolderWatcher.shared
    let systemWatchers = FolderWatcher.liveSystemWatcherCount
    let report =
      "kanban mounts \(mounts.count), one Kanban host \(oneHost), host watcher \(oneWatcher), "
      + "system folder watchers \(systemWatchers)\n"
    FileHandle.standardError.write(Data(report.utf8))
    withExtendedLifetime((agent, mounts)) {}
    if mounts.isEmpty || !oneHost || !oneWatcher || systemWatchers != 1 {
      exit(EXIT_FAILURE)
    }
  }
}

/// The measurement of a full session in the child process of the exit test (card `^qytf60q`).
///
/// The session has each part that watches folders: the code context with its index watcher, the
/// `kanban` tool, the `files` capability, and the settings, rules, skills, agents and marketplaces
/// stacks. Each of them watches through the one folder watcher of the process. The bound of the
/// streams is the bound of FolderWatch for one watcher (dd07265): the running stream, one stream
/// that starts, and one old stream that ends.
private enum FullSessionMeasurement {
  /// The most FSEvents streams of one folder watcher (FolderWatch dd07265).
  static let streamBound = 3

  /// Composes an agent, opens one session with each part on, waits until each watch started,
  /// and ends the process with a failure when the process has more than one folder watcher of the
  /// system or more than ``streamBound`` streams. The report goes to the standard error.
  ///
  /// - Throws: What the composition or the session throws.
  static func run() async throws {
    let label = "OneProcessHostTests-full"
    let cwd = makeResolvedDirectory(label: "\(label)-cwd")
    try ConfigFileFixture.write(
      CodeContextEndpointTests.codeContextOnYAML,
      in: cwd.appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true))
    // Kanban watches the `.kanban/` folder of a board when it is there, and else the repo folder.
    // With the folder there, the wait below names the watch of the board itself.
    try FileManager.default.createDirectory(
      at: Self.boardFolder(of: cwd), withIntermediateDirectories: true)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName, cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"))
    try await agent.registerSessionToolFactories([try KanbanOperationTool.sessionToolFactory])
    _ = try await agent.initialize(AgentClientHarness.makeInitializeRequest())
    let sessionId = try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: cwd)).sessionId
    let lease = try #require(await agent.sessions[sessionId]?.surface.codeContextLease)
    await lease.context.waitForFirstIndexPass()
    await waitUntilWatched(try watchedFolders(of: agent, cwd: cwd))

    let systemWatchers = FolderWatcher.liveSystemWatcherCount
    let streams = SystemFolderEvents.liveStreamCount
    let report = "system folder watchers \(systemWatchers), FSEvents streams \(streams)\n"
    FileHandle.standardError.write(Data(report.utf8))
    await agent.shutdown()
    if systemWatchers != 1 || streams > streamBound {
      exit(EXIT_FAILURE)
    }
  }

  /// The `.kanban/` folder of the board of a working directory.
  ///
  /// - Parameter cwd: The working directory.
  /// - Returns: The folder.
  static func boardFolder(of cwd: URL) -> URL {
    cwd.appendingPathComponent(".kanban", isDirectory: true)
  }

  /// The folders that the parts of the session watch: the root of the code context, the board
  /// folder of the `kanban` tool, the user and the project settings levels, and the user layers of
  /// the skills, agents and rules stacks.
  ///
  /// The marketplaces facts layer is the user layer of the configuration
  /// (``SettingsFolders/userConfigurationLayer``), which the user settings level watches too: the
  /// state stream has one key for the two watches of that folder, and a watch of a folder that the
  /// stream watches already adds no stream, so it cannot change the counts after the wait.
  ///
  /// - Parameters:
  ///   - agent: The agent.
  ///   - cwd: The working directory of the session.
  /// - Returns: The standardized paths.
  /// - Throws: A failed requirement when a stack has no such layer.
  static func watchedFolders(of agent: RoutedACPAgent, cwd: URL) throws -> Set<String> {
    let folders = agent.settingsFolders
    let userRoots = [SettingsFolders.Kind.skills, .agents].compactMap { kind in
      folders.stack(for: kind, workingDirectory: cwd).layers.last { $0.source == .user }?.root
    }
    let rulesRoots = agent.ruleRegistry.options.stack.layers.filter { $0.source == .user }.map(\.root)
    let projectRoot = try #require(
      folders.stack(for: .configuration, workingDirectory: cwd).layers.last { $0.source == .project }?.root)
    return Set(
      ([cwd, boardFolder(of: cwd), folders.userConfigurationLayer.root, projectRoot] + userRoots
        + rulesRoots)
        .map(\.standardizedFileURL.path))
  }

  /// Waits until the one folder watcher of the process watches each folder of `paths`.
  ///
  /// - Parameter paths: The standardized paths.
  static func waitUntilWatched(_ paths: Set<String>) async {
    for await states in HostFolderWatcher.shared.stateChanges()
    where paths.isSubset(of: Set(states.keys.map(\.standardizedFileURL.path))) {
      return
    }
  }
}
