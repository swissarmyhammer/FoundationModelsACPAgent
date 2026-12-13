import FoundationModelsACPAgentTestSupport
import Synchronization
import Testing

/// The tests of the gate that limits how many tests with harnesses run at the
/// same time (``HarnessTestGate``, card ^wt1ads5): its queue (``SlotQueue``),
/// and the slot that a test takes when it makes its first harness.
@Suite struct HarnessTestGateTests {
  /// The width of each gate of these tests: one slot, so the second caller
  /// must wait.
  private static let singleSlot = 1

  /// The width of the gate of the proof that two harnesses of one test take
  /// one slot: a second slot is free only when the two harnesses share one.
  private static let twoSlots = 2

  /// The error that a test body throws.
  private struct BodyFailed: Error {}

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
    of gate: SlotQueue, log: StepLog
  ) async -> Task<Void, any Error> {
    let (queued, signal) = AsyncStream<Void>.makeStream()
    let caller = Task {
      try await gate.acquire(whenQueued: { signal.yield() })
      log.record("entered")
    }
    await TestWait.guarding("the stream loop over _ in queued") {
      for await _ in queued {
        break
      }
    }
    return caller
  }

  /// A second caller waits in the queue while the one slot is taken, and it
  /// gets the slot when the first caller releases it.
  @Test func aSecondCallerGetsTheSlotOnlyAfterTheRelease() async throws {
    let gate = SlotQueue(width: Self.singleSlot)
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
    let gate = SlotQueue(width: Self.singleSlot)
    try await gate.acquire()
    let caller = await Self.startQueuedCaller(of: gate, log: StepLog())
    caller.cancel()

    await #expect(throws: CancellationError.self) { try await caller.value }
  }

  /// A slot that a cancelled caller did not get goes to the next caller in
  /// the queue at the release.
  @Test func aReleaseAfterACancelGivesTheSlotToTheNextCaller() async throws {
    let gate = SlotQueue(width: Self.singleSlot)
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

  /// A try while the one slot is taken gets no slot, and does not wait.
  @Test func aTryWhileTheSlotIsTakenGetsNoSlot() async throws {
    let gate = SlotQueue(width: Self.singleSlot)
    try await gate.acquire()

    #expect(!gate.tryAcquire())
  }

  /// Runs `body` in the scope of a ``ClosesHarnessesTrait`` over `gate`, in
  /// the test that runs now.
  ///
  /// - Parameters:
  ///   - gate: The gate of the trait.
  ///   - body: The test body.
  /// - Throws: What the scope throws.
  private static func runScope(
    over gate: SlotQueue, _ body: @escaping @Sendable () async throws -> Void
  ) async throws {
    try await ClosesHarnessesTrait(gate: gate).provideScope(
      for: try #require(Test.current), testCase: Test.Case.current, performing: body)
  }

  /// A test body that makes no harness takes no slot of the gate.
  @Test func aBodyWithNoHarnessTakesNoSlot() async throws {
    let gate = SlotQueue(width: Self.singleSlot)
    let slotWasFree = Mutex(false)
    try await Self.runScope(over: gate) {
      slotWasFree.withLock { $0 = gate.tryAcquire() }
    }

    #expect(slotWasFree.withLock { $0 })
  }

  /// A test body that makes a harness holds a slot of the gate until the
  /// body ends: a caller that asks for the slot in the body gets it only
  /// after the body.
  @Test func aHarnessHoldsTheSlotUntilTheBodyEnds() async throws {
    let gate = SlotQueue(width: Self.singleSlot)
    let log = StepLog()
    let caller = Mutex<Task<Void, any Error>?>(nil)
    try await Self.runScope(over: gate) {
      let harness = try await AgentClientHarness.make()
      let queued = await Self.startQueuedCaller(of: gate, log: log)
      caller.withLock { $0 = queued }
      await harness.close()
      log.record("body")
    }
    try await caller.withLock { $0 }?.value

    #expect(log.recorded == ["body", "entered"])
  }

  /// Two harnesses of one test body take one slot of the gate only.
  @Test func twoHarnessesOfOneBodyTakeOneSlot() async throws {
    let gate = SlotQueue(width: Self.twoSlots)
    let secondSlotWasFree = Mutex(false)
    try await Self.runScope(over: gate) {
      let first = try await AgentClientHarness.make()
      let second = try await AgentClientHarness.makeRecording()
      secondSlotWasFree.withLock { $0 = gate.tryAcquire() }
      await second.close()
      await first.close()
    }

    #expect(secondSlotWasFree.withLock { $0 })
  }

  /// A test body that makes a harness and throws gives the slot back when
  /// the body ends.
  @Test func aBodyThatThrowsGivesTheSlotBack() async throws {
    let gate = SlotQueue(width: Self.singleSlot)
    await #expect(throws: BodyFailed.self) {
      try await Self.runScope(over: gate) {
        _ = try await AgentClientHarness.make()
        throw BodyFailed()
      }
    }

    #expect(gate.tryAcquire())
  }
}
