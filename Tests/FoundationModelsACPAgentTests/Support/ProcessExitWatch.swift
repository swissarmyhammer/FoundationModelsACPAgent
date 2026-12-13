import Dispatch
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

/// The wait for the exit of a process of this machine.
///
/// The wait watches the process with a kernel event source (a process
/// source for `exit`), so it uses no clock and no poll.
enum ProcessExitWatch {
  /// Waits until the process `pid` exited.
  ///
  /// The source is armed first. A process that exited before the arm sends
  /// no event, so after the arm the wait reads one time, with `isGone`,
  /// whether the process is already gone. A process that is a zombie still
  /// answers `kill(pid, 0)`, so the caller gives that read, for example
  /// ``ProcessState/hasExited(_:)``.
  ///
  /// The end of the wait is the result. Do not read the state of `pid`
  /// again after the wait: the kernel sends the exit event before it makes
  /// the process a zombie, and after the reap the system can give the pid
  /// to a new process.
  ///
  /// A cancel of the task, for example by the time limit of a test, ends the
  /// wait with `false`. So a process that does not exit fails the test, and
  /// the test run continues.
  ///
  /// - Parameters:
  ///   - pid: The process to watch.
  ///   - isGone: Tells if the process is gone. It is read one time, after
  ///     the arm.
  /// - Returns: `true` when the process exited, or `false` when the task was
  ///   cancelled first.
  @discardableResult
  static func waitForExit(of pid: pid_t, isGone: @escaping @Sendable () -> Bool) async -> Bool {
    let queue = DispatchQueue(label: "ProcessExitWatch")
    let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
    let exited = OneShot()
    source.setEventHandler {
      exited.fire(true)
    }
    defer { source.cancel() }
    let timer = TestWait.timer {
      Issue.record(
        Comment(
          rawValue: ConditionWaitTimedOut(
            condition: "the exit of process \(pid)",
            lastSeen: "the process is not gone"
          ).description))
      exited.fire(false)
    }
    defer { timer.cancel() }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        exited.arm(continuation)
        source.resume()
        queue.async {
          if isGone() {
            exited.fire(true)
          }
        }
      }
    } onCancel: {
      exited.fire(false)
    }
  }
}
