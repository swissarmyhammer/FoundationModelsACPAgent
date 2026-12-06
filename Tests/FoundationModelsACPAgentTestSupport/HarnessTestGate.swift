import Synchronization

// MARK: - The gate of the tests with harnesses (card ^wt1ads5)
//
// A full `swift test` run starts each test of the process at the same time.
// Each harness holds file descriptors (pipes, databases, watchers, child
// processes), so many tests that run together hold more than `OPEN_MAX`
// (10240) descriptors. Then the descriptor of a new pipe has a number of
// 10240 or more, and `posix_spawn_file_actions_adddup2` refuses it with
// `EBADF`: the spawn of a shell command or of an MCP server fails with "Bad
// file descriptor". A high machine load makes each test take longer, so more
// tests overlap and the count goes higher. The gate limits how many tests
// with harnesses run at the same time, so the count stays far below the
// limit. The gate uses no clock: a test waits until an other test releases
// its slot.

/// The gate that limits how many tests with harnesses run at the same time.
///
/// A caller takes a slot with ``acquire(whenQueued:)`` and gives it back with
/// ``release()``. When each slot is taken, the caller waits in a queue, and
/// the release gives the slot to the first caller in the queue.
///
/// The state is under a `Mutex`, and not in an actor, because the cancel
/// handler of a waiting caller runs synchronously and must take the caller
/// out of the queue at once.
public final class HarnessTestGate: Sendable {
  /// The count of tests with harnesses that run at the same time in the
  /// test process.
  ///
  /// A test with a harness holds about ten descriptors, and a large one
  /// holds a few tens. Thus this count keeps the descriptors of the tests
  /// with harnesses far below `OPEN_MAX`, with room for the tests with no
  /// harness.
  public static let sharedWidth = 64

  /// The gate of the test process, which ``ClosesHarnessesTrait`` uses.
  public static let shared = HarnessTestGate(width: sharedWidth)

  /// One caller in the queue.
  private struct Waiter {
    /// The number that tells the caller apart from the other callers.
    let ticket: Int

    /// The continuation that the release resumes.
    let continuation: CheckedContinuation<Void, any Error>
  }

  /// The state of the gate.
  private struct State {
    /// The count of slots that no caller holds.
    var freeSlots: Int

    /// The callers that wait for a slot, in arrival order.
    var waiters: [Waiter] = []

    /// The ticket of the next caller.
    var nextTicket = 0
  }

  /// What a caller gets when it asks for a slot.
  private enum Admission {
    /// The caller has a slot.
    case admitted

    /// The caller was cancelled before it got a slot.
    case cancelled

    /// The caller waits in the queue.
    case queued
  }

  /// The state, under one lock.
  private let state: Mutex<State>

  /// Makes a gate with `width` slots.
  ///
  /// - Parameter width: The count of callers that can hold a slot at the
  ///   same time.
  public init(width: Int) {
    state = Mutex(State(freeSlots: width))
  }

  /// Takes one slot. When each slot is taken, waits until a release gives
  /// one to this caller.
  ///
  /// - Parameter whenQueued: Called one time when the caller goes into the
  ///   queue, before it waits. A test uses it to know that the caller waits.
  /// - Throws: `CancellationError` when the task of the caller is cancelled
  ///   before it gets a slot. The caller then holds no slot.
  public func acquire(whenQueued: @Sendable () -> Void = {}) async throws {
    let ticket = state.withLock { state in
      defer { state.nextTicket += 1 }
      return state.nextTicket
    }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        switch admit(ticket: ticket, continuation: continuation) {
        case .admitted:
          continuation.resume()
        case .cancelled:
          continuation.resume(throwing: CancellationError())
        case .queued:
          whenQueued()
        }
      }
    } onCancel: {
      withdraw(ticket: ticket)?.resume(throwing: CancellationError())
    }
  }

  /// Gives back one slot. The first caller in the queue gets it, or the
  /// slot becomes free when no caller waits.
  public func release() {
    let next = state.withLock { state -> Waiter? in
      guard !state.waiters.isEmpty else {
        state.freeSlots += 1
        return nil
      }
      return state.waiters.removeFirst()
    }
    next?.continuation.resume()
  }

  /// Gives a slot to the caller with `ticket`, or puts it into the queue.
  ///
  /// The check of the cancel is under the lock. Thus a cancel handler that
  /// ran before the caller went into the queue, and so found no caller to
  /// take out, cannot leave the caller in the queue.
  ///
  /// - Parameters:
  ///   - ticket: The ticket of the caller.
  ///   - continuation: The continuation of the caller.
  /// - Returns: The admission of the caller.
  private func admit(
    ticket: Int, continuation: CheckedContinuation<Void, any Error>
  ) -> Admission {
    state.withLock { state in
      if Task.isCancelled {
        return .cancelled
      }
      if state.freeSlots > 0 {
        state.freeSlots -= 1
        return .admitted
      }
      state.waiters.append(Waiter(ticket: ticket, continuation: continuation))
      return .queued
    }
  }

  /// Takes the caller with `ticket` out of the queue.
  ///
  /// - Parameter ticket: The ticket of the caller.
  /// - Returns: The continuation of the caller, or `nil` when the caller is
  ///   not in the queue.
  private func withdraw(ticket: Int) -> CheckedContinuation<Void, any Error>? {
    state.withLock { state in
      guard let index = state.waiters.firstIndex(where: { $0.ticket == ticket }) else {
        return nil
      }
      return state.waiters.remove(at: index).continuation
    }
  }
}
