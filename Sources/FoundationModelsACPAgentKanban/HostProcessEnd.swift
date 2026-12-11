import FoundationModelsACPAgent
import FoundationModelsKanban

/// The end of a host process: the one function that stops the parts of the process in the correct
/// order (card `^30w4z4s`, the signal 11 at the exit).
///
/// The Kanban host (`HostKanban.shared`) and the folder watcher (`HostFolderWatcher.shared`) are of
/// the PROCESS: each agent of the process shares them. Thus the shutdown of one agent does not
/// close them, and only the end of the process does. The order:
///
/// 1. The shutdown of each live agent (`ComposedAgent.shutdownAfterConnectionTeardown()`). It
///    writes the history, pauses the open tool calls and stops the MCP servers and the shell
///    commands. An agent stops its own watches, and its sessions hold no board after it.
/// 2. The close of the Kanban host (`KanbanHost.close()`). After it, no board work runs and the
///    host holds no watch.
/// 3. The stop of the folder watcher (`FolderWatcher.stop()`), LAST. After it, no FSEvents stream
///    of the process runs, no event comes, and each later watch throws `FolderWatchError.stopped`.
///    Thus nothing may watch after it.
///
/// `acp-agent acp` and `acp-agent run` call ``run(shuttingDown:)`` on each path of their exit. An
/// app calls it at its quit, as the last work before the exit, with each agent that it holds. Call
/// it one time: the process watches nothing after it.
public enum HostProcessEnd {
  /// Runs the end of the process: the shutdown of each agent, then the close of the Kanban host of
  /// the process, then the stop of the folder watcher of the process.
  ///
  /// Do not call it from inside work of the Kanban host (`KanbanHost.close()` refuses such a
  /// close). A cancel of the caller's task cuts ONE wait: the wait for the Kanban close
  /// (``Steps/run()``). The shutdown of each agent and the folder watcher stop always run to their
  /// end. The CLI cancels it at a `SIGINT` or a `SIGTERM`; an app can cancel it when its quit must
  /// not wait for the boards.
  ///
  /// - Parameter agents: Each live agent of the process, or none when no agent is live (for example
  ///   after a failed composition, or when the caller already shut down its agents).
  public static func run(shuttingDown agents: [ComposedAgent]) async {
    await Steps(
      agentShutdowns: agents.map { agent -> @Sendable () async -> Void in
        { await agent.shutdownAfterConnectionTeardown() }
      },
      kanbanClose: { await HostKanban.shared.close() },
      folderWatcherStop: { await HostFolderWatcher.shared.stop() }
    ).run()
  }

  /// The steps of the end of the process, as functions, so that a test can record their order
  /// without a stop of the parts that the whole test process shares.
  struct Steps: Sendable {
    /// The shutdown of each agent, in the order of the agents.
    let agentShutdowns: [@Sendable () async -> Void]

    /// The close of the Kanban host of the process.
    let kanbanClose: @Sendable () async -> Void

    /// The stop of the folder watcher of the process.
    let folderWatcherStop: @Sendable () async -> Void

    /// Runs the steps: each agent's shutdown, one after the other, then the Kanban close, then the
    /// folder watcher stop. Each step starts after the step before it ended, or, for the Kanban
    /// close only, after a cancel cut the wait for it.
    ///
    /// A cancel of the caller's task does not reach the agent shutdowns: a shutdown that is cut
    /// loses the history of its sessions and leaves its child processes. It does not reach the
    /// folder watcher stop: `FolderWatcher.stop()` returns before its streams ended when its task
    /// is cancelled.
    ///
    /// The cancel cuts the wait for the Kanban close, also a cancel that came before the close
    /// started. `KanbanHost.close()` (Kanban b88428be) waits for each task of the host with no
    /// cancel, so a host task that never ends would hold the close for ever.
    func run() async {
      for shutdown in agentShutdowns {
        await Self.waitForEnd(of: shutdown)
      }
      await Self.waitForEndOrCancel(of: kanbanClose)
      await Self.waitForEnd(of: folderWatcherStop)
    }

    /// Runs `step` in a task that does not get the cancel of the caller, and waits until the step
    /// ends.
    ///
    /// - Parameter step: The step.
    static func waitForEnd(of step: @escaping @Sendable () async -> Void) async {
      // An unstructured task does not inherit the cancel, and the wait for the value of a task
      // that cannot fail does not end before the task does.
      await Task { await step() }.value
    }

    /// Runs `step` in a task of its own, and waits until the step ends or until the caller's
    /// task is cancelled.
    ///
    /// A child task of a task group cannot do this: the group waits for each child before it
    /// returns, also after a cancel. Thus the step has its own task. A cancel of the caller
    /// cancels that task too, and the wait does not go on. A step that does not obey the cancel
    /// then runs on until the process exits.
    ///
    /// - Parameter step: The step.
    static func waitForEndOrCancel(of step: @escaping @Sendable () async -> Void) async {
      let (ends, end) = AsyncStream<Never>.makeStream()
      let running = Task {
        await step()
        end.finish()
      }
      // The iteration of an `AsyncStream` ends when the stream finishes, or at once when the
      // iterating task is cancelled.
      await withTaskCancellationHandler {
        for await _ in ends {}
      } onCancel: {
        running.cancel()
      }
    }
  }
}
