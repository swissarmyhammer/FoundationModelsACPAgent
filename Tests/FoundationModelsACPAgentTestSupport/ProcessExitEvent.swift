import Foundation

/// The exit event of a child process. It is the one wait of the tests for the
/// end of a `Process` that they start.
///
/// It sets the `terminationHandler` of the process, so it must be made before
/// `run()`: a handler set after the exit never runs. The wait then ends at
/// the exit, with no clock and no poll.
///
/// A test does not call `Process.waitUntilExit()`. That call runs a run loop
/// on the thread of its caller, and on a thread of the cooperative pool it
/// did not return after the exit of the child, so the test run hung.
public final class ProcessExitEvent: Sendable {
  /// Whether the child exited, with its waits.
  private let exited = WatchedValue(false)

  /// Watches `process`. Call it before `process.run()`.
  ///
  /// - Parameter process: The child to watch.
  public init(watching process: Process) {
    let exited = exited
    process.terminationHandler = { _ in
      exited.update { $0 = true }
    }
  }

  /// Waits until the child exited.
  ///
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  public func wait() async throws {
    _ = try await exited.wait(for: "the exit of the child") { $0 }
  }
}
