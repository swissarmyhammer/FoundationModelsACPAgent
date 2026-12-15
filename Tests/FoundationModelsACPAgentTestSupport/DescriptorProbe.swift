import Darwin
import FolderWatch
import Foundation
import Synchronization

/// A sampler of the descriptors of the test process, for the diagnosis of a run that comes near
/// `OPEN_MAX` (card ^7jvqgkr).
///
/// It runs only when the environment has `SWT_FD_PROBE` (the remote script forwards each `SWT_*`
/// variable). Every half second it reads the descriptor table, and it writes one line to
/// standard error when the count is a new peak, and one line every ten seconds: the count by
/// type, the live routes and system watchers of FolderWatch, and how many tests hold a slot of
/// ``HarnessTestGate``. The lines start with `fdprobe`, so a log filter finds them.
enum DescriptorProbe {
  /// Starts the sampler once, when the environment asks for it.
  static func startIfAsked() {
    guard ProcessInfo.processInfo.environment["SWT_FD_PROBE"] != nil else { return }
    started.withLock { isStarted in
      guard !isStarted else { return }
      isStarted = true
      let thread = Thread { run() }
      thread.name = "fdprobe"
      thread.start()
    }
  }

  private static let started = Mutex(false)

  /// How many descriptors of each kind the table holds.
  private static func kinds() -> (total: Int, byKind: [String: Int]) {
    let pid = getpid()
    let size = MemoryLayout<proc_fdinfo>.stride
    var capacity = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)) / size + 256
    var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
    var bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &entries, Int32(capacity * size))
    while Int(bytes) / size >= capacity {
      capacity *= 2
      entries = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
      bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &entries, Int32(capacity * size))
    }
    var byKind: [String: Int] = [:]
    for entry in entries.prefix(max(0, Int(bytes) / size)) {
      let name: String
      switch Int32(entry.proc_fdtype) {
      case PROX_FDTYPE_VNODE: name = "vnode"
      case PROX_FDTYPE_SOCKET: name = "socket"
      case PROX_FDTYPE_PIPE: name = "pipe"
      case PROX_FDTYPE_KQUEUE: name = "kqueue"
      case PROX_FDTYPE_FSEVENTS: name = "fsevents"
      default: name = "other\(entry.proc_fdtype)"
      }
      byKind[name, default: 0] += 1
    }
    return (byKind.values.reduce(0, +), byKind)
  }

  private static func run() {
    var peak = 0
    var ticks = 0
    while true {
      let (total, byKind) = kinds()
      ticks += 1
      if total > peak + 200 || ticks % 20 == 0 {
        peak = max(peak, total)
        let text = byKind.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        FileHandle.standardError.write(
          Data(
            ("fdprobe total=\(total) peak=\(peak) \(text) routes=\(FolderWatcher.liveRouteCount) "
              + "watchers=\(FolderWatcher.liveSystemWatcherCount) slotsHeld=\(HarnessTestGate.heldSlots)\n")
              .utf8))
      }
      usleep(500_000)
    }
  }
}
