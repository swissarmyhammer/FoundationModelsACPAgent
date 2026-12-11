import Synchronization

/// Waits that end at the cancel of the task that waits, with no clock (card ^b4zf9hh).
///
/// The shutdown of the host uses them, so a cancelled shutdown does not wait for work that does
/// not read the cancel.
enum CancellableWait {
  /// Returns when the task is cancelled, and not before.
  static func untilCancelled() async {
    // A stream that never yields: the iteration ends only at the cancel of the task. The
    // continuation stays alive until then, because the stream finishes when it goes.
    let (cancel, keep) = AsyncStream<Never>.makeStream()
    for await _ in cancel {}
    withExtendedLifetime(keep) {}
  }

  /// Runs `operation` in a task of its own, and returns when the operation ended or when the
  /// calling task is cancelled. At the cancel, it cancels the task of the operation and does not
  /// wait for its end: work that does not read the cancel goes on without a waiter.
  ///
  /// - Parameter operation: The work to wait for.
  /// - Returns: `true` when the operation ended, `false` when the cancel ended the wait first.
  @discardableResult
  static func untilEnd(of operation: @escaping @Sendable () async -> Void) async -> Bool {
    let (end, finish) = AsyncStream<Never>.makeStream()
    let ended = EndMark()
    let work = Task {
      await operation()
      ended.set()
      finish.finish()
    }
    for await _ in end {}
    let didEnd = ended.isSet
    if !didEnd {
      work.cancel()
    }
    return didEnd
  }

  /// Runs one stop of the shutdown path. The shutdown of the process waits for it only until its
  /// own cancel (``untilEnd(of:)``): a stop of a package can wait for work that does not read the
  /// cancel. Each other caller, for example a `session/close`, waits for the end of the stop.
  ///
  /// - Parameters:
  ///   - endsAtCancel: Whether a cancel of the calling task ends the wait.
  ///   - operation: The stop.
  /// - Returns: `true` when the stop ended, `false` when the cancel ended the wait first.
  @discardableResult
  static func stop(
    endsAtCancel: Bool = true, _ operation: @escaping @Sendable () async -> Void
  ) async -> Bool {
    guard endsAtCancel else {
      await operation()
      return true
    }
    return await untilEnd(of: operation)
  }

  /// Records that the operation of a wait ended.
  private final class EndMark: Sendable {
    /// Whether the operation ended.
    private let ended = Mutex(false)

    /// Whether ``set()`` ran.
    var isSet: Bool {
      ended.withLock { $0 }
    }

    /// Records the end.
    func set() {
      ended.withLock { $0 = true }
    }
  }
}
