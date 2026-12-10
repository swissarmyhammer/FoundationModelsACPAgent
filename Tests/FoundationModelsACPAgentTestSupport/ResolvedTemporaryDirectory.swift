import Darwin
import Foundation

/// The folders of the test folders of this process.
///
/// Each test folder goes into a folder of this process, not into the top of `/private/tmp` or of
/// the temporary directory. A full suite makes thousands of folders, and millions of entries at
/// the top of `/private/tmp` make Finder and `fseventsd` use much memory and CPU.
///
/// - The process does not remove its folders when it exits, and it registers no exit handler
///   (card ^30w4z4s). The exit handlers run in the reverse order of their registration, so a
///   removal at the exit runs after the exit handlers of the libraries (swift-subprocess, the
///   llama and ggml teardown). Its thousands of deletions then wake the folder watchers of the
///   process, whose callbacks start work on background threads during the exit.
/// - The first use in each process removes the folder of each process that does not run now
///   (``removeFoldersOfEndedProcesses(in:)``). So the next test process removes the folders of
///   this process.
public enum TestRunFolder {
  /// The parent of the folders of each process in `/private/tmp`: `/private/tmp/acpa-tests-<uid>`.
  ///
  /// The name holds the user id, because `/private/tmp` is shared by each account of the Mac. With
  /// one fixed folder, the folder of one account refuses the writes of another account (a remote
  /// Mac ran the tests of two accounts at one time, 2026-12-08).
  public static let parent = URL(fileURLWithPath: "/private/tmp/acpa-tests-\(getuid())", isDirectory: true)

  /// The parent of the folders of each process in the temporary directory.
  public static let temporaryParent = FileManager.default.temporaryDirectory
    .appendingPathComponent("acpa-tests", isDirectory: true)

  /// The folder of this process in `/private/tmp`: `/private/tmp/acpa-tests-<uid>/<pid>`. Its
  /// resolved path is its written path.
  public static let current: URL = makeFolder(in: parent)

  /// The folder of this process in the temporary directory: `<temporary directory>/acpa-tests/<pid>`.
  /// Use it in place of `FileManager.default.temporaryDirectory` in a test.
  public static let temporary: URL = makeFolder(in: temporaryParent)

  /// Whether the support registers an exit handler: never. A test reads it, so an exit handler
  /// that a later change adds must change this value and its test (card ^30w4z4s).
  public static let registersExitHandler = false

  /// Makes the folder of this process in `parent`, and removes the folders of the processes that
  /// do not run now.
  ///
  /// - Parameter parent: The parent of the folders of each process.
  /// - Returns: The folder.
  private static func makeFolder(in parent: URL) -> URL {
    let folder = parent.appendingPathComponent(String(getpid()), isDirectory: true)
    removeFoldersOfEndedProcesses(in: parent)
    try? FileManager.default.removeItem(at: folder)
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// Removes the folder of each process that does not run now: each folder in `parent` whose
  /// name is a process id for which `kill(pid, 0)` gives `ESRCH`. It removes no other folder.
  ///
  /// - Parameter parent: The parent of the folders of each process.
  public static func removeFoldersOfEndedProcesses(in parent: URL) {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
    for name in names {
      guard let pid = pid_t(name), pid > 0, pid != getpid() else { continue }
      if kill(pid, 0) != 0 && errno == ESRCH {
        try? FileManager.default.removeItem(at: parent.appendingPathComponent(name))
      }
    }
  }
}

/// Makes a throwaway directory that already sits under `/private/tmp`, so
/// its resolved path equals its written path and equality checks stay
/// exact. The directory is in the folder of this process
/// (``TestRunFolder/current``), which the next test process removes.
///
/// - Parameter label: The prefix that names the calling suite and the
///   directory's role, so a leftover directory says where it came from.
/// - Returns: The created directory.
public func makeResolvedDirectory(label: String) -> URL {
  let directory = TestRunFolder.current
    .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
  try! FileManager.default.createDirectory(
    at: directory, withIntermediateDirectories: true)
  return directory
}
