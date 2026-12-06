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
/// The summarizer of the root session waits on a hold, so the compaction runs until the test
/// releases the hold or the close cancels the compaction. No test here has a time.
@Suite(.closesHarnesses) struct SubagentCompactingParentTests {
  /// A text that only the prompt of the compaction summarizer contains. That prompt also holds the
  /// transcript, so its step comes first in the script.
  private static let summarizerMarker = CompactionPrompt.default.text

  /// The summary that the scripted summarizer gives after the release.
  private static let summary = "Values: none.\nThe user started an agent."

  /// A long answer. The scripted counter counts one token for each character, so
  /// ``turnsBeforeCompaction`` turns fill more of the stub window than the compaction target.
  private static let longReply = String(
    repeating: "The stocks of the list went up, and the market closed high. ", count: 80)

  /// The count of the turns with ``longReply`` before the compaction.
  private static let turnsBeforeCompaction = 5

  /// The prompt of each turn with ``longReply``. Router can add a notice of the live child to this
  /// prompt, and the notice holds the marker of the child. So the step of this prompt comes before
  /// the step of the child.
  private static let fillPrompt = "Tell me about the market."

  /// A root session whose compaction waits on a hold, with a live and announced child.
  private struct CompactingRoot {
    /// The open fixture.
    let fixture: ScriptedPromptFixture

    /// The hold of the child. The child sends its message and ends after the release.
    let childHold: ScriptedHold

    /// The hold of the summarizer.
    let summaryHold: ScriptedHold

    /// The id of the child.
    let child: SessionId

    /// The run of the child.
    let run: AgentRun

    /// The states of the compaction of the root session on the wire now, in wire order.
    var compactionStates: [CompactionStatus?] {
      get async {
        await fixture.collector.updates.compactMap { notification in
          guard case .compactionUpdate(let update) = notification.update else { return nil }
          return update.status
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

  /// Starts a root session with a child that goes to the background, and then a compaction of the
  /// root session that waits on its hold.
  ///
  /// - Returns: The root session that compacts.
  /// - Throws: Whatever the fixture, a prompt or a wait throws.
  private static func startCompactionWithALiveChild() async throws -> CompactingRoot {
    let childHold = ScriptedHold()
    let summaryHold = ScriptedHold()
    let (fixture, prompt) = try await SubagentMessageWireTests.openMessengerChild(
      holdingOn: childHold,
      leadingSteps: [
        .onPrompt(
          containing: summarizerMarker,
          play: [.holdUntilReleased(summaryHold), .textDelta(summary), .endPass]),
        .onPrompt(containing: fillPrompt, play: [.textDelta(longReply), .endPass]),
      ],
      inlineSettleGrace: 0)
    let root = fixture.sessionId
    _ = try await prompt.value
    let updates = try await fixture.collector.wait(for: "the child is announced") {
      AnnouncedChild.first(in: $0, on: root) != nil
    }
    let child = try #require(AnnouncedChild.first(in: updates, on: root))
    for _ in 0..<turnsBeforeCompaction {
      _ = try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: fillPrompt))
      await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, root)
    }
    let entry = try #require(await fixture.harness.agent.sessions[root])
    let runId = try #require(ULID(ulidString: child.rawValue))
    let run = try #require(await entry.surface.agents?.runner.run(id: runId))
    entry.session.compact()
    _ = try await fixture.collector.wait(for: "the start of the compaction") { updates in
      updates.contains {
        if case .compactionUpdate = $0.update { return true }
        return false
      }
    }
    return CompactingRoot(
      fixture: fixture, childHold: childHold, summaryHold: summaryHold, child: child, run: run)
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
    #expect(await agent.sessions[compacting.fixture.sessionId]?.isClosed == true)
    await compacting.fixture.close()
  }

  @Test("a shutdown during a compaction of the root session ends while a child is live")
  func aShutdownEndsDuringTheCompaction() async throws {
    let compacting = try await Self.startCompactionWithALiveChild()
    let agent = compacting.fixture.harness.agent

    await agent.shutdown()

    #expect(await compacting.compactionStates == [.inProgress, .cancelled])
    #expect(await agent.sessions[compacting.child] == nil)
    #expect(await agent.sessions[compacting.fixture.sessionId]?.isClosed == true)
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
