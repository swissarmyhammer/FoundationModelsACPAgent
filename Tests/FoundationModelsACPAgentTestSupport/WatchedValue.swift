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

/// A value that a test changes, and on which a test can wait until a
/// condition over the value is true.
///
/// The value and the waits are under one lock, and not in an actor: the
/// cancellation handler of a wait runs synchronously, and it must remove
/// its wait at once. Each wait resumes exactly one time: by the change that
/// makes its condition true, or by the cancellation of its task. The one
/// that removes the wait from the lock resumes it.
public final class WatchedValue<Value: Sendable>: Sendable {
  /// One suspended wait.
  private struct Wait {
    /// Tells if the condition of the wait is true for a value.
    let isMet: @Sendable (Value) -> Bool

    /// The continuation of the wait.
    let continuation: CheckedContinuation<Value, any Error>
  }

  /// The value and its waits.
  private struct State {
    /// The value of now.
    var value: Value

    /// The suspended waits. The key of a wait is its token.
    var waits: [Int: Wait] = [:]

    /// The token of the next wait.
    var nextToken = 0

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
  ///   cancelled before the count is kept.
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
  ///   cancelled before the condition comes, and ``ConditionWaitTimedOut``
  ///   when ``TestWait/deadline`` passes first.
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
        admit(Wait(isMet: isMet, continuation: continuation), token: token, condition: condition)
      }
    } onCancel: {
      let wait = state.withLock { $0.waits.removeValue(forKey: token) }
      wait?.continuation.resume(throwing: ConditionWaitCancelled(condition: condition))
    }
  }

  /// Keeps `wait` as a suspended wait, or resumes it at once when its
  /// condition is true or its task is cancelled.
  ///
  /// The cancel flag is read under the lock. A cancellation that comes
  /// before the wait is kept thus finds no wait, and this read sees the
  /// flag.
  ///
  /// - Parameters:
  ///   - wait: The wait to keep.
  ///   - token: The token of the wait.
  ///   - condition: The name of the condition of the wait.
  private func admit(_ wait: Wait, token: Int, condition: String) {
    let outcome = state.withLock { state -> Result<Value, any Error>? in
      if wait.isMet(state.value) {
        return .success(state.value)
      }
      if Task.isCancelled {
        return .failure(ConditionWaitCancelled(condition: condition))
      }
      state.waits[token] = wait
      return nil
    }
    if let outcome {
      wait.continuation.resume(with: outcome)
      return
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
