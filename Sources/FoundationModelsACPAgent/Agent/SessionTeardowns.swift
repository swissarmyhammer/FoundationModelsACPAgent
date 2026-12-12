import FoundationModelsACP
import Synchronization

/// The teardown of each session that runs now, and the waits for its end (card ^fx2rjdq).
///
/// A teardown (``RoutedACPAgent/tearDownSession(_:isShutdown:stopsEndAtCancel:)``) marks its
/// session as closed early, long before its surface ended. A caller that wants the session closed
/// (the shutdown of the process, a second `session/close`) must not read that mark as the end of
/// the work. It joins the teardown that runs: it waits here until the first one ended, or until
/// its own task is cancelled.
///
/// The state is under a lock and not in the agent: the cancel of a wait runs in `cancel()`, and
/// it resumes the wait there (``KeyedWaiters``).
final class SessionTeardowns: Sendable {
  /// The sessions whose teardown runs, and the waits for their end.
  private struct State {
    /// The sessions whose teardown runs now.
    var running: Set<SessionId> = []

    /// The tasks that wait for the end of a teardown, by the id of the session.
    var waiters = KeyedWaiters<SessionId>()
  }

  /// The state, under one lock.
  private let state = Mutex(State())

  /// Records that the teardown of a session starts.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: `true` when no teardown of the session ran, and this one now runs. `false` when
  ///   a teardown runs already: the caller joins it (``waitForEnd(of:)``).
  func begin(_ sessionId: SessionId) -> Bool {
    state.withLock { $0.running.insert(sessionId).inserted }
  }

  /// Records the end of the teardown of a session, and ends each wait for it.
  ///
  /// - Parameter sessionId: The session.
  func end(_ sessionId: SessionId) {
    let waiters = state.withLock { state in
      state.running.remove(sessionId)
      return state.waiters.removeAll(for: sessionId)
    }
    for waiter in waiters {
      waiter.resume()
    }
  }

  /// Whether the teardown of a session runs now.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: `true` while a teardown of the session runs.
  func isRunning(_ sessionId: SessionId) -> Bool {
    state.withLock { $0.running.contains(sessionId) }
  }

  /// Waits until the teardown of a session ended, or until the calling task is cancelled. It
  /// returns at once when no teardown of the session runs.
  ///
  /// - Parameter sessionId: The session.
  func waitForEnd(of sessionId: SessionId) async {
    let ticket = state.withLock { $0.waiters.makeTicket() }
    await KeyedWaiters<SessionId>.wait(
      admit: { continuation in
        state.withLock { state in
          guard state.running.contains(sessionId) else {
            return false
          }
          state.waiters.add(continuation, for: sessionId, ticket: ticket)
          return true
        }
      },
      withdraw: { state.withLock { $0.waiters.remove(ticket: ticket) } })
  }
}
