import Testing

@testable import acp_agent

/// The process end window of `acp` and `run` (card `^30w4z4s`): a signal cancels the process end.
/// What the cancel cuts is a rule of the process end itself (``HostProcessEndOrderTests``).
///
/// The watches are scripted, so no suite arms a process-wide signal.
@Suite("A signal cancels the process end")
struct ProcessEndWindowTests {
  /// Runs the window with the watches, and a process end that waits until the window handled the
  /// arrival of `signal`.
  ///
  /// - Parameters:
  ///   - signal: The script of the one arrival.
  ///   - interrupt: The `SIGINT` watch of the window.
  ///   - terminate: The `SIGTERM` watch of the window.
  /// - Returns: `true` when the process end saw the cancel.
  static func processEndSawCancel<Element: Sendable>(
    after signal: ScriptedSignal<Element>,
    interruptedBy interrupt: InterruptHandler.Installer,
    terminatedBy terminate: TerminationHandler.Installer
  ) async -> Bool {
    let seen = CancelRecord()
    await ProcessEndWindow.run(interruptedBy: interrupt, terminatedBy: terminate) {
      await signal.waitUntilHandled()
      await seen.record(Task.isCancelled)
    }
    return await seen.isCancelled
  }

  @Test("a SIGTERM during the process end cancels it")
  func aTerminationCancelsTheProcessEnd() async {
    let signal = ScriptedSignal<Void>(())
    let sawCancel = await Self.processEndSawCancel(
      after: signal,
      interruptedBy: InterruptHandler.unwatched,
      terminatedBy: { TerminationWatch(arrivals: signal.arrivals, disarm: {}) })
    #expect(sawCancel)
  }

  @Test("the first SIGINT during the process end cancels it")
  func anInterruptCancelsTheProcessEnd() async {
    let signal = ScriptedSignal(InterruptHandler.firstArrival)
    let sawCancel = await Self.processEndSawCancel(
      after: signal,
      interruptedBy: { InterruptWatch(arrivals: signal.arrivals, disarm: {}) },
      terminatedBy: TerminationHandler.unwatched)
    #expect(sawCancel)
  }

  /// Whether the process end saw the cancel.
  actor CancelRecord {
    /// `true` when the process end saw the cancel.
    private(set) var isCancelled = false

    /// Records what the process end saw.
    ///
    /// - Parameter cancelled: `Task.isCancelled` in the process end.
    func record(_ cancelled: Bool) {
      isCancelled = cancelled
    }
  }
}
