import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// A cancel of the work of a busy session makes the next `idle` of the session say `cancelled`
/// (``SessionStateLedger/workCancelled()``), also when the end of a prompt comes after the cancel.
@Suite struct CancelledWorkLedgerTests {
  /// The stop reason of the last `idle` that a sink got.
  ///
  /// - Parameter sink: The sink.
  /// - Returns: The stop reason, or `nil` when no `idle` came or the `idle` has none.
  private static func lastStopReason(in sink: RecordingSink) -> StopReason? {
    sink.updates.compactMap(idleState(of:)).last?.stopReason
  }

  /// The end of a prompt, or the end of the run of a sub-agent session, can be on its way to the
  /// ledger when the cancel comes. That end must not take the place of the cancel: the work
  /// stopped because of the cancel.
  ///
  /// - Parameter isPrompt: Whether the end is the end of a prompt that started, and not the end
  ///   of a run (``SessionStateLedger/promptEnded(_:started:)``).
  @Test(arguments: [true, false])
  func anEndAfterTheCancelKeepsTheCancelledIdle(isPrompt: Bool) async {
    let sink = RecordingSink()
    let ledger = SessionStateLedger(send: sink.send)
    let source = ULID()
    if isPrompt {
      await ledger.promptStarted()
    }
    await ledger.workStarted(on: source)

    await ledger.workCancelled()
    await ledger.promptEnded(IdleStateUpdate(stopReason: .endTurn), started: isPrompt)
    await ledger.workEnded(on: source)

    #expect(Self.lastStopReason(in: sink) == .cancelled)
  }

  /// A prompt that starts after the cancel is new work. The next `idle` carries its stop reason.
  @Test
  func aPromptThatStartsAfterTheCancelGivesItsOwnStopReason() async {
    let sink = RecordingSink()
    let ledger = SessionStateLedger(send: sink.send)
    let source = ULID()
    await ledger.workStarted(on: source)
    await ledger.workCancelled()

    await ledger.promptStarted()
    await ledger.promptEnded(IdleStateUpdate(stopReason: .endTurn), started: true)
    await ledger.workEnded(on: source)

    #expect(Self.lastStopReason(in: sink) == .endTurn)
  }

  /// A session with no work gets no new `idle` from a cancel.
  @Test
  func aCancelOfAnIdleSessionSendsNothing() async {
    let sink = RecordingSink()
    let ledger = SessionStateLedger(send: sink.send)

    await ledger.workCancelled()

    #expect(sink.updates.isEmpty)
  }
}
