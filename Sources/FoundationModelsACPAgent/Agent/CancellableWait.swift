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
  static func untilEnd(of operation: @escaping @Sendable () async -> Void) async {
    let (end, finish) = AsyncStream<Never>.makeStream()
    let work = Task {
      await operation()
      finish.finish()
    }
    for await _ in end {}
    if Task.isCancelled {
      work.cancel()
    }
  }
}
