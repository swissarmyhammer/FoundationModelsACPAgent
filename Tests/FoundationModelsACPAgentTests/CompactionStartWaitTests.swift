import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The wait of ``SessionProjector/startCompaction(on:with:)``: it ends after the projector handled
/// the start or the end of the compaction that its caller started, and it never holds its caller
/// when the source or the projector ended, or when its task is cancelled.
///
/// Each test feeds the projector by hand from a synthetic source, so it decides when the projector
/// gets the events of the compaction.
@Suite struct CompactionStartWaitTests {
  /// A projector that reads a hand-fed stream of a synthetic source.
  private struct Fixture {
    /// The projector.
    let projector: SessionProjector

    /// The sink of the projector.
    let sink: RecordingSink

    /// The input end of the outputs that the projector reads.
    let input: AsyncStream<SessionOutput>.Continuation

    /// The synthetic source.
    let source: SessionProjector.Source

    /// Starts a wait for the start of the compaction `signal`, and gives it back when the start
    /// closure of the wait ran. The projector then has the open of the wait in its inbox, before
    /// each output that the test feeds after this call.
    ///
    /// - Parameter signal: The id of the compaction that the start closure gives.
    /// - Returns: The wait, whose value is the count of updates at its end.
    /// - Throws: The failure of the requirement that the start closure ran.
    func startWait(for signal: SignalID) async throws -> Task<Int, Never> {
      let (started, didStart) = AsyncStream.makeStream(of: Void.self)
      let wait = Task {
        _ = await projector.startCompaction(on: source) {
          didStart.yield()
          return signal
        }
        return sink.updates.count
      }
      try #require(await started.first { _ in true } != nil)
      return wait
    }

    /// Feeds one output of the synthetic source.
    ///
    /// - Parameter event: The event of the output.
    func feed(_ event: SessionEvent) {
      input.yield(SessionOutput(origin: .system, event: event))
    }

    /// Ends the outputs and the projector.
    func close() async {
      input.finish()
      await projector.stop()
    }
  }

  /// Makes a projector that reads a hand-fed stream of a synthetic source.
  ///
  /// - Returns: The fixture.
  private static func makeFixture() async -> Fixture {
    let sink = RecordingSink()
    let projector = SessionProjector(
      sessionId: SessionId(rawValue: syntheticSessionIdValue), modelName: syntheticModelName,
      send: sink.send, relay: nil, runCallJoins: RunCallJoinTable())
    let (outputs, input) = AsyncStream.makeStream(of: SessionOutput.self)
    let source = SessionProjector.Source(id: ULID(), session: nil)
    await projector.attach(outputs, from: source)
    return Fixture(projector: projector, sink: sink, input: input, source: source)
  }

  /// The start of the compaction `signal`.
  ///
  /// - Parameter signal: The id of the compaction.
  /// - Returns: The event.
  private static func started(_ signal: SignalID) -> SessionEvent {
    .compactionStarted(CompactionStart(id: signal.description, reason: .requested))
  }

  @Test("the wait ends after the projector handled the start of its compaction")
  func theWaitEndsAfterTheStartOfItsCompaction() async throws {
    let fixture = await Self.makeFixture()
    let signal = SignalID()
    let wait = try await fixture.startWait(for: signal)

    fixture.feed(.textDelta("sent before"))
    fixture.feed(Self.started(signal))

    #expect(await wait.value == 2)
    await fixture.close()
  }

  @Test("the start of another compaction does not end the wait")
  func theStartOfAnotherCompactionDoesNotEndTheWait() async throws {
    let fixture = await Self.makeFixture()
    let signal = SignalID()
    let wait = try await fixture.startWait(for: signal)

    fixture.feed(Self.started(SignalID()))
    fixture.feed(Self.started(signal))

    #expect(await wait.value == 2)
    await fixture.close()
  }

  @Test("a start that the source sent before the caller gave its id ends the wait")
  func aStartBeforeTheIdEndsTheWait() async {
    let fixture = await Self.makeFixture()
    let signal = SignalID()

    _ = await fixture.projector.startCompaction(on: fixture.source) {
      fixture.feed(Self.started(signal))
      return signal
    }

    #expect(fixture.sink.updates.count == 1)
    await fixture.close()
  }

  @Test("the end of the compaction ends the wait")
  func theEndOfTheCompactionEndsTheWait() async throws {
    let fixture = await Self.makeFixture()
    let signal = SignalID()
    let wait = try await fixture.startWait(for: signal)

    fixture.feed(
      .compactionFailed(
        CompactionFailure(
          id: signal.description, reason: .requested, outcome: .cancelled, answerMail: [])))

    #expect(await wait.value == 1)
    await fixture.close()
  }

  @Test("the wait ends when the outputs of the source end")
  func theWaitEndsWithTheOutputsOfTheSource() async throws {
    let fixture = await Self.makeFixture()
    let wait = try await fixture.startWait(for: SignalID())

    fixture.input.finish()

    #expect(await wait.value == 0)
    await fixture.close()
  }

  @Test("the wait ends when the projector stops")
  func theWaitEndsWithTheProjector() async throws {
    let fixture = await Self.makeFixture()
    let wait = try await fixture.startWait(for: SignalID())

    await fixture.projector.stop()

    #expect(await wait.value == 0)
    await fixture.close()
  }

  /// A model slot switch reads the same source id with a new Router session. A wait that a caller
  /// opened on the old session would wait for no event: the closed old session skips its
  /// compaction. So the projector keeps no wait whose session is not the session it reads now.
  @Test("a wait on a session that the projector does not read now ends at once")
  func aWaitOnAReplacedSessionEndsAtOnce() async throws {
    var state = ProjectionState.makeSynthetic()
    let sourceId = ULID()
    let read = NSObject()
    let replaced = NSObject()
    let token = ULID()
    let (continuations, input) = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
    let wait = Task { await withCheckedContinuation { _ = input.yield($0) } }
    let handled = try #require(await continuations.first { _ in true })

    await state.handle(.sourceAttached(sourceId, session: ObjectIdentifier(read)))
    await state.handle(
      .compactionWaitOpened(token: token, sourceId: sourceId, session: ObjectIdentifier(replaced)))
    await state.handle(
      .compactionStartAwaited(token: token, id: SignalID().description, handled: handled))
    await wait.value

    #expect(state.compactionWaits.isEmpty)
    withExtendedLifetime((read, replaced)) {}
  }

  @Test("the wait ends when its task is cancelled")
  func theWaitEndsWhenItsTaskIsCancelled() async throws {
    let fixture = await Self.makeFixture()
    let wait = try await fixture.startWait(for: SignalID())

    wait.cancel()

    #expect(await wait.value == 0)
    await fixture.close()
  }
}
