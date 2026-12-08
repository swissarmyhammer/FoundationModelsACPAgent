import Darwin

/// The open file descriptors of this process at one moment, by kind.
///
/// The census reads the descriptor table of the process with `proc_pidinfo` and
/// `PROC_PIDLISTFDS` (`<sys/proc_info.h>`): the same table that `lsof -p` reads, with no child
/// process and no descriptor of its own. A listing of `/dev/fd` opens the folder, and thus counts
/// one descriptor of its own.
struct DescriptorCensus: Equatable {
  /// The kinds of descriptors that the report names. Each other kind (a POSIX shared memory, a
  /// semaphore, a network policy, a channel) counts in ``total`` only.
  enum Kind: CaseIterable {
    /// A file or a folder (`PROX_FDTYPE_VNODE`).
    case vnode

    /// A pipe (`PROX_FDTYPE_PIPE`).
    case pipe

    /// A socket (`PROX_FDTYPE_SOCKET`).
    case socket

    /// A kernel event queue (`PROX_FDTYPE_KQUEUE`).
    case kqueue

    /// An FSEvents device clone (`PROX_FDTYPE_FSEVENTS`).
    case fsevents

    /// The `proc_fdtype` value of the kind.
    var fdType: UInt32 {
      switch self {
      case .vnode: UInt32(PROX_FDTYPE_VNODE)
      case .pipe: UInt32(PROX_FDTYPE_PIPE)
      case .socket: UInt32(PROX_FDTYPE_SOCKET)
      case .kqueue: UInt32(PROX_FDTYPE_KQUEUE)
      case .fsevents: UInt32(PROX_FDTYPE_FSEVENTS)
      }
    }

    /// The name of the kind in the report.
    var name: String {
      switch self {
      case .vnode: "vnode"
      case .pipe: "pipe"
      case .socket: "socket"
      case .kqueue: "kqueue"
      case .fsevents: "fsevents"
      }
    }
  }

  /// The room for more entries than the size call gave. The table can grow between the size
  /// call and the read call. A read that fills the buffer is read again with a larger buffer.
  private static let spareEntryCount = 64

  /// The factor by which the buffer grows when a read fills it.
  private static let bufferGrowthFactor = 2

  /// The count of open descriptors of each `proc_fdtype` value.
  private let countsByType: [UInt32: Int]

  /// The count of all open descriptors.
  var total: Int {
    countsByType.values.reduce(0, +)
  }

  /// The count of open descriptors of `kind`.
  ///
  /// - Parameter kind: The kind.
  /// - Returns: The count.
  func count(of kind: Kind) -> Int {
    countsByType[kind.fdType, default: 0]
  }

  /// Reads the census of this process until the leftover work stops: the total is the same
  /// for `policy.stableReadCount` reads in a row.
  ///
  /// The caller first waits for the completion signal of its step, where the part has one.
  /// This poll waits only for the work that goes on after that signal, for example the write
  /// of a session file or the stop of a task. Without the poll, a later step counts that work.
  ///
  /// - Parameter policy: The interval and the counts of the poll.
  /// - Returns: The last read, marked as settled or as not settled.
  /// - Throws: ``DescriptorCensusError`` when `proc_pidinfo` fails, or the cancel of the wait.
  static func settled(by policy: SettlePolicy = .leftoverWork) async throws -> SettledCensus {
    var census = try ofThisProcess()
    var sameReads = 1
    var reads = 1
    while sameReads < policy.stableReadCount, reads < policy.readLimit {
      try await Task.sleep(for: policy.interval)
      let next = try ofThisProcess()
      sameReads = next.total == census.total ? sameReads + 1 : 1
      reads += 1
      census = next
    }
    return SettledCensus(
      census: census, isSettled: sameReads >= policy.stableReadCount, readCount: reads)
  }

  /// The census of the descriptors that are open now in this process.
  ///
  /// - Returns: The census.
  /// - Throws: ``DescriptorCensusError`` when `proc_pidinfo` fails.
  static func ofThisProcess() throws -> DescriptorCensus {
    let process = getpid()
    let byteCount = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nil, 0)
    guard byteCount > 0 else { throw DescriptorCensusError(errorNumber: errno) }
    var capacity = Int(byteCount) / MemoryLayout<proc_fdinfo>.stride + spareEntryCount
    while true {
      let entries = try readEntries(of: process, capacity: capacity)
      if entries.count < capacity {
        return DescriptorCensus(
          countsByType: Dictionary(entries.map { ($0.proc_fdtype, 1) }, uniquingKeysWith: +))
      }
      // A full buffer can hold less than the whole table: read again with a larger buffer.
      capacity *= bufferGrowthFactor
    }
  }

  /// Reads at most `capacity` entries of the descriptor table of `process`.
  ///
  /// - Parameters:
  ///   - process: The process id.
  ///   - capacity: The count of entries of the buffer.
  /// - Returns: The entries that the read gave. A count of `capacity` means a full buffer.
  /// - Throws: ``DescriptorCensusError`` when `proc_pidinfo` fails.
  private static func readEntries(of process: pid_t, capacity: Int) throws -> [proc_fdinfo] {
    var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
    let readByteCount = entries.withUnsafeMutableBytes { buffer in
      proc_pidinfo(process, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
    }
    guard readByteCount > 0 else { throw DescriptorCensusError(errorNumber: errno) }
    return Array(entries.prefix(Int(readByteCount) / MemoryLayout<proc_fdinfo>.stride))
  }

  /// The change from `earlier` to this census, as report text: the change of the total, then
  /// the change of each named kind that changed.
  ///
  /// - Parameter earlier: The census before the step.
  /// - Returns: The text, for example `+6 (pipe +6)`.
  func change(since earlier: DescriptorCensus) -> String {
    let changes = Kind.allCases.compactMap { kind -> String? in
      let change = count(of: kind) - earlier.count(of: kind)
      return change == 0 ? nil : "\(kind.name) \(Self.signed(change))"
    }
    let detail = changes.isEmpty ? "" : " (\(changes.joined(separator: ", ")))"
    return "\(Self.signed(total - earlier.total))\(detail)"
  }

  /// A count with its sign.
  ///
  /// - Parameter value: The count.
  /// - Returns: The text, for example `+3`, `0` or `-2`.
  private static func signed(_ value: Int) -> String {
    value > 0 ? "+\(value)" : "\(value)"
  }
}

/// The error of a failed `proc_pidinfo` call.
struct DescriptorCensusError: Error, CustomStringConvertible {
  /// The `errno` value of the failed call.
  let errorNumber: Int32

  /// The text of the error.
  var description: String {
    "proc_pidinfo(PROC_PIDLISTFDS) failed: \(String(cString: strerror(errorNumber)))"
  }
}

/// The rule of the poll of ``DescriptorCensus/settled(by:)``: how long it waits for the
/// leftover work of a step to stop.
struct SettlePolicy {
  /// The time between two reads.
  let interval: Duration

  /// The count of reads in a row with the same total that makes a census settled.
  let stableReadCount: Int

  /// The most reads of one wait. At this count the wait stops, and the census is marked as
  /// not settled.
  let readLimit: Int

  /// The policy of the measurement.
  ///
  /// - `interval` of 100 ms: one read costs one `proc_pidinfo` call, so 10 reads a second do
  ///   not load the process, and a short change is still seen.
  /// - `stableReadCount` of 10: one second with no open and no close. The leftover work of the
  ///   steps (a session file write, the stop of a task) ends in less time. In the runs of
  ///   2026-12-08 on the remote Mac, two runs with this window gave the same counts.
  /// - `readLimit` of 600: 60 seconds. The wait cannot run for ever, and a step whose work
  ///   goes on for a minute is not a step whose count can be read.
  static let leftoverWork = SettlePolicy(
    interval: .milliseconds(100), stableReadCount: 10, readLimit: 600)
}

/// A census that ``DescriptorCensus/settled(by:)`` read, with the mark of its wait.
struct SettledCensus {
  /// The last read of the wait.
  let census: DescriptorCensus

  /// `true` when the total stayed the same for the stable count of reads. `false` when the
  /// wait stopped at its read limit: then the count can still change, and the report marks
  /// it "NOT SETTLED".
  let isSettled: Bool

  /// The count of reads of the wait.
  let readCount: Int

  /// The count of all open descriptors of ``census``.
  var total: Int {
    census.total
  }

  /// The count of open descriptors of `kind` in ``census``.
  ///
  /// - Parameter kind: The kind.
  /// - Returns: The count.
  func count(of kind: DescriptorCensus.Kind) -> Int {
    census.count(of: kind)
  }
}
