import Synchronization

/// The error of a wait for a condition that ended before the condition came:
/// the task of the wait was cancelled.
///
/// A wait for a condition that never comes ends when its task is cancelled,
/// and then it throws this error. It also ends at ``TestWait/deadline``, and
/// then it throws ``ConditionWaitTimedOut``.
public struct ConditionWaitCancelled: Error, CustomStringConvertible {
  /// The name of the condition that did not come.
  public let condition: String

  /// Makes the error of a cancelled wait.
  ///
  /// - Parameter condition: The name of the condition that did not come.
  public init(condition: String) {
    self.condition = condition
  }

  /// The failure message. It names the condition that did not come.
  public var description: String {
    "the wait for \(condition) was cancelled before the condition came"
  }
}

/// The error of a wait that ended on a failure event before its condition
/// came (test rule T1).
///
/// Each wait of a test also ends on the event that tells that the
/// condition cannot come now: the stream ended, the connection closed, the
/// session closed, or the run settled. Then the wait throws this error, and
/// the test fails at once. It does not wait for ``TestWait/deadline``.
public struct WaitEndedOnFailure: Error, CustomStringConvertible {
  /// The name of the condition that did not come.
  public let condition: String

  /// The name of the failure event that ended the wait.
  public let event: String

  /// The last thing the wait saw, as a wait that passed its deadline names it, or the empty text
  /// for no record.
  public var lastSeen: String

  /// What the wait saw, for the diagnosis of a failure that does not come again, or the empty
  /// text for no record.
  public var trace: String

  /// Makes the error of a wait that ended on a failure event.
  ///
  /// - Parameters:
  ///   - condition: The name of the condition that did not come.
  ///   - event: The name of the failure event that ended the wait.
  ///   - lastSeen: The last thing the wait saw.
  ///   - trace: What the wait saw, for the diagnosis.
  public init(condition: String, event: String, lastSeen: String = "", trace: String = "") {
    self.condition = condition
    self.event = event
    self.lastSeen = lastSeen
    self.trace = trace
  }

  /// The failure message. It names the condition and the event, and it gives the last thing seen
  /// and the trace.
  public var description: String {
    var text = "the wait for \(condition) ended at \(event) before the condition came"
    if !lastSeen.isEmpty {
      text += ". Last seen: \(lastSeen)"
    }
    return trace.isEmpty ? text : text + "\n" + trace
  }
}

/// A value that a test changes, and on which a test can wait until a
/// condition over the value is true.
///
/// The value and the waits are under one lock, and not in an actor: the
/// cancellation handler of a wait runs synchronously, and it must remove
/// its wait at once. Each wait resumes exactly one time: by the change that
/// makes its condition true, by the end of the producer of the value
/// (``end(at:)``), by the deadline, or by the cancellation of its task. The
/// one that removes the wait from the lock resumes it.
///
/// The one that changes the value is its producer. When the producer can
/// make no more change, for example because its connection closed, it calls
/// ``end(at:)``. A condition that is false then stays false, so each wait
/// for it fails at once, and a test that can no longer succeed does not wait
/// for the deadline.
public final class WatchedValue<Value: Sendable>: Sendable {
  /// One suspended wait.
  private struct Wait {
    /// The name of the condition of the wait.
    let condition: String

    /// Tells if the condition of the wait is true for a value.
    let isMet: @Sendable (Value) -> Bool

    /// The continuation of the wait.
    let continuation: CheckedContinuation<Value, any Error>
  }

  /// What the lock decides for a wait that asks to be kept.
  private enum Admission {
    /// The condition is true for this value.
    case met(Value)

    /// The task of the wait is cancelled.
    case cancelled

    /// The producer ended at this event, with this last value.
    case ended(String, Value)

    /// The wait is kept.
    case kept
  }

  /// The value and its waits.
  private struct State {
    /// The value of now.
    var value: Value

    /// The suspended waits. The key of a wait is its token.
    var waits: [Int: Wait] = [:]

    /// The token of the next wait.
    var nextToken = 0

    /// The event that ended the producer of the value, or `nil` while the producer can still
    /// change the value.
    var endEvent: String?

    /// The tests that wait until a count of waits is kept, with that
    /// count. The key of a watcher is its token.
    var keptWatchers: [Int: (count: Int, continuation: CheckedContinuation<Void, any Error>)] = [:]
  }

  /// The state, under a lock because a change, a wait and a cancellation
  /// can come from different tasks.
  private let state: Mutex<State>

  /// Describes a value for the message of a wait that passed its deadline.
  private let describe: @Sendable (Value) -> String

  /// Makes a watched value.
  ///
  /// - Parameters:
  ///   - initialValue: The value before the first change.
  ///   - describe: Describes the value for the failure of a wait that passed its deadline. The
  ///     default is the description of the value.
  public init(
    _ initialValue: Value,
    describe: @escaping @Sendable (Value) -> String = { TestWait.lastSeen($0) }
  ) {
    state = Mutex(State(value: initialValue))
    self.describe = describe
  }

  /// The value of now.
  public var value: Value {
    state.withLock { $0.value }
  }

  /// Gives the token of a new wait, and counts the next one. The read and the
  /// count are one locked step, so two waits never share a token.
  ///
  /// - Returns: The token of the wait.
  private func nextWaitToken() -> Int {
    state.withLock { state in
      defer { state.nextToken += 1 }
      return state.nextToken
    }
  }

  /// The count of waits that are kept now: each wait that checked its
  /// condition, found it false, and is suspended until a change or a
  /// cancellation resumes it. A test reads this count to know that a wait
  /// is kept before it cancels the task of the wait.
  public var keptWaitCount: Int {
    state.withLock { $0.waits.count }
  }

  /// Waits until at least `count` waits are kept: each one checked its
  /// condition, found it false, and is suspended. Each kept wait checks
  /// the count again, so this wait uses no clock and no poll.
  ///
  /// A cancel of the task of this wait ends the wait. The cancel removes
  /// the watcher under the lock, so one resume only comes.
  ///
  /// - Parameter count: The number of kept waits to wait for.
  /// - Throws: ``ConditionWaitCancelled`` when the task of the wait is
  ///   cancelled before the count is kept, ``WaitEndedOnFailure`` when the
  ///   producer of the value ended first (``end(at:)``): a wait that starts
  ///   after the end is never kept, and ``ConditionWaitTimedOut`` when
  ///   ``TestWait/deadline`` passes first.
  public func waitUntilKept(atLeast count: Int) async throws {
    let condition = "\(count) kept wait(s)"
    let token = nextWaitToken()
    let timer = TestWait.timer { [self] in
      let (watcher, kept) = state.withLock { state in
        (state.keptWatchers.removeValue(forKey: token), state.waits.count)
      }
      watcher?.continuation.resume(
        throwing: ConditionWaitTimedOut(condition: condition, lastSeen: "\(kept) kept wait(s)"))
    }
    defer { timer.cancel() }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        let outcome = state.withLock { state -> Result<Void, any Error>? in
          if state.waits.count >= count {
            return .success(())
          }
          if Task.isCancelled {
            return .failure(ConditionWaitCancelled(condition: condition))
          }
          if let event = state.endEvent {
            return .failure(Self.ended(condition, at: event, keeping: state.waits.count))
          }
          state.keptWatchers[token] = (count, continuation)
          return nil
        }
        if let outcome {
          continuation.resume(with: outcome)
        }
      }
    } onCancel: {
      let watcher = state.withLock { $0.keptWatchers.removeValue(forKey: token) }
      watcher?.continuation.resume(throwing: ConditionWaitCancelled(condition: condition))
    }
  }

  /// The error of a wait for a count of kept waits that ended with the producer.
  ///
  /// - Parameters:
  ///   - condition: The name of the condition.
  ///   - event: The event that ended the producer.
  ///   - kept: The count of kept waits at the end.
  /// - Returns: The error.
  private static func ended(_ condition: String, at event: String, keeping kept: Int)
    -> WaitEndedOnFailure
  {
    WaitEndedOnFailure(condition: condition, event: event, lastSeen: "\(kept) kept wait(s)")
  }

  /// The event that ended the producer of the value (``end(at:)``), or `nil` while the producer
  /// can still change the value.
  public var endEvent: String? {
    state.withLock { $0.endEvent }
  }

  /// Tells that the producer of the value ended: no more change comes. Each kept wait fails at
  /// once with ``WaitEndedOnFailure``, because its condition is false and stays false. A later
  /// wait returns when its condition is true for the last value, and fails at once when it is
  /// not.
  ///
  /// The first call ends the value. A later call does nothing, so the first event stays the one
  /// that the failures name.
  ///
  /// - Parameter event: The event that ended the producer, for example `the connection closed`.
  ///   The failure of each wait names it.
  public func end(at event: String) {
    let (value, waits, watchers) = state.withLock {
      state -> (Value, [Wait], [(count: Int, continuation: CheckedContinuation<Void, any Error>)]) in
      guard state.endEvent == nil else {
        return (state.value, [], [])
      }
      state.endEvent = event
      defer {
        state.waits.removeAll()
        state.keptWatchers.removeAll()
      }
      return (state.value, Array(state.waits.values), Array(state.keptWatchers.values))
    }
    for watcher in watchers {
      watcher.continuation.resume(
        throwing: Self.ended("\(watcher.count) kept wait(s)", at: event, keeping: waits.count))
    }
    guard !waits.isEmpty else {
      return
    }
    let seen = describe(value)
    for wait in waits {
      wait.continuation.resume(
        throwing: WaitEndedOnFailure(condition: wait.condition, event: event, lastSeen: seen))
    }
  }

  /// Changes the value, and resumes each wait whose condition is now true.
  ///
  /// - Parameter change: The change to the value.
  public func update(_ change: (inout Value) -> Void) {
    let (value, metWaits) = state.withLock { state -> (Value, [Wait]) in
      change(&state.value)
      let value = state.value
      let metTokens = state.waits.filter { $0.value.isMet(value) }.map(\.key)
      return (value, metTokens.compactMap { state.waits.removeValue(forKey: $0) })
    }
    for wait in metWaits {
      wait.continuation.resume(returning: value)
    }
  }

  /// Waits until `isMet` is true for the value. Returns at once when it is
  /// true now.
  ///
  /// - Parameters:
  ///   - condition: The name of the condition. The error of a cancelled
  ///     wait gives this name.
  ///   - isMet: Tells if the condition is true for a value.
  /// - Returns: The first value for which `isMet` is true.
  /// - Throws: ``ConditionWaitCancelled`` when the task of the wait is
  ///   cancelled before the condition comes, ``WaitEndedOnFailure`` when the
  ///   producer of the value ended first (``end(at:)``), and
  ///   ``ConditionWaitTimedOut`` when ``TestWait/deadline`` passes first.
  public func wait(
    for condition: String, until isMet: @escaping @Sendable (Value) -> Bool
  ) async throws -> Value {
    let token = nextWaitToken()
    let timer = TestWait.timer { [self] in
      let (wait, seen) = state.withLock { state in
        (state.waits.removeValue(forKey: token), state.value)
      }
      wait?.continuation.resume(
        throwing: ConditionWaitTimedOut(condition: condition, lastSeen: describe(seen)))
    }
    defer { timer.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        admit(Wait(condition: condition, isMet: isMet, continuation: continuation), token: token)
      }
    } onCancel: {
      let wait = state.withLock { $0.waits.removeValue(forKey: token) }
      wait?.continuation.resume(throwing: ConditionWaitCancelled(condition: condition))
    }
  }

  /// Keeps `wait` as a suspended wait, or resumes it at once when its
  /// condition is true, its task is cancelled, or the producer of the value
  /// ended.
  ///
  /// The cancel flag is read under the lock. A cancellation that comes
  /// before the wait is kept thus finds no wait, and this read sees the
  /// flag.
  ///
  /// - Parameters:
  ///   - wait: The wait to keep.
  ///   - token: The token of the wait.
  private func admit(_ wait: Wait, token: Int) {
    let admission = state.withLock { state -> Admission in
      if wait.isMet(state.value) {
        return .met(state.value)
      }
      if Task.isCancelled {
        return .cancelled
      }
      if let event = state.endEvent {
        return .ended(event, state.value)
      }
      state.waits[token] = wait
      return .kept
    }
    switch admission {
    case .met(let value):
      wait.continuation.resume(returning: value)
      return
    case .cancelled:
      wait.continuation.resume(throwing: ConditionWaitCancelled(condition: wait.condition))
      return
    case .ended(let event, let value):
      wait.continuation.resume(
        throwing: WaitEndedOnFailure(
          condition: wait.condition, event: event, lastSeen: describe(value)))
      return
    case .kept:
      break
    }
    let reached = state.withLock { state -> [CheckedContinuation<Void, any Error>] in
      let kept = state.waits.count
      let reachedTokens = state.keptWatchers.filter { $0.value.count <= kept }.map(\.key)
      return reachedTokens.compactMap { state.keptWatchers.removeValue(forKey: $0)?.continuation }
    }
    for watcher in reached {
      watcher.resume()
    }
  }
}
