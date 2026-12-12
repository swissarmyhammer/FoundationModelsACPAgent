/// The tasks that wait for an event of a key, in the locked state of their owner.
///
/// The owner keeps one value in the state behind its lock. A task waits with
/// ``wait(admit:withdraw:)``: under the lock, the owner either keeps the continuation of the task
/// (``add(_:for:ticket:)``) or tells that the wait is over. The event of a key resumes each
/// continuation of that key (``removeAll(for:)``). A cancel of the task withdraws its continuation
/// (``remove(ticket:)``) and resumes it at once. Each continuation leaves the value under the lock
/// before it is resumed, so it is resumed exactly one time.
///
/// The state is under a lock and not in an actor: the cancel handler of a wait runs synchronously
/// in `cancel()`, and it resumes the wait there, with no hop to an actor.
struct KeyedWaiters<Key: Hashable & Sendable>: Sendable {
  /// The continuation of one waiting task.
  typealias Continuation = CheckedContinuation<Void, Never>

  /// One waiting task.
  private struct Waiter: Sendable {
    /// The key whose event the task waits for.
    let key: Key

    /// The continuation of the task.
    let continuation: Continuation
  }

  /// Each waiting task, by its ticket.
  private var waiters: [Int: Waiter] = [:]

  /// The ticket of the next wait.
  private var nextTicket = 0

  /// The number of tasks that wait now.
  var count: Int {
    waiters.count
  }

  /// The key of each task that waits now. A key is in the list one time for each of its waits.
  var keys: [Key] {
    waiters.values.map(\.key)
  }

  /// Gives the ticket of a new wait.
  ///
  /// - Returns: The ticket.
  mutating func makeTicket() -> Int {
    defer { nextTicket += 1 }
    return nextTicket
  }

  /// Keeps the continuation of a task that waits for the event of `key`.
  ///
  /// - Parameters:
  ///   - continuation: The continuation of the task.
  ///   - key: The key whose event the task waits for.
  ///   - ticket: The ticket of the wait (``makeTicket()``).
  mutating func add(_ continuation: Continuation, for key: Key, ticket: Int) {
    waiters[ticket] = Waiter(key: key, continuation: continuation)
  }

  /// Takes out the continuation of one wait.
  ///
  /// - Parameter ticket: The ticket of the wait.
  /// - Returns: The continuation, or `nil` when the wait already left.
  mutating func remove(ticket: Int) -> Continuation? {
    waiters.removeValue(forKey: ticket)?.continuation
  }

  /// Takes out the continuation of each wait for the event of `key`.
  ///
  /// - Parameter key: The key of the event.
  /// - Returns: The continuations. The caller resumes them after it leaves the lock.
  mutating func removeAll(for key: Key) -> [Continuation] {
    let tickets = waiters.filter { $0.value.key == key }.map(\.key)
    return tickets.compactMap { waiters.removeValue(forKey: $0)?.continuation }
  }

  /// Waits until the owner resumes the continuation that `admit` kept, or until the task is
  /// cancelled.
  ///
  /// A cancel before `admit` finds no continuation to withdraw. So after `admit` kept the
  /// continuation, the wait reads the cancel flag again and withdraws the continuation itself.
  /// The withdraw takes the continuation out under the lock, so only one of the two resumes it.
  ///
  /// - Parameters:
  ///   - admit: Under the lock of the owner, keeps the continuation (``add(_:for:ticket:)``) and
  ///     returns `true`, or returns `false` when the wait is over. The wait then resumes at once.
  ///   - withdraw: Under the lock of the owner, takes out the continuation of this wait
  ///     (``remove(ticket:)``).
  static func wait(
    admit: (Continuation) -> Bool, withdraw: @Sendable () -> Continuation?
  ) async {
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: Continuation) in
        guard admit(continuation) else {
          continuation.resume()
          return
        }
        if Task.isCancelled {
          withdraw()?.resume()
        }
      }
    } onCancel: {
      withdraw()?.resume()
    }
  }
}
