import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

/// The folders of a test process (``TestRunFolder``): the process deletes no folder at its exit,
/// and the next test process removes the folders of the processes that ended (card ^30w4z4s).
///
/// An exit handler that deletes the folder tree of the process runs after the exit handlers of
/// the libraries, and its deletions wake the folder watchers of the process during the exit.
@Suite struct TestRunFolderTests {
  /// The largest process id of macOS: `PID_MAX` in `bsd/sys/proc_internal.h` of xnu.
  private static let largestProcessID: pid_t = 99_999

  /// The highest process id that no process has now: `kill(pid, 0)` gives `ESRCH`.
  ///
  /// - Returns: The process id.
  /// - Throws: When each process id is in use.
  private static func endedProcessID() throws -> pid_t {
    try #require(
      (2...largestProcessID).reversed().first { kill($0, 0) != 0 && errno == ESRCH })
  }

  /// Makes a parent folder for the sweep, and in it a folder with the name `name`.
  ///
  /// - Parameter name: The name of the folder in the parent.
  /// - Returns: The parent and the folder.
  private static func makeParent(holding name: String) -> (parent: URL, folder: URL) {
    let parent = makeResolvedDirectory(label: "TestRunFolderTests-parent")
    let folder = parent.appendingPathComponent(name, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return (parent, folder)
  }

  @Test("the root in /private/tmp holds the user id, and the folder of this process is in it")
  func rootHoldsTheUserID() {
    #expect(TestRunFolder.parent.path == "/private/tmp/acpa-tests-\(getuid())")
    #expect(TestRunFolder.current.deletingLastPathComponent().path == TestRunFolder.parent.path)
    #expect(TestRunFolder.current.lastPathComponent == String(getpid()))
  }

  @Test("a resolved directory is in the folder of this process")
  func resolvedDirectoryIsInTheFolderOfThisProcess() {
    let directory = makeResolvedDirectory(label: "TestRunFolderTests")
    defer { try? FileManager.default.removeItem(at: directory) }

    #expect(directory.path.hasPrefix(TestRunFolder.parent.path + "/"))
    #expect(FileManager.default.fileExists(atPath: directory.path))
  }

  @Test func theStartSweepRemovesTheFolderOfAnEndedProcess() throws {
    let (parent, folder) = Self.makeParent(holding: String(try Self.endedProcessID()))
    TestRunFolder.removeFoldersOfEndedProcesses(in: parent)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
  }

  @Test func theStartSweepKeepsTheFolderOfARunningProcess() {
    let (parent, folder) = Self.makeParent(holding: String(getppid()))
    TestRunFolder.removeFoldersOfEndedProcesses(in: parent)
    #expect(FileManager.default.fileExists(atPath: folder.path))
  }

  @Test func theStartSweepKeepsAFolderWhoseNameIsNoProcessID() {
    let (parent, folder) = Self.makeParent(holding: "notes")
    TestRunFolder.removeFoldersOfEndedProcesses(in: parent)
    #expect(FileManager.default.fileExists(atPath: folder.path))
  }
}
