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
    var tools = ToolsConfiguration()
    tools.kanban = .enabled(KanbanToolOptions(enabled: true))
    let context = SessionToolContext(
      workingDirectory: makeResolvedDirectory(label: "\(label)-folder"),
      agentName: AgentClientHarness.dotfolderName, sessionTag: "onehost1", tools: tools)
    let mounts = try await KanbanOperationTool.sessionToolFactory(context)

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
