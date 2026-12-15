import Synchronization

// MARK: - The FIFO queue of slots
//
// The gate of the tests with harnesses (``HarnessTestGate``) and the model
// lock of a queued scripted model (``ScriptedPassCounter``) both let a fixed
// count of callers in, and keep the other callers in a queue in arrival
// order. A cancel takes a waiting caller out of the queue at once. This one
// type holds that queue for both. It uses no clock: a caller waits until an
// other caller releases its slot.

/// A FIFO counting semaphore: a fixed count of slots, and a queue of the
/// callers that wait for one.
///
/// A caller takes a slot with ``tryAcquire()`` or ``acquire(whenQueued:)``,
/// and gives it back with ``release()``. When each slot is taken, an
/// ``acquire(whenQueued:)`` waits in the queue, and the release gives the
/// slot to the first caller in the queue.
///
/// The state is under a `Mutex`, and not in an actor, because the cancel
/// handler of a waiting caller runs synchronously and must take the caller
/// out of the queue at once.
public final class SlotQueue: Sendable {
  /// One caller in the queue.
  private struct Waiter {
    /// The number that tells the caller apart from the other callers.
    let ticket: Int

    /// The continuation that the release resumes.
    let continuation: CheckedContinuation<Void, any Error>
  }

  /// The state of the queue.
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

  /// The count of slots of the queue.
  private let width: Int

  /// The state, under one lock.
  private let state: Mutex<State>

  /// Makes a queue with `width` slots.
  ///
  /// - Parameter width: The count of callers that can hold a slot at the
  ///   same time. It must be one or more.
  public init(width: Int) {
    precondition(width > 0, "a SlotQueue needs one slot or more")
    self.width = width
    state = Mutex(State(freeSlots: width))
  }

  /// How many slots callers hold now.
  public var heldSlots: Int { state.withLock { width - $0.freeSlots } }

  /// Takes one slot when a slot is free, and does not wait.
  ///
  /// - Returns: `true` when the caller has a slot now, and `false` when
  ///   each slot is taken.
  public func tryAcquire() -> Bool {
    state.withLock { state in
      guard state.freeSlots > 0 else {
        return false
      }
      state.freeSlots -= 1
      return true
    }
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
  ///   not in the queue: it has a slot already.
  private func withdraw(ticket: Int) -> CheckedContinuation<Void, any Error>? {
    state.withLock { state in
      guard let index = state.waiters.firstIndex(where: { $0.ticket == ticket }) else {
        return nil
      }
      return state.waiters.remove(at: index).continuation
    }
  }
}
