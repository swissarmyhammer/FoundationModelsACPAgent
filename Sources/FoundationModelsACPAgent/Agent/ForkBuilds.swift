import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization

/// The forks that the work of a session builds now, and the stop of each by a cancel of its
/// source (D205).
///
/// A fork that a tool call or an endpoint mutation asks for is work of its source. From the build
/// of the fork to the end of its launcher, the fork has a recording node in the folder of its
/// source, so a session list shows it. A `session/cancel` of the source stops that work, and the
/// person who cancelled must not see the fork after it: not for a moment, and not for ever.
///
/// So the launcher records each such build here (``begin(_:of:)``), and the cancel marks each
/// build of the session that it cancels (``stop(of:)``). A marked build makes no fork, and a
/// marked build that made one refuses it (``isStopped(_:)``): the session directory then closes
/// the fork and removes its node. The cancel waits for the end of each marked build that reached
/// its fork (``waitForEnd(of:)``), and then for the removal of the node of the fork that the
/// build made (``refusedNode(of:)``).
///
/// The mark is here and not only in the cancel flag of the task of the build: the Router cancels
/// that task when its session runs the stop, which is later than the return of `cancelAll()`.
/// The mark is set in the handler of the cancel, with no wait.
///
/// A fork of a `session/fork` request is not work of its source: a person asked for it. It is
/// not recorded here, and a cancel of its source does not stop it.
///
/// The state is under a lock and not in the agent: the cancel of a wait runs in `cancel()`, and
/// it resumes the wait there (``KeyedWaiters``).
final class ForkBuilds: Sendable {
  /// One build that runs now.
  private struct Build {
    /// The source of the fork.
    let source: SessionId

    /// Whether the build reached the call that makes its fork. From that call, the fork can have
    /// a recording node.
    var reachedItsFork = false

    /// The recording folder of the fork that the build made, or `nil` before the build made its
    /// fork.
    var node: URL?

    /// Whether a cancel of the source stopped the build.
    var isStopped = false

    /// What ends the wait of the build that runs now, or `nil` when the build does not wait.
    var endWait: (@Sendable () -> Void)?
  }

  /// The builds that run now, and the waits for their end.
  private struct State {
    /// The builds that run now, by the id of the fork.
    var builds: [ULID: Build] = [:]

    /// The tasks that wait for the end of a build, by the id of its fork.
    var waiters = KeyedWaiters<ULID>()

    /// The recording folder of each fork that a stopped build made and refused, by the id of the
    /// fork, from the end of the build until the cancel that stopped it saw the folder removed
    /// (``ForkBuilds/forgetRefusedNode(of:)``).
    var refusedNodes: [ULID: URL] = [:]
  }

  /// The state, under one lock.
  private let state = Mutex(State())

  /// Records that the build of a fork starts.
  ///
  /// - Parameters:
  ///   - fork: The id of the fork.
  ///   - source: The source of the fork.
  func begin(_ fork: ULID, of source: SessionId) {
    state.withLock { $0.builds[fork] = Build(source: source) }
  }

  /// Records that a build is at the call that makes its fork, unless a cancel stopped it.
  ///
  /// - Parameter fork: The id of the fork.
  /// - Returns: `true` when the build goes on to its fork. `false` when a cancel stopped the
  ///   build: it makes no fork.
  func reachFork(_ fork: ULID) -> Bool {
    state.withLock { state in
      guard let build = state.builds[fork], !build.isStopped else {
        return false
      }
      state.builds[fork]?.reachedItsFork = true
      return true
    }
  }

  /// Records that a build made its fork. The session directory removes the recording folder of
  /// the fork when the build refuses it.
  ///
  /// - Parameters:
  ///   - fork: The id of the fork.
  ///   - node: The recording folder of the fork.
  func noteFork(_ fork: ULID, recordsIn node: URL) {
    state.withLock { $0.builds[fork]?.node = node }
  }

  /// Whether a cancel of the source stopped a build.
  ///
  /// - Parameter fork: The id of the fork.
  /// - Returns: `true` for a stopped build. `false` for a build that goes on, and for a fork
  ///   with no build here.
  func isStopped(_ fork: ULID) -> Bool {
    state.withLock { $0.builds[fork]?.isStopped ?? false }
  }

  /// Gives a build the end of the wait that it starts now. A stop of the build runs `endWait`
  /// (``stop(of:)``). A build that a cancel stopped already runs it at once.
  ///
  /// - Parameters:
  ///   - fork: The id of the fork.
  ///   - endWait: Ends the wait. It can run when the wait is over.
  func whileWaiting(_ fork: ULID, endWait: @escaping @Sendable () -> Void) {
    let isStopped = state.withLock { state in
      state.builds[fork]?.endWait = endWait
      return state.builds[fork]?.isStopped ?? false
    }
    if isStopped {
      endWait()
    }
  }

  /// Stops each build of the forks of a session, and ends the wait of each.
  ///
  /// - Parameter source: The session whose work a cancel stops.
  /// - Returns: The id of each stopped fork whose build reached its fork: the forks that can
  ///   have a recording node. Each of these builds ends with no fork, or with a refused one
  ///   (``waitForEnd(of:)``, ``refusedNode(of:)``). A stopped build that did not reach its fork
  ///   makes none.
  func stop(of source: SessionId) -> [ULID] {
    let stopped = state.withLock { state in
      let forks = state.builds.filter { $0.value.source == source }.keys
      for fork in forks {
        state.builds[fork]?.isStopped = true
      }
      return forks.compactMap { fork in state.builds[fork].map { (fork: fork, build: $0) } }
    }
    for entry in stopped {
      entry.build.endWait?()
    }
    return stopped.filter(\.build.reachedItsFork).map(\.fork).sorted()
  }

  /// Records the end of a build, and ends each wait for it. A stopped build that made its fork
  /// refused it, so the recording folder of the fork is kept for the cancel that stopped the
  /// build (``refusedNode(of:)``).
  ///
  /// - Parameter fork: The id of the fork.
  func end(_ fork: ULID) {
    let waiters = state.withLock { state in
      if let build = state.builds.removeValue(forKey: fork), build.isStopped {
        state.refusedNodes[fork] = build.node
      }
      return state.waiters.removeAll(for: fork)
    }
    for waiter in waiters {
      waiter.resume()
    }
  }

  /// Waits until the build of a fork ended, or until the calling task is cancelled. It returns
  /// at once when no build of the fork runs.
  ///
  /// - Parameter fork: The id of the fork.
  func waitForEnd(of fork: ULID) async {
    let ticket = state.withLock { $0.waiters.makeTicket() }
    await KeyedWaiters<ULID>.wait(
      admit: { continuation in
        state.withLock { state in
          guard state.builds[fork] != nil else {
            return false
          }
          state.waiters.add(continuation, for: fork, ticket: ticket)
          return true
        }
      },
      withdraw: { state.withLock { $0.waiters.remove(ticket: ticket) } })
  }

  /// The recording folder of a fork that a stopped build made and refused: the folder that the
  /// session directory removes.
  ///
  /// - Parameter fork: The id of the fork.
  /// - Returns: The folder, or `nil` for a build that made no fork, that still runs, or that no
  ///   cancel stopped.
  func refusedNode(of fork: ULID) -> URL? {
    state.withLock { $0.refusedNodes[fork] }
  }

  /// Forgets the recording folder of a refused fork, after the cancel that stopped its build saw
  /// the folder removed.
  ///
  /// - Parameter fork: The id of the fork.
  func forgetRefusedNode(of fork: ULID) {
    state.withLock { $0.refusedNodes[fork] = nil }
  }
}
