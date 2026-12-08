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

  /// The room for more entries than the size call gave: the table can grow between the size
  /// call and the read call, and the read must stay whole.
  private static let spareEntryCount = 64

  /// The time between two reads of a settled census.
  private static let settleInterval = Duration.milliseconds(100)

  /// The count of reads in a row with the same total that make a census settled: one second
  /// with no open and no close.
  private static let settledReadCount = 10

  /// The most reads of a settled census: 60 seconds. A process that never settles gives the
  /// last read.
  private static let settleReadLimit = 600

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

  /// The census of this process when the work that runs in the background opens and closes
  /// no descriptor: the total is the same for ``settledReadCount`` reads in a row. Work that a
  /// step starts (a write of a session file, a pass of an index) can go on after the step
  /// returns, and a census during that work counts it in the next step.
  ///
  /// - Returns: The settled census, or the last read when the total did not settle in
  ///   ``settleReadLimit`` reads.
  /// - Throws: ``DescriptorCensusError`` when `proc_pidinfo` fails, or the cancel of the wait.
  static func settled() async throws -> DescriptorCensus {
    var census = try ofThisProcess()
    var sameReads = 1
    var reads = 1
    while sameReads < settledReadCount, reads < settleReadLimit {
      try await Task.sleep(for: settleInterval)
      let next = try ofThisProcess()
      sameReads = next.total == census.total ? sameReads + 1 : 1
      reads += 1
      census = next
    }
    return census
  }

  /// The census of the descriptors that are open now in this process.
  ///
  /// - Returns: The census.
  /// - Throws: ``DescriptorCensusError`` when `proc_pidinfo` fails.
  static func ofThisProcess() throws -> DescriptorCensus {
    let process = getpid()
    let byteCount = proc_pidinfo(process, PROC_PIDLISTFDS, 0, nil, 0)
    guard byteCount > 0 else { throw DescriptorCensusError(errorNumber: errno) }
    let capacity = Int(byteCount) / MemoryLayout<proc_fdinfo>.stride + spareEntryCount
    var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
    let readByteCount = entries.withUnsafeMutableBytes { buffer in
      proc_pidinfo(process, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
    }
    guard readByteCount > 0 else { throw DescriptorCensusError(errorNumber: errno) }
    let entryCount = Int(readByteCount) / MemoryLayout<proc_fdinfo>.stride
    return DescriptorCensus(
      countsByType: Dictionary(
        entries.prefix(entryCount).map { ($0.proc_fdtype, 1) }, uniquingKeysWith: +))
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
