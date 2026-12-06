import FoundationModelsACPAgentTestSupport
import Synchronization
import Testing

/// The tests of ``HarnessTestGate``: the gate that limits how many tests with
/// harnesses run at the same time (card ^wt1ads5).
@Suite struct HarnessTestGateTests {
  /// The width of each gate of these tests: one slot, so the second caller
  /// must wait.
  private static let singleSlot = 1

  /// The steps of one proof, in the order that they occurred.
  private final class StepLog: Sendable {
    /// The steps.
    private let steps = Mutex<[String]>([])

    /// The recorded steps, in order.
    var recorded: [String] {
      steps.withLock { $0 }
    }

    /// Records one step.
    ///
    /// - Parameter step: The name of the step.
    func record(_ step: String) {
      steps.withLock { $0.append(step) }
    }
  }

  /// Starts a caller that takes a slot of `gate`, and waits until the caller
  /// is in the queue of the gate.
  ///
  /// - Parameters:
  ///   - gate: The gate. Its one slot is taken.
  ///   - log: The log that gets the step `entered` when the caller has the
  ///     slot.
  /// - Returns: The task of the caller.
  private static func startQueuedCaller(
    of gate: HarnessTestGate, log: StepLog
  ) async -> Task<Void, any Error> {
    let (queued, signal) = AsyncStream<Void>.makeStream()
    let caller = Task {
      try await gate.acquire(whenQueued: { signal.yield() })
      log.record("entered")
    }
    for await _ in queued {
      break
    }
    return caller
  }

  /// A second caller waits in the queue while the one slot is taken, and it
  /// gets the slot when the first caller releases it.
  @Test func aSecondCallerGetsTheSlotOnlyAfterTheRelease() async throws {
    let gate = HarnessTestGate(width: Self.singleSlot)
    let log = StepLog()
    try await gate.acquire()
    let caller = await Self.startQueuedCaller(of: gate, log: log)
    log.record("released")
    gate.release()
    try await caller.value

    #expect(log.recorded == ["released", "entered"])
  }

  /// A cancel of a caller in the queue ends its wait with a
  /// `CancellationError`.
  @Test func aCancelEndsTheWaitOfAQueuedCaller() async throws {
    let gate = HarnessTestGate(width: Self.singleSlot)
    try await gate.acquire()
    let caller = await Self.startQueuedCaller(of: gate, log: StepLog())
    caller.cancel()

    await #expect(throws: CancellationError.self) { try await caller.value }
  }

  /// A slot that a cancelled caller did not get goes to the next caller in
  /// the queue at the release.
  @Test func aReleaseAfterACancelGivesTheSlotToTheNextCaller() async throws {
    let gate = HarnessTestGate(width: Self.singleSlot)
    let log = StepLog()
    try await gate.acquire()
    let cancelled = await Self.startQueuedCaller(of: gate, log: StepLog())
    cancelled.cancel()
    _ = await cancelled.result
    let next = await Self.startQueuedCaller(of: gate, log: log)
    gate.release()
    try await next.value

    #expect(log.recorded == ["entered"])
  }

  /// ``ClosesHarnessesTrait`` holds a slot of its gate while the test body
  /// runs, and releases it after the body: a caller that asks for the slot
  /// in the body gets it only after the body.
  @Test func theTraitHoldsASlotWhileTheTestBodyRuns() async throws {
    let gate = HarnessTestGate(width: Self.singleSlot)
    let log = StepLog()
    let caller = Mutex<Task<Void, any Error>?>(nil)
    let trait = ClosesHarnessesTrait(gate: gate)
    try await trait.provideScope(
      for: try #require(Test.current), testCase: Test.Case.current
    ) {
      let queued = await Self.startQueuedCaller(of: gate, log: log)
      caller.withLock { $0 = queued }
      log.record("body")
    }
    try await caller.withLock { $0 }?.value

    #expect(log.recorded == ["body", "entered"])
  }
}
