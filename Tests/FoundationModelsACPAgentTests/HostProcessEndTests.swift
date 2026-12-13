import Darwin
import FolderWatch
import Foundation
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestSupport
import FoundationModelsKanban
import Testing

@testable import FoundationModelsACPAgentKanban
@testable import acp_agent

/// The end of the process runs its steps in one order (card `^30w4z4s`): each agent's shutdown,
/// then the close of the Kanban host of the process, then the stop of the folder watcher of the
/// process, LAST.
///
/// The steps here are recorders, because the real parts are of the whole process: a stop of them
/// here would stop them for each other suite of the test process. ``HostProcessEndExitTests`` stops
/// the real parts in a child process.
@Suite("The order of the steps of the process end")
struct HostProcessEndOrderTests {
  /// The names of the steps in the order in which ``HostProcessEnd/Steps/run()`` ran them.
  ///
  /// - Returns: The names: `agent 1`, `agent 2`, `kanban` and `watcher` when the order is correct.
  static func recordedOrder() async -> [String] {
    let log = StepLog()
    await HostProcessEnd.Steps(
      agentShutdowns: [{ await log.record("agent 1") }, { await log.record("agent 2") }],
      kanbanClose: { await log.record("kanban") },
      folderWatcherStop: { await log.record("watcher") }
    ).run()
    return await log.names
  }

  /// The names of the steps that ran, in their order.
  actor StepLog {
    /// The names, in the order of the steps.
    private(set) var names: [String] = []

    /// Adds the name of a step that runs now.
    ///
    /// - Parameter name: The name of the step.
    func record(_ name: String) {
      names.append(name)
    }
  }

  @Test("each agent's shutdown runs first, in the order of the agents")
  func eachAgentShutdownRunsFirst() async {
    let order = await Self.recordedOrder()
    #expect(order.prefix(2) == ["agent 1", "agent 2"])
  }

  @Test("the Kanban close runs before the folder watcher stop, and the stop is last")
  func theKanbanCloseRunsBeforeTheWatcherStop() async {
    let order = await Self.recordedOrder()
    #expect(order.suffix(2) == ["kanban", "watcher"])
  }

  /// A signal during the shutdown of an agent does not cut the shutdown: the process end waits
  /// for its whole work, and only then starts the Kanban close. A client that closes stdin and
  /// then sends `SIGTERM` loses nothing.
  ///
  /// The Kanban close is cut, because the signal came before it, so its place against the watcher
  /// stop is not fixed.
  @Test("a signal during an agent shutdown does not cut it: the next step waits for its end")
  func aSignalDuringAnAgentShutdownDoesNotCutIt() async {
    let log = StepLog()
    let gate = HeldStepGate()
    let (kanbanRuns, kanbanRan) = AsyncStream<Never>.makeStream()
    let signal = ScriptedSignal<Void>((), after: { await gate.waitUntilHeld() })
    let ending = Task {
      await Self.runInTheWindow(
        signalledBy: signal,
        HostProcessEnd.Steps(
          agentShutdowns: [
            {
              await gate.hold()
              await log.record("agent shutdown ended, cancelled: \(Task.isCancelled)")
            }
          ],
          kanbanClose: {
            await log.record("kanban")
            kanbanRan.finish()
          },
          folderWatcherStop: { await log.record("watcher") }))
    }

    await signal.waitUntilHandled()
    await log.record("the test releases the shutdown")
    await gate.release()
    await ending.value
    await TestWait.guarding("the stream loop over _ in kanbanRuns") {
      for await _ in kanbanRuns {}
    }

    let names = await log.names
    #expect(
      names.prefix(2) == [
        "the test releases the shutdown", "agent shutdown ended, cancelled: false",
      ])
    #expect(Set(names.dropFirst(2)) == ["kanban", "watcher"])
  }

  /// A Kanban close that does not return (`KanbanHost.close()` waits for its tasks with no
  /// cancel): a signal cuts the wait, and the folder watcher is still stopped, by a stop that the
  /// cancel does not reach. The watcher is a watcher of this test, not the watcher of the process.
  @Test("a signal while the Kanban close is held cuts it, and the watcher stops")
  func aSignalWhileTheKanbanCloseIsHeldCutsIt() async {
    let log = StepLog()
    let watcher = FolderWatcher()
    let gate = HeldStepGate()
    let signal = ScriptedSignal<Void>((), after: { await gate.waitUntilHeld() })

    await Self.runInTheWindow(
      signalledBy: signal,
      HostProcessEnd.Steps(
        agentShutdowns: [],
        kanbanClose: { await gate.hold() },
        folderWatcherStop: {
          await log.record("watcher stop, cancelled: \(Task.isCancelled)")
          await watcher.stop()
        }))

    #expect(watcher.isStopped)
    #expect(await log.names == ["watcher stop, cancelled: false"])
    await gate.release()
  }

  /// Runs the steps in the process end window, with `signal` as its `SIGTERM` watch.
  ///
  /// - Parameters:
  ///   - signal: The script of the one `SIGTERM`.
  ///   - steps: The steps of the process end.
  static func runInTheWindow(
    signalledBy signal: ScriptedSignal<Void>, _ steps: HostProcessEnd.Steps
  ) async {
    await ProcessEndWindow.run(
      interruptedBy: InterruptHandler.unwatched,
      terminatedBy: { TerminationWatch(arrivals: signal.arrivals, disarm: {}) }
    ) {
      await steps.run()
    }
  }

  /// A gate that holds a step until the test releases it. The hold does not obey a cancel, as the
  /// wait of `KanbanHost.close()` does not.
  actor HeldStepGate {
    /// The wait of the held step, until ``release()``.
    private var held: CheckedContinuation<Void, Never>?

    /// The wait of the test for the step to arrive at the gate.
    private var arrivalWaiter: OneShot?

    /// `true` after the step arrived at the gate.
    private var hasArrived = false

    /// Holds the calling step until ``release()``, with no end at a cancel.
    func hold() async {
      hasArrived = true
      arrivalWaiter?.fire(true)
      arrivalWaiter = nil
      await withCheckedContinuation { held = $0 }
    }

    /// Returns when the step is at the gate.
    func waitUntilHeld() async {
      if hasArrived {
        return
      }
      let waiter = OneShot()
      arrivalWaiter = waiter
      await waiter.waitOrRecord(for: "the held step of the host arrives")
    }

    /// Lets the held step go on, so that its task ends.
    func release() {
      held?.resume()
      held = nil
    }
  }
}

/// The end of the whole process stops the real process-wide parts (card `^30w4z4s`).
///
/// ``HostProcessEnd/run(shuttingDown:)`` stops ``HostFolderWatcher/shared`` and closes
/// `HostKanban.shared`, and each other suite of the test process uses them. Thus the check runs in
/// an exit test: a child process that does only this work. The child writes each step to a report
/// file. The parent reads the file, so a failure names the last step that the child reached.
@Suite("The process end stops the parts of the process")
struct HostProcessEndExitTests {
  /// The last line of the report of a child that passed each check.
  static let passedLine = "each check passed"

  @Test(
    "after the process end no folder is watched, a late watch throws, and the Kanban host is closed"
  )
  func theProcessEndStopsTheWatcherAndClosesTheKanbanHost() async {
    let label = "HostProcessEndExitTests"
    let report = makeResolvedDirectory(label: "\(label)-report")
      .appendingPathComponent("steps.txt").path
    let folder = makeResolvedDirectory(label: "\(label)-folder").path
    await #expect(processExitsWith: .success) {
      [report = report as String, folder = folder as String] in
      await HostProcessEndMeasurement(reportPath: report, folderPath: folder).run()
    }
    let steps = (try? String(contentsOfFile: report, encoding: .utf8)) ?? "no report file"
    #expect(steps.hasSuffix(Self.passedLine + "\n"), "\(steps)")
  }
}

/// The work in the child process of ``HostProcessEndExitTests``.
///
/// The child runs no trait and reads no task-local: it gets its two paths from the parent.
private struct HostProcessEndMeasurement {
  /// The report file of the steps.
  let reportPath: String

  /// The folder that the child watches before the process end, and watches again after it.
  let folderPath: String

  /// Watches a folder through the folder watcher of the process and holds a board change stream of
  /// the Kanban host of the process, runs the process end, and checks the parts after it. Each step
  /// goes to the report file. The process exits with a failure at the first check that fails.
  func run() async {
    write("started")
    let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
    let watched: WatchedFolder
    let boardChanges: AsyncStream<BoardFolderChange>
    do {
      watched = try await HostFolderWatcher.shared.watch(folder)
      boardChanges = try await HostKanban.shared.boardChanges(inFolder: folder)
    } catch {
      fail("the watches did not start: \(error)")
    }
    write("watching, live routes \(FolderWatcher.liveRouteCount)")

    await HostProcessEnd.run(shuttingDown: [])
    write("the process end returned")

    check(HostFolderWatcher.shared.isStopped, "the folder watcher of the process is stopped")
    check(FolderWatcher.liveRouteCount == 0, "live routes \(FolderWatcher.liveRouteCount)")
    await checkLateWatchThrowsStopped(folder)
    await checkKanbanHostIsClosed(folder)
    withExtendedLifetime((watched, boardChanges)) {}
    write(HostProcessEndExitTests.passedLine)
  }

  /// Checks that a watch after the process end throws `FolderWatchError.stopped`.
  ///
  /// - Parameter folder: The folder to watch.
  func checkLateWatchThrowsStopped(_ folder: URL) async {
    do {
      _ = try await HostFolderWatcher.shared.watch(folder)
      fail("a late watch started")
    } catch {
      check(error == .stopped, "a late watch throws \(error)")
    }
  }

  /// Checks that the Kanban host of the process refuses new board work after the process end.
  ///
  /// - Parameter folder: The folder of the board change stream.
  func checkKanbanHostIsClosed(_ folder: URL) async {
    do {
      _ = try await HostKanban.shared.boardChanges(inFolder: folder)
      fail("the Kanban host gave a board change stream after the process end")
    } catch {
      check(error is KanbanHostClosedError, "a late board change stream throws \(error)")
    }
  }

  /// Writes the step, or ends the process with a failure after the step when the condition is
  /// false.
  ///
  /// - Parameters:
  ///   - condition: The result of the check.
  ///   - step: The name of the check.
  func check(_ condition: Bool, _ step: String) {
    if !condition {
      fail(step)
    }
    write(step)
  }

  /// Writes the failed step and ends the process with a failure.
  ///
  /// - Parameter step: The step that failed.
  func fail(_ step: String) -> Never {
    write("FAILED: \(step)")
    exit(EXIT_FAILURE)
  }

  /// Appends one line to the report file. The first call makes the file.
  ///
  /// - Parameter line: The line, with no line end.
  func write(_ line: String) {
    let data = Data((line + "\n").utf8)
    if let handle = FileHandle(forWritingAtPath: reportPath) {
      handle.seekToEndOfFile()
      handle.write(data)
      try? handle.close()
    } else {
      FileManager.default.createFile(atPath: reportPath, contents: data)
    }
  }
}
