import Dispatch
import FoundationModelsACPAgentTestSupport
import Synchronization

/// A gate that holds each synchronous read that enters it until the test
/// opens the gate (card ^bzk6xe7).
///
/// A read that enters the gate blocks its thread, as a coordinated read
/// blocks its thread while a file presenter or a sync engine holds the item.
/// The gate counts the reads that entered it, so a test waits for that event
/// and uses no clock.
///
/// ``open()`` lets each read that waits go, and each later read passes at
/// once. A test calls it on each exit path, so no thread stays in the gate
/// when the test ends early.
final class ReadGate: Sendable {
  /// The count of the reads that entered the gate, with its waits.
  let enteredReads = WatchedValue(0)

  /// The group that the waiting reads wait on. The gate holds it entered
  /// one time until ``open()``.
  private let hold = DispatchGroup()

  /// Whether ``open()`` opened the gate.
  private let isOpen = Mutex(false)

  /// Makes a closed gate.
  init() {
    hold.enter()
  }

  /// Counts the read, and blocks the thread of the read until the gate is
  /// open.
  func pass() {
    enteredReads.update { $0 += 1 }
    hold.wait()
  }

  /// Opens the gate for good. A second call does nothing.
  func open() {
    let wasOpen = isOpen.withLock { isOpen -> Bool in
      defer { isOpen = true }
      return isOpen
    }
    guard !wasOpen else { return }
    hold.leave()
  }
}
