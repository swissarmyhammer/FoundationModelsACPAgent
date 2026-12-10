import FoundationModelsACPAgent
import FoundationModelsACPAgentKanban

/// The process end window of `acp` and `run` (card `^30w4z4s`): the process end
/// (``HostProcessEnd/run(shuttingDown:)``) runs with `SIGINT` and `SIGTERM` watched.
///
/// The first `SIGINT` or the first `SIGTERM` cancels the process end, which cuts ONLY its wait for
/// the Kanban close. The shutdown of each agent runs to its end, so the history is written and the
/// child processes stop, and the folder watcher stop runs to its end too. Thus a person or a
/// process manager can end a process whose Kanban close does not return. A second `SIGINT` ends
/// the process at once (``InterruptHandler/react(to:stoppingWith:)``). A later `SIGTERM` does
/// nothing more, so it does not end the process before the work stops.
///
/// In `acp` the window opens inside the close of the serve window, so the `SIGTERM` watch of that
/// window stands for the whole end, with no moment in which a `SIGTERM` has its default action.
/// In `run` it opens when the prompt ends, and it holds the close of the wire and the shutdown of
/// the agent: a `Ctrl-C` or a `SIGTERM` then does not end the process before the history is
/// written.
enum ProcessEndWindow {
  /// Runs the process end of the CLI with the real `SIGINT` and `SIGTERM` watches.
  ///
  /// - Parameters:
  ///   - closeWire: The close of a wire that must come before the shutdown of its agent. It
  ///     runs inside the window, and a cancel does not reach it. The default closes nothing.
  ///   - agents: Each live agent of the process, or none.
  static func run(
    closingWire closeWire: @escaping @Sendable () async -> Void = {},
    shuttingDown agents: [ComposedAgent]
  ) async {
    await run(
      interruptedBy: InterruptHandler.onSIGINT, terminatedBy: TerminationHandler.onSIGTERM
    ) {
      // An unstructured task does not inherit the cancel.
      await Task { await closeWire() }.value
      await HostProcessEnd.run(shuttingDown: agents)
    }
  }

  /// Runs `end` in a task of its own with the two watches armed, and cancels that task at the
  /// first arrival of either signal. It returns when `end` returns, and disarms the watches.
  ///
  /// - Parameters:
  ///   - install: How the window gets its `SIGINT` watch.
  ///   - terminate: How the window gets its `SIGTERM` watch.
  ///   - end: The process end.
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
        // A later arrival cancels a task that is cancelled already, which does nothing.
        for await _ in termination.arrivals {
          ending.cancel()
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

/// Whether the process end of one `run` ran at the end of its prompt. If it did not, `run()` runs
/// it on its way out, so that it runs one time.
actor ProcessEndRecord {
  /// `true` after the process end ran.
  private(set) var hasRun = false

  /// Records that the process end ran.
  func recordRun() {
    hasRun = true
  }
}
