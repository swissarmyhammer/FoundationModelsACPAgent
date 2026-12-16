import Darwin
import FolderWatch
import Foundation
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsKanban
import Testing

@_spi(Testing) @testable import FoundationModelsACPAgent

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

  @Test("an agent that shuts down leaves the routes that the process had before the agent")
  func anAgentThatShutsDownLeavesTheRoutesOfBefore() async {
    // The read of the file makes the folder of this process, and the remove clears an old report.
    let reportFile = AgentRouteMeasurement.reportFile(ofProcess: getpid())
    try? FileManager.default.removeItem(at: reportFile)
    let result = await #expect(
      processExitsWith: .success, observing: [\.standardOutputContent, \.standardErrorContent]
    ) {
      await AgentRouteMeasurement.run()
    }
    // The child writes each step to a file of this process too, so the report stays when the
    // standard error of the child does not reach this process.
    let file = (try? String(contentsOf: reportFile, encoding: .utf8)) ?? ""
    let error = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
    #expect(
      file.contains("after the shutdown") && result?.exitStatus == .exitCode(EXIT_SUCCESS),
      "report file: \(file) standard error: \(error)")
  }
}

/// The routes of an agent in the child process of the exit test (card `^qytf60q`).
///
/// `FolderWatcher.liveRouteCount` counts each watched folder of the process that was not stopped.
/// Other tests of the test process watch at the same time, so the count is exact only in a child
/// process that does only this work.
private enum AgentRouteMeasurement {
  /// Reads the count, starts an agent and a session on the shared watcher, shuts the agent down
  /// (the shutdown closes the session), and ends the process with a failure when the count is not
  /// the count of before. The report goes to the standard error, with each folder that the shared
  /// watcher still watches after the shutdown, or with the error of the agent.
  static func run() async {
    note("the body of the child runs")
    let before = FolderWatcher.liveRouteCount
    note("routes before \(before)")
    let measured: (during: Int, agent: RoutedACPAgent)
    do {
      measured = try await startAgentAndSession()
    } catch {
      note("no session: \(error)")
      exit(EXIT_FAILURE)
    }
    note("with a session \(measured.during)")
    await measured.agent.shutdown()
    note("the shutdown returned")
    // A watch whose start was in progress at the shutdown ends when its start ends.
    await TestWait.yieldUntil("the routes of before the agent", seen: { watchedFolders() }) {
      FolderWatcher.liveRouteCount == before
    }

    let after = FolderWatcher.liveRouteCount
    note("after the shutdown \(after): \(watchedFolders())")
    if after != before {
      exit(EXIT_FAILURE)
    }
  }

  /// Names each folder that the shared watcher watches now, with its owners.
  ///
  /// - Returns: The text.
  private static func watchedFolders() -> String {
    HarnessRegistry.describe(HostFolderWatcher.shared.states.keys.sorted { $0.path < $1.path })
  }

  /// The report file of the measurement of the test process `pid`, in the folder of that process
  /// (`TestRunFolder`): the child process writes it, and the test process reads it.
  ///
  /// - Parameter pid: The id of the test process.
  /// - Returns: The file.
  static func reportFile(ofProcess pid: pid_t) -> URL {
    TestRunFolder.current.deletingLastPathComponent()
      .appendingPathComponent(String(pid), isDirectory: true)
      .appendingPathComponent("OneProcessHostTests-routes.report")
  }

  /// Writes one step of the measurement to the standard error and to the report file of the test
  /// process (the parent of this child process).
  ///
  /// - Parameter line: The step.
  private static func note(_ line: String) {
    let data = Data((line + "\n").utf8)
    FileHandle.standardError.write(data)
    let file = reportFile(ofProcess: getppid())
    if let handle = try? FileHandle(forWritingTo: file) {
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: data)
      try? handle.close()
    } else {
      try? data.write(to: file)
    }
  }

  /// Starts an agent on the shared watcher and opens one session.
  ///
  /// - Returns: The route count with the session open, and the agent.
  /// - Throws: What the composition or the session throws.
  private static func startAgentAndSession() async throws -> (during: Int, agent: RoutedACPAgent) {
    let label = "OneProcessHostTests-routes"
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName, cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"))
    _ = try await agent.initialize(AgentClientHarness.makeInitializeRequest())
    _ = try await agent.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: "\(label)-cwd")))
    return (FolderWatcher.liveRouteCount, agent)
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
    _ = await TestWait.first(
      of: HostFolderWatcher.shared.stateChanges(), "the host watcher watches \(paths)"
    ) { states in paths.isSubset(of: Set(states.keys.map(\.standardizedFileURL.path))) }
  }
}
