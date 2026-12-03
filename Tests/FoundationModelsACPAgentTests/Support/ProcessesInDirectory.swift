import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport

/// The processes of this machine that have a given working directory.
///
/// A shell child of a test runs in the working directory of the test, which
/// is a new directory for each test. Thus the processes in that directory are
/// the shell children of that test.
enum ProcessesInDirectory {
  /// A function that writes the pids of this machine into a buffer, with
  /// the contract of `proc_listallpids`: with no buffer it gives the count of
  /// pids, with a buffer it gives the count that it wrote, and it gives a
  /// value below `1` when it fails.
  typealias PidLister = @Sendable (UnsafeMutableRawPointer?, Int32) -> Int32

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
  /// - Parameters:
  ///   - directory: The working directory.
  ///   - lister: The function that lists the pids of this machine.
  /// - Returns: The pids. A process that this user cannot read is not in the
  ///   list.
  /// - Throws: ``ProcessListError/unreadable(errno:)`` when the pids of this
  ///   machine cannot be read.
  static func pids(
    workingIn directory: URL, listingWith lister: PidLister = proc_listallpids
  ) throws -> [pid_t] {
    let path = resolvedPath(of: directory.path)
    return try allPids(listingWith: lister).filter { pid in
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
  /// - Parameters:
  ///   - directory: The working directory of the test.
  ///   - lister: The function that lists the pids of this machine.
  /// - Returns: `true` when each process exited in the time limit.
  /// - Throws: ``ProcessListError/unreadable(errno:)`` when the pids of this
  ///   machine cannot be read, or the error of `bounded(by:_:)`.
  static func eachExited(
    workingIn directory: URL, listingWith lister: @escaping PidLister = proc_listallpids
  ) async throws -> Bool {
    try await bounded(by: exitLimit) {
      try await waitForExitOfEach(workingIn: directory, listingWith: lister)
    }
  }

  /// Waits until each process whose working directory is `directory` exited.
  ///
  /// - Parameters:
  ///   - directory: The working directory of the test.
  ///   - lister: The function that lists the pids of this machine.
  /// - Returns: `true` when each process exited, or `false` when the task was
  ///   cancelled first.
  /// - Throws: ``ProcessListError/unreadable(errno:)`` when the pids of this
  ///   machine cannot be read.
  private static func waitForExitOfEach(
    workingIn directory: URL, listingWith lister: PidLister
  ) async throws -> Bool {
    for pid in try pids(workingIn: directory, listingWith: lister) {
      guard await ProcessExitWatch.waitForExit(of: pid, isGone: { ProcessState.hasExited(pid) })
      else { return false }
    }
    return true
  }

  /// Gives each pid of this machine.
  ///
  /// A failed count and a failed list are both errors, and not an empty
  /// list. An empty list would tell that no process runs, and a check that
  /// each process exited would then pass with no proof.
  ///
  /// - Parameter lister: The function that lists the pids of this machine.
  /// - Returns: The pids.
  /// - Throws: ``ProcessListError/unreadable(errno:)`` when the count or the
  ///   list of the pids cannot be read.
  private static func allPids(listingWith lister: PidLister) throws -> [pid_t] {
    let count = lister(nil, 0)
    guard count > 0 else { throw ProcessListError.unreadable(errno: errno) }
    var pids = [pid_t](repeating: 0, count: Int(count) + pidBufferSlack)
    let listed = pids.withUnsafeMutableBytes { buffer in
      lister(buffer.baseAddress, Int32(buffer.count))
    }
    guard listed > 0 else { throw ProcessListError.unreadable(errno: errno) }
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

/// An error of ``ProcessesInDirectory``.
enum ProcessListError: Error, Equatable {
  /// The list of the pids of this machine cannot be read. `errno` is the
  /// error of the read.
  case unreadable(errno: Int32)
}
