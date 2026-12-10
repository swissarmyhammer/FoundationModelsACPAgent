import FoundationModelsACPAgent
import FoundationModelsKanban

/// The end of a host process: the one function that stops the parts of the process in the correct
/// order (card `^30w4z4s`, the signal 11 at the exit).
///
/// The Kanban host (`HostKanban.shared`) and the folder watcher (`HostFolderWatcher.shared`) are of
/// the PROCESS: each agent of the process shares them. Thus the shutdown of one agent does not
/// close them, and only the end of the process does. The order:
///
/// 1. The shutdown of each live agent (`ComposedAgent.shutdownAfterConnectionTeardown()`). An agent
///    stops its own watches, and its sessions hold no board after it.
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
  /// close).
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
    /// folder watcher stop.
    func run() async {
      for shutdown in agentShutdowns {
        await shutdown()
      }
      await kanbanClose()
      await folderWatcherStop()
    }
  }
}
