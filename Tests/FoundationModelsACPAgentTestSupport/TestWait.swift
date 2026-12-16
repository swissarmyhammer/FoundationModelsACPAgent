import Foundation
import Synchronization
import Testing

/// The deadline of each shared wait that a test uses, and the error of a wait that passed it.
///
/// A `.timeLimit` trait is not the tool: Swift Testing starts the clock of each test at the start
/// of the run, so a test that waits behind ``HarnessTestGate`` would trip it with no fault of its
/// own. The deadline goes where the waiting is: each wait counts it from its own entry, thus from
/// a point where the test holds its gate slot. A wait that passes it fails the test with a message
/// that names the condition and the last thing the wait saw. The clock is only the failure path:
/// a wait that succeeds ends on its condition and cancels the timer.
///
/// The deadline is the last failure path, for a wait whose producer hangs. A wait whose producer
/// ended does not go on to it: the producer says that it ended (``WatchedValue/end(at:)``), and
/// each wait for a condition that did not come fails at once with ``WaitEndedOnFailure``. The
/// recorders of a harness end with its connection, and a wait on a stream ends with the stream.
public enum TestWait {
  /// The longest time that one wait of a test can take, counted from the entry of the wait.
  ///
  /// SOURCE: measured on 2026-12-13, with a temporary line in `WatchedValue.wait(for:until:)` and
  /// `ObservedValue.wait(for:until:)` that printed the time from the entry of a wait to its success.
  /// That time starts at the entry of the wait, so it holds the work of the test and no queue of
  /// `HarnessTestGate`. Two filtered runs on the remote Mac: the families of the elicitation,
  /// permission, hot resume, relay, shutdown and prompt suites (253 tests in parallel, 358 waits),
  /// and each suite that this change touched (1117 tests in parallel, 811 waits).
  /// The longest single wait of both runs was 1.16 s (the wait for an elicitation to reach the
  /// client, in the first run). The deadline is 100 times that: 116 s, rounded up to 120 s. The
  /// factor is the room for a full run, where about 3000 tests share the cooperative pool and a
  /// wait takes a multiple of its time in a filtered run. A wait that is not done after 120 s
  /// does not wait for work: it waits for an event that does not come.
  ///
  /// On a CI runner (the environment names `CI`) the limit is five times as long: the runners are
  /// shared, and the full run took 983 s there against 193 s on an idle Mac, so a wait of 1 s took
  /// more than 120 s with no fault of the test. A local run keeps 120 s and fails fast.
  public static let limit: Duration = {
    let seconds = isCI ? 120 * ciFactor : 120
    return .seconds(seconds)
  }()

  /// How many times longer a wait may take on a CI runner than on a developer Mac.
  public static let ciFactor = 5

  /// Whether the process runs on a CI runner: the environment has a `CI` variable that is not
  /// empty, `false` or `0`.
  public static var isCI: Bool {
    guard let value = ProcessInfo.processInfo.environment["CI"]?.lowercased() else { return false }
    return !["", "false", "0"].contains(value)
  }

  /// A shorter deadline for the tests of the waits themselves. It is a task local, so a wait
  /// that a test starts inside ``withDeadline(_:operation:)`` reads it, and no other test does.
  @TaskLocal public static var shortenedDeadline: Duration?

  /// The deadline of a wait that starts now: ``limit``, or the shortened one of the tests of the
  /// waits.
  public static var deadline: Duration { shortenedDeadline ?? limit }

  /// Runs `operation` with a shorter deadline, for the test of a wait that must fail.
  ///
  /// - Parameters:
  ///   - deadline: The deadline of each wait that `operation` starts.
  ///   - operation: The test body.
  /// - Returns: The value of `operation`.
  public static func withDeadline<Value>(
    _ deadline: Duration, operation: () async throws -> Value
  ) async rethrows -> Value {
    try await $shortenedDeadline.withValue(deadline, operation: operation)
  }

  /// The text that a wait gives as the last thing it saw, cut to its tail so a long record does
  /// not bury the message.
  ///
  /// - Parameter value: The value that the wait last saw.
  /// - Returns: The description of the value, at most `limit` characters from its end.
  public static func lastSeen(_ value: Any, limit: Int = 4000) -> String {
    let text = String(describing: value)
    guard text.count > limit else { return text }
    return "..." + text.suffix(limit)
  }

  /// A timer that runs `expire` after ``deadline``, and ends with a cancel of its task. The
  /// caller cancels it on each exit path of the wait, so no timer stays after a wait.
  ///
  /// - Parameter expire: The failure path of the wait.
  /// - Returns: The timer task. Cancel it when the wait ends.
  public static func timer(_ expire: @escaping @Sendable () -> Void) -> Task<Void, Never> {
    Task {
      do {
        try await Task.sleep(for: deadline)
      } catch {
        return
      }
      expire()
    }
  }

  /// The task of a guarded wait, which the timer cancels. It is valid only while the wait runs.
  private struct GuardedTask: @unchecked Sendable {
    /// The unsafe handle of the task.
    let task: UnsafeCurrentTask
  }

  /// The state of a guarded wait.
  private struct GuardState {
    /// The task to cancel, while the wait runs.
    var target: GuardedTask?
  }

  /// Runs `body`, a wait of the test body itself, for example a loop over an `AsyncStream`
  /// iterator, and at ``deadline`` records a failure of the test that names `condition` and the
  /// last thing seen, and cancels the task of the wait so `body` returns.
  ///
  /// The clock is the failure path only: a `body` that returns cancels the timer, and the
  /// timer ends before this call returns, so it never touches a task that ended. A wait that
  /// returns at its deadline has its failure recorded before it returns.
  ///
  /// `seen` runs while the wait still holds its task: it must not wait for the guarded task.
  ///
  /// - Parameters:
  ///   - condition: What the wait is for.
  ///   - seen: Gives the last thing the wait saw. It runs at the deadline.
  ///   - sourceLocation: The line the failure is reported at.
  ///   - body: The wait.
  /// - Returns: The value of `body`.
  public static func guarding<Value>(
    _ condition: String, seen: @escaping @Sendable () -> String = { "nothing was recorded" },
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column),
    isolation: isolated (any Actor)? = #isolation,
    _ body: () async throws -> Value
  ) async rethrows -> Value {
    let state = Mutex(GuardState())
    let current = withUnsafeCurrentTask { task in task.map { GuardedTask(task: $0) } }
    state.withLock { $0.target = current }
    let timer = timer {
      // The failure is recorded before the cancel, in one step with it: `body` returns only after
      // the lock is free, so the caller of a wait that returned at its deadline finds the failure.
      state.withLock { state in
        guard let target = state.target else { return }
        Issue.record(
          Comment(
            rawValue: ConditionWaitTimedOut(condition: condition, lastSeen: seen()).description),
          sourceLocation: sourceLocation)
        target.task.cancel()
      }
    }
    defer {
      timer.cancel()
      state.withLock { $0.target = nil }
    }
    return try await body()
  }
}

/// The error of a wait that passed ``TestWait/deadline`` before its condition came. It fails the
/// test, and the test does not hold the run.
public struct ConditionWaitTimedOut: Error, CustomStringConvertible {
  /// The name of the condition that did not come.
  public let condition: String

  /// The last thing the wait saw, for the diagnosis.
  public let lastSeen: String

  /// Makes the error of a wait that passed its deadline.
  ///
  /// - Parameters:
  ///   - condition: The name of the condition that did not come.
  ///   - lastSeen: The last thing the wait saw.
  public init(condition: String, lastSeen: String) {
    self.condition = condition
    self.lastSeen = lastSeen
  }

  /// The failure message. It names the condition, the deadline and the last thing seen.
  public var description: String {
    "the wait for \(condition) passed its deadline of \(TestWait.deadline) before the condition "
      + "came. Last seen: \(lastSeen)"
  }
}

extension AsyncIteratorProtocol where Failure == Never {
  /// The next element of a stream that a test waits on, with ``TestWait/deadline``: a stream that
  /// gives no element by then fails the test with a message that names the wait.
  ///
  /// - Parameters:
  ///   - what: What the wait is for, for the failure message.
  ///   - sourceLocation: The line the failure is reported at.
  /// - Returns: The next element, or `nil` at the end of the stream or after the deadline.
  public mutating func nextWithDeadline(
    _ what: String,
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column)
  ) async -> Element? {
    await TestWait.guarding(what, sourceLocation: sourceLocation) {
      await self.next(isolation: nil)
    }
  }
}

extension AsyncIteratorProtocol where Failure == any Error {
  /// The next element of a throwing stream that a test waits on, with ``TestWait/deadline``.
  ///
  /// - Parameters:
  ///   - what: What the wait is for, for the failure message.
  ///   - sourceLocation: The line the failure is reported at.
  /// - Returns: The next element, or `nil` at the end of the stream or after the deadline.
  /// - Throws: The error of the stream.
  public mutating func nextWithDeadline(
    _ what: String,
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column)
  ) async throws -> Element? {
    try await TestWait.guarding(what, sourceLocation: sourceLocation) {
      try await self.next(isolation: nil)
    }
  }
}

extension TestWait {
  /// The first element of `sequence` that `matches`, with ``deadline``.
  ///
  /// - Parameters:
  ///   - sequence: The stream the test waits on.
  ///   - what: What the wait is for, for the failure message.
  ///   - sourceLocation: The line the failure is reported at.
  ///   - matches: Tells whether an element is the one wanted. The default takes the first one.
  /// - Returns: The element, or `nil` when the stream ended first or the deadline passed.
  public static func first<Sequence: AsyncSequence>(
    of sequence: Sequence, _ what: String,
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column),
    where matches: (Sequence.Element) -> Bool = { _ in true }
  ) async rethrows -> Sequence.Element? {
    try await guarding(what, sourceLocation: sourceLocation) {
      for try await element in sequence where matches(element) {
        return element
      }
      return nil
    }
  }
}

extension TestWait {
  /// Yields until `condition` is true, for a fact that a test cannot observe by an event. At
  /// ``deadline`` it records a failure of the test that names the fact and what was last seen,
  /// and returns. The clock is read only to find the deadline: a fact that comes ends the wait.
  ///
  /// - Parameters:
  ///   - what: What the wait is for.
  ///   - seen: Gives the last thing the wait saw, for the failure message.
  ///   - sourceLocation: The line the failure is reported at.
  ///   - condition: The fact.
  public static func yieldUntil(
    _ what: String, seen: () async -> String = { "nothing was recorded" },
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column),
    _ condition: () async -> Bool
  ) async {
    let limit = ContinuousClock.now.advanced(by: deadline)
    while await !condition() {
      if ContinuousClock.now >= limit || Task.isCancelled {
        let error = ConditionWaitTimedOut(condition: what, lastSeen: await seen())
        Issue.record(Comment(rawValue: error.description), sourceLocation: sourceLocation)
        return
      }
      await Task.yield()
    }
  }
}
