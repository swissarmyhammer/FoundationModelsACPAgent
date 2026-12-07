import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The wait of ``SessionProjector/handleSentOutputs()``: it ends after the projector handled each
/// output that the Router session sent before, and it never holds its caller when the session or
/// the projector ended (task ^wywc9qn).
///
/// Each test feeds the projector by hand, so it decides when the projector gets the `signalDone`
/// of the wait.
@Suite struct SentOutputsWaitTests {
  /// The prefix of the folders of this suite.
  private static let label = "SentOutputsWaitTests"

  /// A projector that reads a hand-fed stream, and the Router session that gets its signals.
  private struct Fixture {
    /// The projector.
    let projector: SessionProjector

    /// The sink of the projector.
    let sink: RecordingSink

    /// The input end of the outputs that the projector reads.
    let input: AsyncStream<SessionOutput>.Continuation

    /// The Router session.
    let session: any RoutedSession

    /// Starts a wait, and gives it back when the Router session sent the `signalDone` of the
    /// wait. The projector does not have this output yet.
    ///
    /// - Returns: The wait, whose value is the count of updates at its end, and the output.
    /// - Throws: The failure of the requirement that the session sent the output.
    func startWait() async throws -> (updateCount: Task<Int, Never>, signalDone: SessionOutput) {
      let outputs = await session.streamSessionEvents()
      let updateCount = Task {
        await projector.handleSentOutputs()
        return sink.updates.count
      }
      let signalDone = await outputs.first { output in
        if case .signalDone = output.event { return true }
        return false
      }
      return (updateCount, try #require(signalDone))
    }

    /// Ends the projector and the session.
    func close() async {
      input.finish()
      await projector.stop(after: [session.id])
      await session.close()
    }
  }

  /// Makes a projector that reads a hand-fed stream of a live Router session.
  ///
  /// - Returns: The fixture.
  /// - Throws: Whatever the stub profile throws.
  private static func makeFixture() async throws -> Fixture {
    let profile = try await makeStubProfile(
      cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"))
    let session = profile.standard.makeSession(
      workingDirectory: makeResolvedDirectory(label: "\(label)-repo"),
      recordingRoot: makeResolvedDirectory(label: "\(label)-root"))
    let sink = RecordingSink()
    let projector = SessionProjector(
      sessionId: SessionId(rawValue: syntheticSessionIdValue), modelName: syntheticModelName,
      send: sink.send, relay: nil, runCallJoins: RunCallJoinTable())
    let (outputs, input) = AsyncStream.makeStream(of: SessionOutput.self)
    await projector.attach(
      outputs, from: SessionProjector.Source(id: session.id, session: session))
    return Fixture(projector: projector, sink: sink, input: input, session: session)
  }

  @Test("the wait ends after the projector handled the outputs before the signal")
  func theWaitEndsAfterTheSentOutputs() async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()

    fixture.input.yield(SessionOutput(origin: .system, event: .textDelta("sent before")))
    fixture.input.yield(wait.signalDone)

    #expect(await wait.updateCount.value == 1)
    await fixture.close()
  }

  @Test("the wait ends when the outputs of the session end with no answer to the signal")
  func theWaitEndsWithTheOutputsOfTheSession() async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()

    fixture.input.yield(SessionOutput(origin: .system, event: .textDelta("sent before")))
    fixture.input.finish()

    #expect(await wait.updateCount.value == 1)
    await fixture.close()
  }

  @Test("a wait that started on a replaced session ends with the outputs of that session")
  func theWaitEndsWhenTheSessionIsReplaced() async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()
    let replace = Task { await fixture.projector.replace(with: fixture.session) }

    fixture.input.yield(SessionOutput(origin: .system, event: .textDelta("sent before")))
    fixture.input.finish()

    #expect(await wait.updateCount.value == 1)
    await replace.value
    // The projector now reads the session itself, so the session answers the next wait.
    await fixture.projector.handleSentOutputs()
    #expect(fixture.sink.updates.count == 1)
    await fixture.session.close()
    await fixture.projector.stop(after: [fixture.session.id])
  }

  @Test("the wait ends when the projector stops")
  func theWaitEndsWithTheProjector() async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()

    await fixture.projector.stop()

    #expect(await wait.updateCount.value == 0)
    await fixture.close()
  }

  @Test("a wait on a closed session and a stopped projector ends")
  func aWaitAfterTheEndReturns() async throws {
    let fixture = try await Self.makeFixture()
    await fixture.close()

    await fixture.projector.handleSentOutputs()

    #expect(fixture.sink.updates.isEmpty)
  }

  /// The start of a compaction of the session.
  private static let compactionStarted = SessionOutput(
    origin: .system,
    event: .compactionStarted(CompactionStart(id: "compaction", reason: .requested)))

  @Test("a cancelled wait ends when the session compacts", arguments: [false, true])
  func aCancelledWaitEndsDuringACompaction(isCancelledFirst: Bool) async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()

    if isCancelledFirst {
      wait.updateCount.cancel()
      fixture.input.yield(Self.compactionStarted)
    } else {
      fixture.input.yield(Self.compactionStarted)
      wait.updateCount.cancel()
    }

    #expect(await wait.updateCount.value == 1)
    await fixture.close()
  }

  @Test("a cancelled wait with no compaction still ends after the sent outputs")
  func aCancelledWaitWithNoCompactionKeepsTheOrder() async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()

    wait.updateCount.cancel()
    fixture.input.yield(SessionOutput(origin: .system, event: .textDelta("sent before")))
    fixture.input.yield(wait.signalDone)

    #expect(await wait.updateCount.value == 1)
    await fixture.close()
  }

  @Test("a wait that is not cancelled goes on through a compaction")
  func aWaitGoesOnThroughACompaction() async throws {
    let fixture = try await Self.makeFixture()
    let wait = try await fixture.startWait()

    fixture.input.yield(Self.compactionStarted)
    fixture.input.yield(SessionOutput(origin: .system, event: .textDelta("sent before")))
    fixture.input.yield(wait.signalDone)

    #expect(await wait.updateCount.value == 2)
    await fixture.close()
  }

  /// Makes the state of an inbox reader with no open prompt and no source.
  ///
  /// - Returns: The state.
  private static func makeState() -> ProjectionState {
    let sink = RecordingSink()
    let joins = RunCallJoinTable()
    return ProjectionState(
      translator: ACPEventTranslator(
        sessionId: SessionId(rawValue: syntheticSessionIdValue), parentSessionId: nil,
        send: sink.send, modelName: syntheticModelName, runCallJoins: joins),
      send: sink.send, holds: joins.holds, relay: nil, stateLedger: nil,
      background: BackgroundWatch(), settlements: SettlementWatch(), liftMailDeliveryPause: {},
      mailTurnEnded: {}, recordDelivery: { _ in }, contextBreakdown: { nil })
  }

  @Test(
    "a cancel after a wait ended with its source keeps no id of the signal",
    arguments: [false, true])
  func aLateCancelOfAnEndedWaitKeepsNoId(sourceEndsDuringTheWait: Bool) async throws {
    var state = Self.makeState()
    let sourceId = ULID()
    let signal = SignalID()
    let (continuations, input) = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
    let wait = Task { await withCheckedContinuation { _ = input.yield($0) } }
    let handled = try #require(await continuations.first { _ in true })

    if sourceEndsDuringTheWait {
      await state.handle(.sourceAttached(sourceId))
    }
    await state.handle(.signalAwaited(signal, from: sourceId, handled: handled))
    await state.handle(.sourceEnded(sourceId))
    await wait.value
    await state.handle(.signalWaitHurried(signal))

    #expect(state.hurriedSignals.isEmpty)
  }
}
