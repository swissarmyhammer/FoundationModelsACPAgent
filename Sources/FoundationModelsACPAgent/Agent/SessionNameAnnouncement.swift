import Synchronization

/// The send of the name of a new root session (D199 (b)), as a gate for the echo of its prompts.
///
/// The agent sends the `session_info_update` with the name in the deferred work of `session/new`
/// or `session/fork` (``RoutedACPAgent/announceName(of:sessionId:)``). The connection runs the
/// deferred work of each request in a task of its own. A client can send `session/prompt` when it
/// has the response of `session/new`. Thus the echo of the first prompt, which goes out in the
/// deferred work of the prompt, could come before the name. So the prompt adds a step to its
/// deferred work before the echo, and the step waits here until the name went out
/// (``ActiveSession/insertUserMessage(_:messageId:through:)``, task ^6ragbvy).
///
/// A session whose name the agent does not send, for example a resumed session or a nested
/// session, never begins a send. A wait for its name returns at once.
final class SessionNameAnnouncement: Sendable {
  /// Where the send of the name is.
  private enum Phase {
    /// The agent sends no name for the session.
    case none

    /// The name waits in the deferred work of the request that made the session.
    case sending

    /// The name went out, or its deferred work will never run.
    case sent
  }

  /// The state that the lock guards.
  private struct State {
    /// Where the send of the name is.
    var phase = Phase.none

    /// The callers of ``waitUntilSent()`` that wait for the name.
    var waiters: [CheckedContinuation<Void, Never>] = []

    /// The callers of ``waitUntilAwaited()`` that wait for a caller of ``waitUntilSent()``.
    var watchers: [CheckedContinuation<Void, Never>] = []
  }

  /// The state, under its lock.
  private let state = Mutex(State())

  /// Makes a gate with no send of a name. A wait returns at once.
  init() {}

  /// Tells that the name waits in deferred work now. Call it before the response of the request
  /// that made the session, so no prompt of the session can come before it. A gate whose name went
  /// out does not change.
  func begin() {
    state.withLock { state in
      if state.phase == .none {
        state.phase = .sending
      }
    }
  }

  /// Tells that the name went out, or that its deferred work will never run. Each wait ends.
  func finish() {
    let resumed = state.withLock { state -> [CheckedContinuation<Void, Never>] in
      state.phase = .sent
      defer {
        state.waiters = []
        state.watchers = []
      }
      return state.waiters + state.watchers
    }
    for continuation in resumed {
      continuation.resume()
    }
  }

  /// Waits until the name went out. Returns at once when the agent sends no name, or when the name
  /// went out already.
  func waitUntilSent() async {
    await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
      let watchers = state.withLock { state -> [CheckedContinuation<Void, Never>]? in
        guard state.phase == .sending else {
          return nil
        }
        state.waiters.append(waiter)
        defer { state.watchers = [] }
        return state.watchers
      }
      guard let watchers else {
        waiter.resume()
        return
      }
      for watcher in watchers {
        watcher.resume()
      }
    }
  }

  /// Waits until a caller waits in ``waitUntilSent()``, or until the name went out. Returns at once
  /// when the agent sends no name. A reader that must know that a prompt waits for the name uses
  /// it.
  func waitUntilAwaited() async {
    await withCheckedContinuation { (watcher: CheckedContinuation<Void, Never>) in
      let waits = state.withLock { state -> Bool in
        guard state.phase == .sending, state.waiters.isEmpty else {
          return false
        }
        state.watchers.append(watcher)
        return true
      }
      if !waits {
        watcher.resume()
      }
    }
  }
}
