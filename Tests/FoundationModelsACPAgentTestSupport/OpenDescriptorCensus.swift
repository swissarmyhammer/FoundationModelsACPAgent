import Darwin
import Foundation

/// The open descriptors of this process at one moment: how many, and the highest number.
///
/// A spawn of a child with a pipe fails with `EBADF` ("Bad file descriptor") when a descriptor of
/// the spawn has a number of `OPEN_MAX` (10240) or more, also when the soft `RLIMIT_NOFILE` is
/// higher (`ProcessDescriptorLimit`). A test that spawns a child gives this census in its failure,
/// so a failed spawn names its cause: a process that holds many descriptors, or a double close
/// (card ^7jvqgkr).
public struct OpenDescriptorCensus: Sendable, Equatable, CustomStringConvertible {
  /// The room for more entries than the size call gave: the table can grow between the size call
  /// and the read call.
  private static let spareEntryCount = 64

  /// How many descriptors are open.
  public let count: Int

  /// The highest number of an open descriptor, or `-1` when none is open.
  public let highest: Int32

  /// Makes a census.
  ///
  /// - Parameters:
  ///   - count: How many descriptors are open.
  ///   - highest: The highest number of an open descriptor.
  public init(count: Int, highest: Int32) {
    self.count = count
    self.highest = highest
  }

  /// Reads the descriptor table of this process with `proc_pidinfo` and `PROC_PIDLISTFDS`: the
  /// table that `lsof -p` reads, with no child process and no descriptor of its own.
  ///
  /// - Returns: The census, or `nil` when the system gives no table.
  public static func ofThisProcess() -> OpenDescriptorCensus? {
    let pid = getpid()
    let entrySize = MemoryLayout<proc_fdinfo>.stride
    var capacity = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / entrySize + spareEntryCount
    while true {
      var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
      let bytes = proc_pidinfo(
        pid, PROC_PIDLISTFDS, 0, &entries, Int32(capacity * entrySize))
      guard bytes > 0 else {
        return nil
      }
      let used = Int(bytes) / entrySize
      if used < capacity {
        return OpenDescriptorCensus(
          count: used, highest: entries.prefix(used).map(\.proc_fd).max() ?? -1)
      }
      capacity *= 2
    }
  }

  /// The numbers of the open descriptors of another process, from the same table. The table of
  /// a child is complete when `Process.run()` returns: the spawn returns after the exec, and the
  /// exec closed each close-on-exec descriptor.
  ///
  /// - Parameter pid: The process, a child of this process or a process of the same user.
  /// - Returns: The sorted numbers, or `nil` when the system gives no table.
  public static func descriptors(ofProcess pid: pid_t) -> [Int32]? {
    let entrySize = MemoryLayout<proc_fdinfo>.stride
    var capacity = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / entrySize + spareEntryCount
    while true {
      var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
      let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &entries, Int32(capacity * entrySize))
      guard bytes > 0 else {
        return nil
      }
      let used = Int(bytes) / entrySize
      if used < capacity {
        return entries.prefix(used).map(\.proc_fd).sorted()
      }
      capacity *= 2
    }
  }

  /// Whether a descriptor has a number that a spawn refuses: `OPEN_MAX` or more.
  public var hasDescriptorBeyondTheSpawnLimit: Bool {
    highest >= OPEN_MAX
  }

  /// The census as a line for a failure message. It says when the cause is a descriptor beyond
  /// the spawn limit.
  public var description: String {
    let base = "\(count) open descriptors, the highest is \(highest)"
    return hasDescriptorBeyondTheSpawnLimit
      ? "\(base): a descriptor at or above OPEN_MAX (\(OPEN_MAX)) fails a spawn with EBADF"
      : base
  }
}

/// The error of a failed spawn in a test, with the census of the open descriptors of the process.
public struct SpawnFailure: Error, CustomStringConvertible {
  /// The error of the spawn.
  public let underlying: any Error

  /// The census when the spawn failed, or `nil` when the system gave none.
  public let census: OpenDescriptorCensus?

  /// Makes the error with the census of now.
  ///
  /// - Parameter underlying: The error of the spawn.
  public init(_ underlying: any Error) {
    self.underlying = underlying
    census = OpenDescriptorCensus.ofThisProcess()
  }

  /// The error of the spawn and the census.
  public var description: String {
    "the spawn failed: \(underlying); \(census.map(\.description) ?? "no census")"
  }
}
