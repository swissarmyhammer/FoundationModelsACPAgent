import Testing

@testable import acp_agent

/// The process end window of `acp` and `run` (card `^30w4z4s`): a signal cancels the process end.
///
/// The watches are scripted, so no suite arms a process-wide signal. The process end of each test
/// waits until a cancel ends its wait, so a test that gets no cancel does not end.
@Suite("A signal cancels the process end")
struct ProcessEndWindowTests {
  /// Runs the window with the scripted watches and a process end that waits for its cancel. The
  /// script sends one arrival after the process end started.
  ///
  /// - Parameters:
  ///   - interrupt: The `SIGINT` watch of the window.
  ///   - terminate: The `SIGTERM` watch of the window.
  ///   - sendArrival: Sends the one arrival of the script.
  /// - Returns: `true` when the process end saw the cancel.
  static func processEndSawCancel(
    interruptedBy interrupt: InterruptHandler.Installer,
    terminatedBy terminate: TerminationHandler.Installer,
    sendingArrival sendArrival: @escaping @Sendable () -> Void
  ) async -> Bool {
    let seen = CancelRecord()
    // A stream that gets no element: its iteration ends only at the cancel of its task.
    let (holds, hold) = AsyncStream<Never>.makeStream()
    await ProcessEndWindow.run(interruptedBy: interrupt, terminatedBy: terminate) {
      sendArrival()
      for await _ in holds {}
      await seen.record(Task.isCancelled)
    }
    hold.finish()
    return await seen.isCancelled
  }

  @Test("a SIGTERM during the process end cancels it")
  func aTerminationCancelsTheProcessEnd() async {
    let (arrivals, arrival) = AsyncStream<Void>.makeStream()
    let sawCancel = await Self.processEndSawCancel(
      interruptedBy: InterruptHandler.unwatched,
      terminatedBy: { TerminationWatch(arrivals: arrivals, disarm: { arrival.finish() }) },
      sendingArrival: { arrival.yield() })
    #expect(sawCancel)
  }

  @Test("the first SIGINT during the process end cancels it")
  func anInterruptCancelsTheProcessEnd() async {
    let (arrivals, arrival) = AsyncStream<Int>.makeStream()
    let sawCancel = await Self.processEndSawCancel(
      interruptedBy: { InterruptWatch(arrivals: arrivals, disarm: { arrival.finish() }) },
      terminatedBy: TerminationHandler.unwatched,
      sendingArrival: { arrival.yield(InterruptHandler.firstArrival) })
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
