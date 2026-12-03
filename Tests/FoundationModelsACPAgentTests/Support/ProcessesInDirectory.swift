import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport

/// The processes of this machine that have a given working directory.
///
/// A shell child of a test runs in the working directory of the test, which
/// is a new directory for each test. Thus the processes in that directory are
/// the shell children of that test.
enum ProcessesInDirectory {
  /// The size of one pid, in bytes, for the buffer of `proc_listallpids`.
  private static let pidSize = Int32(MemoryLayout<pid_t>.stride)

  /// The size of the working directory record of `proc_pidinfo`, in bytes.
  private static let pathInfoSize = Int32(MemoryLayout<proc_vnodepathinfo>.stride)

  /// The number of free places that the pid buffer gets, in addition to the
  /// count of now. A process that starts between the two calls thus does not
  /// make the list short.
  private static let pidBufferSlack = 64

  /// The longest time that the processes of a closed harness can take to
  /// exit.
  private static let exitLimit = Duration.seconds(exitLimitSeconds)

  /// The number of seconds of ``exitLimit``.
  private static let exitLimitSeconds = 30

  /// Gives the processes whose working directory is `directory`.
  ///
  /// The kernel gives the real path of a working directory, for example
  /// `/private/tmp/...`, and a test can name the same directory as
  /// `/tmp/...`. Thus both paths are compared with their symbolic links
  /// resolved.
  ///
  /// - Parameter directory: The working directory.
  /// - Returns: The pids. A process that this user cannot read is not in the
  ///   list.
  static func pids(workingIn directory: URL) -> [pid_t] {
    let path = resolvedPath(of: directory.path)
    return allPids().filter { pid in
      workingDirectory(of: pid).map(resolvedPath(of:)) == path
    }
  }

  /// Gives `path` with its symbolic links resolved.
  ///
  /// - Parameter path: The path.
  /// - Returns: The resolved path.
  private static func resolvedPath(of path: String) -> String {
    URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().path
  }

  /// Waits until each process whose working directory is `directory` exited,
  /// for ``exitLimit`` at most.
  ///
  /// A test calls it after the close of its harness. A shell child that the
  /// close did not end then makes the test fail, and does not stay alive
  /// after the test run unseen.
  ///
  /// - Parameter directory: The working directory of the test.
  /// - Returns: `true` when each process exited in the time limit.
  /// - Throws: The error of `bounded(by:_:)`.
  static func eachExited(workingIn directory: URL) async throws -> Bool {
    try await bounded(by: exitLimit) {
      await waitForExitOfEach(workingIn: directory)
    }
  }

  /// Waits until each process whose working directory is `directory` exited.
  ///
  /// - Parameter directory: The working directory of the test.
  /// - Returns: `true` when each process exited, or `false` when the task was
  ///   cancelled first.
  private static func waitForExitOfEach(workingIn directory: URL) async -> Bool {
    for pid in pids(workingIn: directory) {
      guard await ProcessExitWatch.waitForExit(of: pid, isGone: { ProcessState.hasExited(pid) })
      else { return false }
    }
    return true
  }

  /// Gives each pid of this machine.
  ///
  /// - Returns: The pids, or no pid when the list cannot be read.
  private static func allPids() -> [pid_t] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + pidBufferSlack)
    let listed = proc_listallpids(&pids, Int32(pids.count) * pidSize)
    guard listed > 0 else { return [] }
    return Array(pids.prefix(Int(listed)))
  }

  /// Gives the working directory of the process `pid`.
  ///
  /// - Parameter pid: The process.
  /// - Returns: The path, or `nil` when the process cannot be read.
  private static func workingDirectory(of pid: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, pathInfoSize) == pathInfoSize else {
      return nil
    }
    return withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
  }
}
