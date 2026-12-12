import Synchronization

/// The line in which the stdio MCP servers of the process spawn, one at a time.
///
/// The servers of a session connect at the same time (``MCPBackgroundConnect``). Multitool makes
/// the two pipes of a child, and then spawns it, and the child ends of the pipes are not marked
/// close-on-exec. A second spawn in that window inherits the child ends of the first one. Then a
/// server that exits does not give its client the end of the stream, because the sibling process
/// holds the write end, and its connect never ends. This line makes the pipe and the spawn of one
/// server complete before the next one starts. The wait for the answer of a server is outside
/// the line, so a slow server holds no other server.
final class StdioSpawnLine: Sendable {
  /// The one line of the process, for the servers of all sessions.
  static let shared = StdioSpawnLine()

  /// What the lock guards.
  private struct State {
    /// Whether a spawn runs now.
    var isBusy = false

    /// The spawns that wait, in arrival order.
    var waiters: [CheckedContinuation<Void, Never>] = []
  }

  /// The state of the line.
  private let state = Mutex(State())

  /// Runs `work` when each earlier spawn ended, and no other spawn runs until it ends.
  ///
  /// - Parameter work: The spawn.
  /// - Returns: What the spawn returns.
  /// - Throws: What the spawn throws.
  func run<Result: Sendable>(_ work: @Sendable () async throws -> Result) async throws -> Result {
    await enter()
    defer { leave() }
    return try await work()
  }

  /// Waits for the turn of the caller.
  private func enter() async {
    await withCheckedContinuation { continuation in
      let mustWait = state.withLock { state -> Bool in
        guard state.isBusy else {
          state.isBusy = true
          return false
        }
        state.waiters.append(continuation)
        return true
      }
      if !mustWait {
        continuation.resume()
      }
    }
  }

  /// Gives the turn to the next spawn, or ends the busy state.
  private func leave() {
    let next = state.withLock { state -> CheckedContinuation<Void, Never>? in
      guard !state.waiters.isEmpty else {
        state.isBusy = false
        return nil
      }
      return state.waiters.removeFirst()
    }
    next?.resume()
  }
}
