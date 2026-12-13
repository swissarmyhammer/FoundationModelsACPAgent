import FoundationModelsACPAgentTestSupport
import Observation
import Synchronization
import Testing

/// The wait for a condition over observable state of the main actor, for
/// example a `SessionModel` of the client.
///
/// The wait reads the condition inside `withObservationTracking`. When the
/// condition is false, the next change of a value that the read touched
/// ends the observation, and the wait reads the condition again. Thus the
/// wait uses no clock and no poll.
@MainActor
enum ObservedValue {
  /// Waits until `isMet` is true. Returns at once when it is true now.
  ///
  /// - Parameters:
  ///   - condition: The name of the condition, for the error of a
  ///     cancelled wait.
  ///   - isMet: Tells if the condition is true. It reads only
  ///     observable state.
  /// - Throws: ``ConditionWaitCancelled`` when the task of the wait is
  ///   cancelled before the condition comes, and ``ConditionWaitTimedOut`` at
  ///   ``TestWait/deadline``.
  static func wait(for condition: String, until isMet: @escaping @MainActor () -> Bool) async throws
  {
    try await wait(for: condition, seen: { "no description of the state" }, until: isMet)
  }

  /// The state of one wait that the timer and the loop share: whether the deadline passed, and the
  /// shot of the observation that runs now.
  private struct DeadlineState {
    /// Whether ``TestWait/deadline`` passed.
    var expired = false

    /// The shot of the observation that runs now.
    var current: OneShot?
  }

  /// Waits until `isMet` is true, with a description of the state for the failure at the
  /// deadline.
  ///
  /// - Parameters:
  ///   - condition: The name of the condition, for the error of a cancelled wait.
  ///   - seen: Describes what the wait sees now, for the message of a wait that passed its
  ///     deadline. It reads only observable state.
  ///   - isMet: Tells if the condition is true. It reads only observable state.
  /// - Throws: ``ConditionWaitCancelled`` when the task of the wait is cancelled before the
  ///   condition comes, and ``ConditionWaitTimedOut`` at ``TestWait/deadline``.
  static func wait(
    for condition: String, seen: @MainActor () -> String,
    until isMet: @escaping @MainActor () -> Bool
  ) async throws {
    let deadline = Mutex(DeadlineState())
    let timer = TestWait.timer {
      deadline.withLock { state -> OneShot? in
        state.expired = true
        return state.current
      }?.fire(false)
    }
    defer { timer.cancel() }
    while true {
      let shot = OneShot()
      let met = await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
          shot.arm(continuation)
          let expired = deadline.withLock { state -> Bool in
            state.current = shot
            return state.expired
          }
          if expired {
            shot.fire(false)
            return
          }
          MainActor.assumeIsolated {
            let now = withObservationTracking {
              isMet()
            } onChange: {
              shot.fire(false)
            }
            if now {
              shot.fire(true)
            } else if Task.isCancelled {
              shot.fire(false)
            }
          }
        }
      } onCancel: {
        shot.fire(false)
      }
      if met {
        return
      }
      if deadline.withLock({ $0.expired }) {
        throw ConditionWaitTimedOut(condition: condition, lastSeen: seen())
      }
      if Task.isCancelled {
        throw ConditionWaitCancelled(condition: condition)
      }
    }
  }
}

/// A continuation that resumes exactly one time: by the first call of
/// ``fire(_:)``. A change of the observed state, the read that finds the
/// condition true, and a cancel can each call it, from different threads.
final class OneShot: Sendable {
  /// The state of the shot. Only the valid states can be written: a
  /// continuation waits only before the fire, and a value exists only after
  /// the fire.
  private enum State {
    /// No arm and no fire came.
    case unarmed

    /// The continuation waits for the fire.
    case armed(CheckedContinuation<Bool, Never>)

    /// The first fire came, with this value.
    case fired(Bool)
  }

  /// The state, under one lock.
  private let state = Mutex(State.unarmed)

  /// Keeps `continuation`. A fire that already came resumes it at once.
  ///
  /// - Parameter continuation: The continuation of the wait.
  func arm(_ continuation: CheckedContinuation<Bool, Never>) {
    let firedValue = state.withLock { state -> Bool? in
      if case .fired(let value) = state {
        return value
      }
      state = .armed(continuation)
      return nil
    }
    if let firedValue {
      continuation.resume(returning: firedValue)
    }
  }

  /// Resumes the continuation with `value`, only on the first call.
  ///
  /// - Parameter value: Whether the condition is true.
  func fire(_ value: Bool) {
    let continuation = state.withLock { state -> CheckedContinuation<Bool, Never>? in
      if case .fired = state {
        return nil
      }
      defer { state = .fired(value) }
      if case .armed(let continuation) = state {
        return continuation
      }
      return nil
    }
    continuation?.resume(returning: value)
  }
}

extension OneShot {
  /// Waits for the first fire of the shot, and fails at ``TestWait/deadline``.
  ///
  /// - Parameters:
  ///   - condition: What the wait is for, for the message of a wait that passed its deadline.
  ///   - seen: The last thing the wait saw, for the same message.
  /// - Returns: The value of the first fire.
  /// - Throws: ``ConditionWaitTimedOut`` when the deadline passed with no fire.
  func wait(for condition: String, seen: String = "no fire came") async throws -> Bool {
    let expired = Mutex(false)
    let timer = TestWait.timer {
      expired.withLock { $0 = true }
      self.fire(false)
    }
    defer { timer.cancel() }
    let value = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
      arm(continuation)
    }
    if !value, expired.withLock({ $0 }) {
      throw ConditionWaitTimedOut(condition: condition, lastSeen: seen)
    }
    return value
  }
}

extension OneShot {
  /// Waits for the first fire of the shot, for a wait that cannot throw. At
  /// ``TestWait/deadline`` it records a failure of the test, and returns.
  ///
  /// - Parameters:
  ///   - condition: What the wait is for.
  ///   - seen: The last thing the wait saw.
  ///   - sourceLocation: The line the failure is reported at.
  /// - Returns: `false` when the deadline passed, else the value of the first fire.
  @discardableResult
  func waitOrRecord(
    for condition: String, seen: String = "no fire came",
    sourceLocation: SourceLocation = SourceLocation(
      fileID: #fileID, filePath: #filePath, line: #line, column: #column)
  ) async -> Bool {
    do {
      return try await wait(for: condition, seen: seen)
    } catch {
      Issue.record(Comment(rawValue: "\(error)"), sourceLocation: sourceLocation)
      return false
    }
  }
}
