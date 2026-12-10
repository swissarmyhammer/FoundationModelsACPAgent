import FoundationModelsACPAgent
import FoundationModelsACPAgentKanban

/// The process end window of `acp` and `run` (card `^30w4z4s`): the process end
/// (``HostProcessEnd/run(shuttingDown:)``) runs with `SIGINT` and `SIGTERM` watched.
///
/// The first `SIGINT` or the first `SIGTERM` cancels the process end. The process end then cuts
/// its wait for the agents and for the Kanban close, still stops the folder watcher of the
/// process, and returns. Thus a person or a process manager can end a process whose Kanban close
/// does not return. A second `SIGINT` ends the process at once
/// (``InterruptHandler/react(to:stoppingWith:)``), and a later `SIGTERM` does nothing more.
///
/// The window comes after each other window of `acp` and `run`, so it does not overlap one: each
/// signal has one watcher at most at each moment.
enum ProcessEndWindow {
  /// Runs the process end of the CLI with the real `SIGINT` and `SIGTERM` watches.
  ///
  /// - Parameter agents: Each live agent of the process, or none.
  static func run(shuttingDown agents: [ComposedAgent]) async {
    await run(
      interruptedBy: InterruptHandler.onSIGINT, terminatedBy: TerminationHandler.onSIGTERM
    ) {
      await HostProcessEnd.run(shuttingDown: agents)
    }
  }

  /// Runs `end` in a task of its own with the two watches armed, and cancels that task at the
  /// first arrival of either signal. It returns when `end` returns, and disarms the watches.
  ///
  /// - Parameters:
  ///   - install: How the window gets its `SIGINT` watch.
  ///   - terminate: How the window gets its `SIGTERM` watch.
  ///   - end: The process end. It must return soon after a cancel.
  static func run(
    interruptedBy install: InterruptHandler.Installer,
    terminatedBy terminate: TerminationHandler.Installer,
    ending end: @escaping @Sendable () async -> Void
  ) async {
    let interrupt = install()
    let termination = terminate()
    defer {
      interrupt.disarm()
      termination.disarm()
    }
    let ending = Task { await end() }
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        await InterruptHandler.react(to: interrupt.arrivals) { ending.cancel() }
      }
      group.addTask {
        for await _ in termination.arrivals {
          ending.cancel()
          return
        }
      }
      await withTaskCancellationHandler {
        await ending.value
      } onCancel: {
        ending.cancel()
      }
      // Each watch loop ends at the cancel: the iteration of an `AsyncStream` ends when its task
      // is cancelled.
      group.cancelAll()
    }
  }
}
