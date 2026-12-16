import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The end of a child while its root session compacts. Router runs the signals of a session one at
/// a time, so the mark of ``SessionProjector/handleSentOutputs()`` waits behind the compaction, and
/// only the close of the Router session cancels a compaction. A close, a shutdown or a cancel must
/// not wait for that mark (task ^wywc9qn).
///
/// The `cancelAll()` of a close is a signal too. A close of a root session with an open prompt must
/// not wait behind the compaction for the end of that prompt (task ^yp31pgv).
///
/// The summarizer of the root session waits on a hold, so the compaction runs until the test
/// releases the hold or the close cancels the compaction. No test here has a time.
@Suite(.closesHarnesses) struct SubagentCompactingParentTests {
  /// A text that only the prompt of the compaction summarizer contains. That prompt also holds the
  /// transcript, so its step comes first in the script.
  private static let summarizerMarker = CompactionPrompt.default.text

  /// The summary that the scripted summarizer gives after the release.
  private static let summary = "Values: none.\nThe user started an agent."

  /// A long answer of 4,800 characters. The scripted counter counts one token for each character,
  /// so each turn with it adds 4,825 tokens to the context: the answer and ``fillPrompt``.
  private static let longReply = String(
    repeating: "The stocks of the list went up, and the market closed high. ", count: 80)

  /// The count of the turns with ``longReply`` before the compaction. The last of these turns moves
  /// the context over the trigger, so the next answer starts a compaction.
  ///
  /// The stub window is 131,072 tokens (``StubMetadata/window``), so the trigger is 104,858. The
  /// context before the first of these turns is 2,676 tokens (measured on 2026-12-16). So 21 turns
  /// give 104,001 tokens, under the trigger, and 22 turns give 108,826 tokens, over it.
  private static let turnsBeforeCompaction = 22

  /// The prompt of each turn with ``longReply``. Router can add a notice of the live child to this
  /// prompt, and the notice holds the marker of the child. So the step of this prompt comes before
  /// the step of the child.
  private static let fillPrompt = "Tell me about the market."

  /// The prompt whose answer sends ``heldReply`` and then waits on a hold.
  private static let heldPrompt = "Tell me about the bonds."

  /// The first text of the answer of ``heldPrompt``. The answer runs when this text is on the wire.
  private static let heldReply = "The bonds are calm."

  /// The prompt that is open on the root session while it compacts.
  enum OpenPrompt: CaseIterable, Sendable {
    /// The answer of the prompt runs when the client asks for the compaction.
    case answerRuns

    /// The mail of the prompt waits in the queue that the compaction pauses.
    case mailWaits

    /// The answer of the prompt started the compaction, because the context reached the trigger.
    case answerCompacts

    /// The count of the turns with ``longReply`` before the prompt. The answer of ``answerRuns``
    /// must not start a compaction, so the turn that moves the context over the trigger is absent.
    var turnsBefore: Int {
      self == .answerRuns ? turnsBeforeCompaction - 1 : turnsBeforeCompaction
    }
  }

  /// A root session whose compaction waits on a hold, with a live and announced child.
  private struct CompactingRoot {
    /// The open fixture.
    let fixture: ScriptedPromptFixture

    /// The hold of the child. The child sends its message and ends after the release.
    let childHold: ScriptedHold

    /// The hold of the summarizer.
    let summaryHold: ScriptedHold

    /// The hold of the answer of ``heldPrompt``.
    let answerHold: ScriptedHold

    /// The id of the child.
    let child: SessionId

    /// The run of the child.
    let run: AgentRun

    /// The owner of the prompt that is open on the root session, or `nil` for no open prompt.
    let openPrompt: PromptStateOwner?

    /// The states of the compaction of the root session on the wire now, in wire order.
    var compactionStates: [CompactionStatus?] {
      get async {
        await fixture.collector.updates.compactMap { notification in
          guard case .compactionUpdate(let update) = notification.update else { return nil }
          return update.status
        }
      }
    }

    /// Waits until an `idle` of the root session with a stop reason is on the wire.
    ///
    /// - Parameter stopReason: The stop reason. No earlier prompt of the test ends with it.
    /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
    func waitForTheIdleOfTheRoot(_ stopReason: StopReason) async throws {
      _ = try await fixture.collector.wait(for: "the idle of the root session") { updates in
        updates.contains {
          $0.sessionId == fixture.sessionId && idleState(of: $0.update)?.stopReason == stopReason
        }
      }
    }

    /// Waits until the last state of the child is on the wire.
    ///
    /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
    func waitForTheLastStateOfTheChild() async throws {
      _ = try await fixture.collector.wait(for: "the last state of the child") { updates in
        updates.contains {
          $0.sessionId == child && SubagentMessageWireTests.isLastState($0.update)
        }
      }
    }
  }

  /// Sends ``fillPrompt`` to the root session.
  ///
  /// - Parameter fixture: The open fixture.
  /// - Throws: Whatever the request throws.
  private static func sendFillPrompt(_ fixture: ScriptedPromptFixture) async throws {
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: fillPrompt))
  }

  /// Sends ``fillPrompt`` to the root session, and waits for the end of the prompt.
  ///
  /// - Parameter fixture: The open fixture.
  /// - Throws: Whatever the request throws.
  private static func runFillPrompt(_ fixture: ScriptedPromptFixture) async throws {
    try await sendFillPrompt(fixture)
    await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, fixture.sessionId)
  }

  /// Waits until the start of the compaction is on the wire.
  ///
  /// - Parameter fixture: The open fixture.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  private static func waitForTheCompaction(_ fixture: ScriptedPromptFixture) async throws {
    _ = try await fixture.collector.wait(for: "the start of the compaction") { updates in
      updates.contains { $0.update.kind == .compactionUpdate }
    }
  }

  /// Starts the compaction of the root session, with `openPrompt` open on it.
  ///
  /// - Parameters:
  ///   - openPrompt: The open prompt, or `nil` for none.
  ///   - fixture: The open fixture. Its context is larger than the target of the compaction.
  ///   - session: The Router session of the root session.
  /// - Throws: Whatever a prompt or a wait throws.
  private static func startCompaction(
    with openPrompt: OpenPrompt?, on fixture: ScriptedPromptFixture, session: any RoutedSession
  ) async throws {
    switch openPrompt {
    case .answerRuns:
      _ = try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: heldPrompt))
      _ = try await fixture.collector.wait(for: "the text of the held answer") {
        ScriptedPromptFixture.agentText(in: $0).contains(heldReply)
      }
      session.compact()
      try await waitForTheCompaction(fixture)
    case .mailWaits:
      session.compact()
      try await waitForTheCompaction(fixture)
      try await mailPrompt(on: fixture)
    case .answerCompacts:
      try #require(await session.contextFill >= CompactionConfiguration.defaultTrigger)
      try await sendFillPrompt(fixture)
      try await waitForTheCompaction(fixture)
    case nil:
      session.compact()
      try await waitForTheCompaction(fixture)
    }
  }

  /// Opens a prompt on the root session with the work that the agent does for a `session/prompt`.
  /// A request answers before its mail goes into the session. This call returns after the mail.
  ///
  /// - Parameter fixture: The open fixture.
  /// - Throws: The failure of the requirement that the root session is in the table.
  private static func mailPrompt(on fixture: ScriptedPromptFixture) async throws {
    let agent = fixture.harness.agent
    let root = fixture.sessionId
    let request = AgentClientHarness.makePromptRequest(sessionId: root, text: fillPrompt)
    let entry = try #require(await agent.sessions[root])
    let owner = await agent.beginPrompt(params: request)
    await PromptExecution(
      promptBlocks: request.prompt, promptState: owner, modelName: syntheticModelName
    ).run(session: entry.session, projector: entry.projector) { _ in
      await agent.promptFinished(owner, sessionId: root)
    }
  }

  /// Starts a root session with a child that goes to the background, and then a compaction of the
  /// root session that waits on its hold.
  ///
  /// - Parameter openPrompt: The prompt that is open on the root session while it compacts, or
  ///   `nil` for none.
  /// - Returns: The root session that compacts.
  /// - Throws: Whatever the fixture, a prompt or a wait throws.
  private static func startCompactionWithALiveChild(openPrompt: OpenPrompt? = nil) async throws
    -> CompactingRoot
  {
    let childHold = ScriptedHold()
    let summaryHold = ScriptedHold()
    let answerHold = ScriptedHold()
    let (fixture, prompt) = try await SubagentMessageWireTests.openMessengerChild(
      holdingOn: childHold,
      leadingSteps: [
        .onPrompt(
          containing: summarizerMarker,
          play: [.holdUntilReleased(summaryHold), .textDelta(summary), .endPass]),
        .onPrompt(
          containing: heldPrompt,
          play: [.textDelta(heldReply), .holdUntilReleased(answerHold), .endPass]),
        .onPrompt(containing: fillPrompt, play: [.textDelta(longReply), .endPass]),
      ],
      inlineSettleGrace: 0)
    let root = fixture.sessionId
    _ = try await prompt.value
    let updates = try await fixture.collector.wait(for: "the child is announced") {
      AnnouncedChild.first(in: $0, on: root) != nil
    }
    let child = try #require(AnnouncedChild.first(in: updates, on: root))
    for _ in 0..<(openPrompt?.turnsBefore ?? turnsBeforeCompaction) {
      try await runFillPrompt(fixture)
    }
    let entry = try #require(await fixture.harness.agent.sessions[root])
    let runId = try #require(ULID(ulidString: child.rawValue))
    let run = try #require(await entry.surface.agents?.runner.run(id: runId))
    try await startCompaction(with: openPrompt, on: fixture, session: entry.session)
    let owners = try #require(await fixture.harness.agent.sessions[root]).openPrompts
    try #require(owners.isEmpty == (openPrompt == nil))
    return CompactingRoot(
      fixture: fixture, childHold: childHold, summaryHold: summaryHold, answerHold: answerHold,
      child: child, run: run, openPrompt: owners.first)
  }

  @Test("a close of a root session that compacts ends while a child is live")
  func aCloseEndsDuringTheCompaction() async throws {
    let compacting = try await Self.startCompactionWithALiveChild()
    let agent = compacting.fixture.harness.agent

    _ = try await compacting.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: compacting.fixture.sessionId))
    try await compacting.waitForTheLastStateOfTheChild()

    #expect(await compacting.compactionStates == [.inProgress, .cancelled])
    #expect(await agent.sessions[compacting.child] == nil)
    #expect(await agent.isClosedInStore(compacting.fixture.sessionId))
    await compacting.fixture.close()
  }

  @Test("a shutdown during a compaction of the root session ends while a child is live")
  func aShutdownEndsDuringTheCompaction() async throws {
    let compacting = try await Self.startCompactionWithALiveChild()
    let agent = compacting.fixture.harness.agent

    await agent.shutdown()

    #expect(await compacting.compactionStates == [.inProgress, .cancelled])
    #expect(await agent.sessions[compacting.child] == nil)
    #expect(await agent.isClosedInStore(compacting.fixture.sessionId))
    await compacting.fixture.close()
  }

  @Test("a close ends the wait of a child that ended during the compaction")
  func aCloseEndsTheWaitOfAnEndedChild() async throws {
    let compacting = try await Self.startCompactionWithALiveChild()
    compacting.childHold.release()
    try #require(try await compacting.run.result() == SubagentMessageWireTests.finalText)

    _ = try await compacting.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: compacting.fixture.sessionId))
    try await compacting.waitForTheLastStateOfTheChild()

    #expect(await compacting.compactionStates == [.inProgress, .cancelled])
    await compacting.fixture.close()
  }

  @Test(
    "a cancel during a compaction of the root session ends the child",
    arguments: SubagentHeldRootTests.CancelTarget.allCases, [false, true])
  func aCancelEndsTheChildDuringTheCompaction(
    target: SubagentHeldRootTests.CancelTarget, childEnded: Bool
  ) async throws {
    let compacting = try await Self.startCompactionWithALiveChild()
    if childEnded {
      compacting.childHold.release()
      try #require(try await compacting.run.result() == SubagentMessageWireTests.finalText)
    }

    try await compacting.fixture.harness.connection.sessionCancel(
      CancelSessionNotification(
        sessionId: target == .root ? compacting.fixture.sessionId : compacting.child))
    try await compacting.waitForTheLastStateOfTheChild()

    #expect(await compacting.compactionStates == [.inProgress])
    compacting.summaryHold.release()
    await compacting.fixture.close()
  }

  // MARK: - An open prompt of the root session

  @Test(
    "a close of a root session that compacts cancels its open prompt",
    arguments: OpenPrompt.allCases)
  func aCloseCancelsTheOpenPromptDuringTheCompaction(openPrompt: OpenPrompt) async throws {
    let compacting = try await Self.startCompactionWithALiveChild(openPrompt: openPrompt)
    let root = compacting.fixture.sessionId

    _ = try await compacting.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: root))

    #expect(await compacting.openPrompt?.stopReason == .cancelled)
    try await compacting.waitForTheIdleOfTheRoot(.cancelled)
    #expect(await compacting.compactionStates == [.inProgress, .cancelled])
    #expect(await compacting.fixture.harness.agent.sessions[root] == nil)
    await compacting.fixture.close()
  }

  @Test(
    "a shutdown of a root session that compacts interrupts its open prompt",
    arguments: OpenPrompt.allCases)
  func aShutdownInterruptsTheOpenPromptDuringTheCompaction(openPrompt: OpenPrompt) async throws {
    let compacting = try await Self.startCompactionWithALiveChild(openPrompt: openPrompt)

    let interrupted = StopReason.unknown(PromptExecution.interruptedStopReasonValue)

    await compacting.fixture.harness.agent.shutdown()

    #expect(await compacting.openPrompt?.stopReason == interrupted)
    try await compacting.waitForTheIdleOfTheRoot(interrupted)
    #expect(await compacting.compactionStates == [.inProgress, .cancelled])
    await compacting.fixture.close()
  }

  /// A `session/cancel` during a compaction (Router 48d6c00d):
  ///
  /// - `answerRuns`: the cancel stops the running answer at once, while the compaction that the
  ///   client asked for waits, and the compaction then applies its summary.
  /// - `answerCompacts`: the cancel stops the answer's own automatic compaction, which ends as
  ///   `cancelled`.
  /// - `mailWaits`: the mail waits behind the compaction, and gets its `cancelled` after the
  ///   compaction completes.
  @Test(
    "a cancel of a root session that compacts cancels its open prompt",
    arguments: OpenPrompt.allCases)
  func aCancelEndsTheOpenPromptAfterTheCompaction(openPrompt: OpenPrompt) async throws {
    let compacting = try await Self.startCompactionWithALiveChild(openPrompt: openPrompt)
    let owner = try #require(compacting.openPrompt)

    // The last state of the child comes after the agent handled the cancel.
    try await compacting.fixture.harness.connection.sessionCancel(
      CancelSessionNotification(sessionId: compacting.fixture.sessionId))
    try await compacting.waitForTheLastStateOfTheChild()
    if openPrompt == .mailWaits {
      #expect(await owner.stopReason == nil)
    }
    compacting.summaryHold.release()
    compacting.answerHold.release()
    try await compacting.waitForTheIdleOfTheRoot(.cancelled)

    #expect(await owner.stopReason == .cancelled)
    let compactionEnd: CompactionStatus = openPrompt == .answerCompacts ? .cancelled : .completed
    #expect(await compacting.compactionStates == [.inProgress, compactionEnd])
    await compacting.fixture.close()
  }

  @Test("the views of a child that ends during a compaction come before its last state")
  func theViewsComeBeforeTheLastStateAfterTheCompaction() async throws {
    let compacting = try await Self.startCompactionWithALiveChild()
    compacting.childHold.release()
    try #require(try await compacting.run.result() == SubagentMessageWireTests.finalText)

    compacting.summaryHold.release()
    try await compacting.waitForTheLastStateOfTheChild()

    let updates = await compacting.fixture.collector.updates
    let steps = SubagentHeldRootTests.childSteps(of: compacting.child, in: updates)
    let expected = try SubagentHeldRootTests.expectedSteps(
      on: compacting.fixture.sessionId, in: updates)
    #expect(steps == expected)
    await compacting.fixture.close()
  }
}
