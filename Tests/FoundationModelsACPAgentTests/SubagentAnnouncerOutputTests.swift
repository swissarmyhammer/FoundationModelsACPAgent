import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The tests of three parts of the announcer.
/// The first part keeps the events for the projector of a child session.
/// The second part looks up the live session of a run.
/// The third part is the end of the run. The outputs end, the child settles, and the hold
/// on the final status of its `agents` call ends.
extension SubagentAnnouncerTests {
  /// The outputs, the session lookup and the end of a run, with an outlet that records what it gets.
  @Suite struct Outputs {
    /// The root session of the outlets of this suite.
    private static let root = SessionId(rawValue: ULID().description)

    /// The completion token of the `agents` call of a run.
    private static let token = "01OUTPUTSTESTCALLTOKEN0001"

    /// The sources that the first delivery of a run got, in order.
    private typealias Sources = WatchedValue<[SubagentSource]>

    /// The final reports that the outlet settled, in order.
    private typealias Settlements = WatchedValue<[SubagentReport]>

    /// One text event as a session sends it.
    ///
    /// - Parameter text: The text.
    /// - Returns: The output.
    private static func output(_ text: String) -> SessionOutput {
      SessionOutput(origin: .system, event: .textDelta(text))
    }

    /// A live Router session that stands for the session of a run.
    ///
    /// - Returns: The session.
    /// - Throws: Whatever the stub profile throws.
    private static func makeSession() async throws -> any RoutedSession {
      let profile = try await makeStubProfile(
        cacheDirectory: makeResolvedDirectory(label: "SubagentAnnouncerOutputTests-cache"))
      return profile.standard.makeSession(
        workingDirectory: makeResolvedDirectory(label: "SubagentAnnouncerOutputTests-repo"),
        recordingRoot: makeResolvedDirectory(label: "SubagentAnnouncerOutputTests-root"),
      inlineSettleGrace: CatalogContext.defaultInlineSettleGrace, correctiveRetryCap: nil, personNoticeSink: DroppingPersonNoticeSink())
    }

    /// Makes an outlet that records the source of the first delivery of each run and the
    /// settlements.
    ///
    /// - Parameters:
    ///   - sources: The sources of the deliveries.
    ///   - settlements: The final reports that the outlet settled.
    ///   - holds: The holds that a settlement releases, as the real outlet does.
    ///   - session: What the directory finds for a run.
    ///   - link: What the outlet finds as the link of a run.
    ///   - handleMessages: The wait for the messages of a run.
    ///   - willSettle: The work of a settlement before the outlet records it.
    ///   - didDeliver: Runs after each delivery.
    /// - Returns: The outlet.
    private static func makeOutlet(
      sources: Sources, settlements: Settlements = Settlements([]), holds: AgentCallHolds? = nil,
      session: @escaping @Sendable (ULID) -> (any RoutedSession)? = { _ in nil },
      link: @escaping @Sendable (SubagentReport) async -> SubagentLink = { _ in .none },
      handleMessages: @escaping @Sendable (SubagentReport) async -> Void = { _ in },
      willSettle: @escaping @Sendable (SubagentReport) async -> Void = { _ in },
      didDeliver: @escaping @Sendable () -> Void = {}
    ) -> SubagentOutlet {
      SubagentOutlet(
        root: root,
        link: link,
        deliver: { report, _, _, source in
          defer { didDeliver() }
          if let source {
            sources.update { $0.append(source) }
          }
          return .sent(SubagentAnnouncerTests.makeSnapshot(of: report))
        },
        session: session,
        handleMessages: handleMessages,
        settle: { report in
          await willSettle(report)
          if let token = report.completionToken {
            _ = holds?.release(token)
          }
          settlements.update { $0.append(report) }
        },
        parentReport: { _ in nil })
    }

    /// Observes one event of a run through the closure form of the hook.
    ///
    /// - Parameters:
    ///   - announcer: The announcer.
    ///   - report: The report of the run.
    ///   - text: The text of the event.
    private static func observe(
      _ announcer: SubagentAnnouncer, _ report: SubagentReport, _ text: String
    ) {
      announcer.observe(
        runID: report.runID, output: output(text), watchEnd: {}, makeReport: { report })
    }

    /// Reads each output of a stream until it ends.
    ///
    /// - Parameter source: The source of the run.
    /// - Returns: The outputs, in order.
    private static func drain(_ source: SubagentSource) async -> [SessionOutput] {
      var outputs: [SessionOutput] = []
      await TestWait.guarding("the stream loop over next in source.outputs") {
        for await next in source.outputs {
          outputs.append(next)
        }
      }
      return outputs
    }

    // MARK: The order and the end of the outputs

    /// The outputs of a run reach the projector of its child in the order of the events.
    /// They start at the first event.
    @Test
    func theKeptOutputsKeepTheOrderOfTheEvents() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      announcer.bind(Self.makeOutlet(sources: sources, session: { _ in session }))
      let report = SubagentAnnouncerTests.makeReport()

      for text in ["a", "b", "c"] {
        Self.observe(announcer, report, text)
      }
      let source = try await sources.wait(for: "the first delivery") { !$0.isEmpty }[0]
      await announcer.stop()

      #expect(await Self.drain(source).map(Self.text) == ["a", "b", "c"])
      await session.close()
    }

    /// The text of an output, for a comparison.
    ///
    /// - Parameter output: The output.
    /// - Returns: The text of a text event, or an empty string.
    private static func text(of output: SessionOutput) -> String {
      if case .textDelta(let text) = output.event { return text }
      return ""
    }

    /// The announcer asks the directory for the session once, when it finds it.
    @Test
    func theSessionIsLookedUpOnceWhenTheDirectoryFindsIt() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let lookups = Mutex(0)
      announcer.bind(
        Self.makeOutlet(
          sources: sources,
          session: { _ in
            lookups.withLock { $0 += 1 }
            return session
          }))
      let report = SubagentAnnouncerTests.makeReport()

      for text in ["a", "b", "c"] {
        Self.observe(announcer, report, text)
      }
      _ = try await sources.wait(for: "the first delivery") { !$0.isEmpty }

      #expect(lookups.withLock { $0 } == 1)
      await announcer.stop()
      await session.close()
    }

    /// The first delivery of a run comes while the announcer asks the directory for the session
    /// of the run. The delivery does not ask the directory a second time.
    ///
    /// The probe makes the lookup slow when the report of the run is in the queue before the
    /// lookup. Then the lookup ends only after the first delivery. The link of the run waits
    /// until the lookup starts, so the delivery cannot come before it.
    @Test
    func aDeliveryDuringTheLookupDoesNotAskTheDirectoryAgain() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let probe = SlowLookupProbe()
      announcer.bind(
        Self.makeOutlet(
          sources: sources,
          session: { _ in
            probe.lookUp()
            return session
          },
          link: { _ in
            _ = try? await probe.started.wait(for: "the start of the lookup") { $0 }
            return .callId(ToolCallId(rawValue: "call"))
          },
          didDeliver: { probe.delivered.signal() }))
      let report = SubagentAnnouncerTests.makeReport(completionToken: Self.token)

      await SlowLookupProbe.onThreadOfItsOwn {
        announcer.observe(
          runID: report.runID, output: Self.output("a"), watchEnd: { probe.reportIsQueued() },
          makeReport: { report })
      }
      _ = try await sources.wait(for: "the first delivery") { !$0.isEmpty }

      #expect(probe.lookups == 1)
      await announcer.stop()
      await session.close()
    }

    /// The directory has no session at the first event, and has it at the next event. The
    /// child is announced with its session, and it keeps its content.
    @Test
    func aSessionThatAppearsAtALaterEventIsFound() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let known = Mutex<(any RoutedSession)?>(nil)
      let linkReleased = WatchedValue(false)
      announcer.bind(
        Self.makeOutlet(
          sources: sources, session: { _ in known.withLock { $0 } },
          link: { _ in
            _ = try? await linkReleased.wait(for: "the link") { $0 }
            return .callId(ToolCallId(rawValue: "call"))
          }))
      let report = SubagentAnnouncerTests.makeReport(completionToken: Self.token)

      Self.observe(announcer, report, "first")
      known.withLock { $0 = session }
      Self.observe(announcer, report, "second")
      linkReleased.update { $0 = true }

      let source = try await sources.wait(for: "the first delivery") { !$0.isEmpty }[0]
      #expect(source.session.id == session.id)
      await announcer.stop()
      await session.close()
    }

    /// The events come before the bind, so nobody asked the directory. The delivery asks it, so
    /// the child is announced with its session.
    @Test
    func aSessionThatAppearsBeforeTheDeliveryIsFound() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let report = SubagentAnnouncerTests.makeReport()
      Self.observe(announcer, report, "before the bind")

      announcer.bind(Self.makeOutlet(sources: sources, session: { _ in session }))

      let source = try await sources.wait(for: "the first delivery") { !$0.isEmpty }[0]
      #expect(source.session.id == session.id)
      await announcer.stop()
      await session.close()
    }

    /// The number of outputs of the test of many outputs.
    private static let manyOutputs = 10_001

    /// The projector of a child gets each output of its run, also when the run gave a very large
    /// number of them before the client knew the child.
    @Test
    func theProjectorGetsEachOfManyOutputs() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let report = SubagentAnnouncerTests.makeReport()
      let texts = (0..<Self.manyOutputs).map { "\($0)" }
      for text in texts {
        Self.observe(announcer, report, text)
      }

      announcer.bind(Self.makeOutlet(sources: sources, session: { _ in session }))
      let source = try await sources.wait(for: "the first delivery") { !$0.isEmpty }[0]
      await announcer.stop()

      #expect(await Self.drain(source).map(Self.text) == texts)
      await session.close()
    }

    /// The outputs of a run end when its state is dropped.
    /// So the projector of the child reads to the end.
    @Test
    func theOutputsEndWhenTheRunEnds() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      announcer.bind(Self.makeOutlet(sources: sources, session: { _ in session }))
      let report = SubagentAnnouncerTests.makeReport()
      Self.observe(announcer, report, "a")
      let source = try await sources.wait(for: "the first delivery") { !$0.isEmpty }[0]

      announcer.observe(
        SubagentAnnouncerTests.makeReport(
          runID: report.runID, state: SubagentAnnouncerTests.endedState),
        isFinal: true)

      #expect(await Self.drain(source).map(Self.text) == ["a"])
      await announcer.stop()
      await session.close()
    }

    // MARK: The stop

    /// The stop ends the outputs of a run that is live. It settles the run and releases its hold.
    /// So the final status of its call goes out, and the projector of the child ends.
    @Test
    func theStopEndsTheOutputsSettlesTheLiveRunsAndReleasesTheHolds() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let settlements = Settlements([])
      announcer.bind(
        Self.makeOutlet(
          sources: sources, settlements: settlements, holds: announcer.holds,
          session: { _ in session }))
      let report = SubagentAnnouncerTests.makeReport(completionToken: Self.token)
      announcer.holds.runObserved(Self.token)
      announcer.holds.hold(Self.token)
      Self.observe(announcer, report, "a")
      let source = try await sources.wait(for: "the first delivery") { !$0.isEmpty }[0]

      await announcer.stop()

      #expect(await Self.drain(source).map(Self.text) == ["a"])
      #expect(settlements.value.map(\.runID) == [report.runID])
      #expect(announcer.holds.heldCount == 0)
      await session.close()
    }

    // MARK: The order of the ends

    /// A run ends while the settlement of a run that it started is in progress. The settlement of
    /// the parent starts after the settlement of the child, because it retires the child too. The
    /// child then sends its last state first.
    @Test
    func theSettlementOfAParentStartsAfterTheSettlementOfItsChild() async throws {
      let session = try await Self.makeSession()
      let announcer = SubagentAnnouncer()
      let sources = Sources([])
      let settlements = Settlements([])
      let started = WatchedValue<[ULID]>([])
      let childReleased = LateAnswerGate()
      let parent = SubagentAnnouncerTests.makeReport()
      let child = SubagentAnnouncerTests.makeReport(caller: parent.runID)
      announcer.bind(
        Self.makeOutlet(
          sources: sources, settlements: settlements, session: { _ in session },
          willSettle: { report in
            started.update { $0.append(report.runID) }
            if report.runID == child.runID {
              await childReleased.wait()
            }
          }))
      Self.observe(announcer, parent, "parent")
      let parentSource = try await sources.wait(for: "the delivery of the parent") {
        !$0.isEmpty
      }[0]
      Self.observe(announcer, child, "child")
      announcer.observe(
        SubagentAnnouncerTests.makeReport(
          runID: child.runID, caller: parent.runID, state: SubagentAnnouncerTests.endedState),
        isFinal: true)
      _ = try await started.wait(for: "the settlement of the child") { !$0.isEmpty }
      announcer.observe(
        SubagentAnnouncerTests.makeReport(
          runID: parent.runID, state: SubagentAnnouncerTests.endedState),
        isFinal: true)
      // The outputs of the parent end when its state is dropped, so its settlement is next.
      _ = await Self.drain(parentSource)
      await childReleased.open()
      await announcer.stop()

      #expect(started.value == [child.runID, parent.runID])
      #expect(settlements.value.map(\.runID) == [child.runID, parent.runID])
      await session.close()
    }

    /// What ends the wait for the messages of a run.
    enum MessageWaitEnd: CaseIterable {
      /// The stop of the announcer.
      case stop

      /// A cancel of the session, while the settlement waits.
      case cancelOfTheSession

      /// A cancel of the session, before the settlement starts.
      case cancelBeforeTheEnd

      /// The final report of a cancelled run.
      case cancelledReport
    }

    @Test(
      "a stop or a cancel ends the wait for the messages, and does not cancel the settlement",
      arguments: MessageWaitEnd.allCases)
    func theMessageWaitEndsAndTheSettlementRuns(end: MessageWaitEnd) async throws {
      let announcer = SubagentAnnouncer()
      let settlements = Settlements([])
      let sources = Sources([])
      let waits = WatchedValue<[ULID]>([])
      let settledCancelled = WatchedValue<[Bool]>([])
      // No one releases this hold, so only a cancel of the task ends the wait.
      let hold = ScriptedHold()
      let run = SubagentAnnouncerTests.makeReport()
      announcer.bind(
        Self.makeOutlet(
          sources: sources, settlements: settlements,
          handleMessages: { report in
            waits.update { $0.append(report.runID) }
            try? await hold.waitForRelease()
          },
          willSettle: { _ in settledCancelled.update { $0.append(Task.isCancelled) } }))
      Self.observe(announcer, run, "work")
      if end == .cancelBeforeTheEnd {
        announcer.hurryEnd(of: run.runID)
      }
      let state =
        end == .cancelledReport
        ? StateUpdate.idle(PromptExecution.idleState(for: .cancelled))
        : SubagentAnnouncerTests.endedState
      let final = SubagentAnnouncerTests.makeReport(runID: run.runID, state: state)
      announcer.observe(final, isFinal: true)
      _ = try await waits.wait(for: "the wait for the messages") { !$0.isEmpty }
      if end == .cancelOfTheSession {
        announcer.hurryEnd(of: run.runID)
      }
      if end != .stop {
        _ = try await settlements.wait(for: "the settlement") { !$0.isEmpty }
      }
      await announcer.stop()

      #expect(waits.value == [run.runID])
      #expect(settledCancelled.value == [false])
      #expect(settlements.value == [final])
    }

    // MARK: The order of the hold and the end

    /// A run that ended at its first event leaves no hold. The hold of the call comes after the
    /// end of the run, so it is not placed. The final status of the call is not kept for ever.
    @Test
    func aRunThatEndedAtItsFirstEventLeavesNoHold() async throws {
      let announcer = SubagentAnnouncer()
      let settlements = Settlements([])
      announcer.bind(
        Self.makeOutlet(sources: Sources([]), settlements: settlements, holds: announcer.holds))
      let running = SubagentAnnouncerTests.makeReport(completionToken: Self.token)
      let ended = SubagentAnnouncerTests.makeReport(
        runID: running.runID, state: SubagentAnnouncerTests.endedState, completionToken: Self.token)

      announcer.observe(
        runID: running.runID, output: Self.output("a"),
        watchEnd: { announcer.observe(ended, isFinal: true) }, makeReport: { running })
      _ = try await settlements.wait(for: "the settlement") { !$0.isEmpty }
      announcer.holds.hold(Self.token)

      #expect(announcer.holds.heldCount == 0)
      await announcer.stop()
    }
  }
}

/// A probe of the directory lookups of one run. It counts the lookups. A lookup that starts after
/// the report of the run is in the queue waits until the first delivery. So a delivery that asks
/// the directory again does it while the first lookup is in progress.
private final class SlowLookupProbe: Sendable {
  /// The state that the lookups and the hooks change.
  private struct State {
    /// The number of lookups.
    var lookups = 0

    /// Whether the report of the run is in the queue.
    var isQueued = false

    /// Whether a lookup waited for the first delivery already.
    var hasWaited = false
  }

  /// The state, under a lock because the lookups come from different threads.
  private let state = Mutex(State())

  /// Whether a lookup started.
  let started = WatchedValue(false)

  /// The signal of each delivery.
  let delivered = DispatchSemaphore(value: 0)

  /// The number of lookups.
  var lookups: Int {
    state.withLock { $0.lookups }
  }

  /// Records that the report of the run is in the queue.
  func reportIsQueued() {
    state.withLock { $0.isQueued = true }
  }

  /// Counts a lookup. The first lookup that starts after the report is in the queue waits for
  /// the first delivery. It blocks its thread, so only a thread of its own may call it.
  func lookUp() {
    let mustWait = state.withLock { state -> Bool in
      state.lookups += 1
      defer { state.hasWaited = state.hasWaited || state.isQueued }
      return state.isQueued && !state.hasWaited
    }
    started.update { $0 = true }
    if mustWait {
      delivered.wait()
    }
  }

  /// Runs `work` on a new thread, which is not a thread of the cooperative pool. So a wait of
  /// the work takes no thread of the pool.
  ///
  /// - Parameter work: The work.
  static func onThreadOfItsOwn(_ work: @escaping @Sendable () -> Void) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      Thread {
        work()
        continuation.resume()
      }.start()
    }
  }
}
