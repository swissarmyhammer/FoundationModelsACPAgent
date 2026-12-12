import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// `HomeDoctor` (task ^98a44n7): `doctor` shows the resolved home, one row
/// for the synced root and one for the local root, and each row names its
/// folder. An other row shows the number and the size of the shell output files.
struct HomeDoctorTests {
  // MARK: - Constants

  /// The number of rows of the component: the synced root, the local root
  /// and the shell output files.
  private static let rowCount = 3

  /// The mode that gives a folder back after a test took its access.
  private static let openFolderMode: mode_t = 0o755

  /// The name of a folder that is not on disk yet.
  private static let missingFolderName = "not-yet"

  /// The name of a file that blocks a root.
  private static let blockingFileName = "blocking-file"

  // MARK: - Tests

  /// A home over two folders on disk gives a passing row for each root, and
  /// the row names its folder.
  @Test func eachRootIsOneRowThatNamesItsFolder() async throws {
    let home = AgentHomeFixture.make(label: "HomeDoctorTests-rows")

    let checks = await HomeDoctor(home: home).runHealthChecks()

    #expect(checks.count == Self.rowCount)
    #expect(checks.allSatisfy { $0.status == .ok && $0.category == HomeDoctor.category })
    #expect(checks.contains { $0.message.contains(home.synced.standardizedFileURL.path) })
    #expect(checks.contains { $0.message.contains(home.local.standardizedFileURL.path) })
  }

  /// A root that is not on disk yet passes, because the agent makes it
  /// when it first writes there.
  @Test func aRootThatIsNotOnDiskYetPasses() async {
    let folder = makeResolvedDirectory(label: "HomeDoctorTests-missing")
    let home = AgentHome.makeCustom(
      synced: folder.appendingPathComponent(Self.missingFolderName, isDirectory: true),
      local: folder,
      projects: folder)

    let checks = await HomeDoctor(home: home).runHealthChecks()

    #expect(checks.allSatisfy { $0.status == .ok })
    #expect(checks.contains { $0.message.contains(home.synced.standardizedFileURL.path) })
  }

  /// A root that a file blocks is one error that names the root and
  /// carries a fix.
  @Test func aRootThatAFileBlocksIsAnError() async throws {
    let folder = makeResolvedDirectory(label: "HomeDoctorTests-blocked")
    let file = folder.appendingPathComponent(Self.blockingFileName)
    try Data().write(to: file)
    let home = AgentHome.makeCustom(synced: folder, local: file, projects: folder)

    let checks = await HomeDoctor(home: home).runHealthChecks()

    let failure = try checks.singleFinding(.error)
    #expect(failure.message.contains(file.standardizedFileURL.path))
    #expect(failure.fix != nil)
  }

  // MARK: - The shell output files

  /// The row of the shell output files of a home.
  ///
  /// - Parameter home: The home.
  /// - Returns: The row.
  private static func shellLogsRow(of home: AgentHome) async throws -> HealthCheck {
    try #require(
      await HomeDoctor(home: home).runHealthChecks().first { $0.name == "the shell output" })
  }

  /// Writes one output file of a project: a file below `output/` of its store, or the old `log`.
  ///
  /// - Parameters:
  ///   - bytes: The size of the file.
  ///   - path: The path of the file in the store.
  ///   - project: The working directory of the project.
  ///   - home: The home.
  /// - Returns: The store folder of the project.
  /// - Throws: Whatever the write throws.
  @discardableResult
  private static func writeLog(
    bytes: Int, at path: String = "output/state/shell-1.log", of project: String, in home: AgentHome
  ) throws -> URL {
    let store = home.shellStoreDirectory(of: URL(fileURLWithPath: project, isDirectory: true))
    let file = store.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(count: bytes).write(to: file)
    return store
  }

  /// The row gives the number and the total size of the output files of each project (each file
  /// below `output/`, and the old `log`), and their folder. An other file of a store does not
  /// count, and a file between the projects is no unreadable store.
  @Test func theShellLogsRowGivesTheNumberAndTheSize() async throws {
    let home = AgentHomeFixture.make(label: "HomeDoctorTests-logs")
    let store = try Self.writeLog(bytes: 700_000, of: "/first", in: home)
    try Self.writeLog(bytes: 500_000, at: "output/state/sub/shell-2.lines", of: "/first", in: home)
    try Data(count: 5_000_000).write(to: store.appendingPathComponent("other"))
    try Self.writeLog(bytes: 800_000, at: "log", of: "/second", in: home)
    try Data().write(to: home.projectStatesDirectory.appendingPathComponent(".DS_Store"))

    let row = try await Self.shellLogsRow(of: home)

    #expect(row.status == .ok)
    #expect(
      row.message
        == "shell output files: 3, total size: 2 MB, "
        + "in the folder of each project in \(home.local.path)/projects")
  }

  /// A home with no state of a project has no log, and the row passes.
  @Test func anAbsentFolderGivesNoShellLog() async throws {
    let home = AgentHomeFixture.make(label: "HomeDoctorTests-no-logs")

    let row = try await Self.shellLogsRow(of: home)

    #expect(row.status == .ok)
    #expect(
      row.message
        == "shell output files: 0, total size: 0 bytes, "
        + "in the folder of each project in \(home.local.path)/projects")
  }

  /// A store that does not read is in the row by its path. The row passes, and counts the others.
  @Test func anUnreadableStoreIsInTheRow() async throws {
    let home = AgentHomeFixture.make(label: "HomeDoctorTests-unreadable-logs")
    try Self.writeLog(bytes: 1_000, of: "/first", in: home)
    let store = try Self.writeLog(bytes: 1_000, of: "/second", in: home)
    try #require(chmod(store.path, 0) == 0)
    defer { chmod(store.path, Self.openFolderMode) }

    let row = try await Self.shellLogsRow(of: home)

    #expect(row.status == .ok)
    #expect(
      row.message
        == "shell output files: 1, total size: 1 kB, "
        + "in the folder of each project in \(home.local.path)/projects; "
        + "not readable: \(store.path)")
  }
}
