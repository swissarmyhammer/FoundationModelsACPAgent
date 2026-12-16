import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// A new session tells the person one time when the window of its model is too small for its
/// agent (``ContextFit``), and a compaction that cannot make room states the same numbers.
///
/// The stub model has a window of 131,072 tokens and counts one token for each character, and
/// the instructions of a fixture session are about 1,400 characters. So a fixture session with
/// the default settings holds its agent, and gets no notice. A test that wants the notice sets a
/// compaction target under the size of the instructions in the user configuration: the agent
/// then leaves no room to compact.
@Suite(.closesHarnesses) struct ContextFitSessionTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ContextFitSessionTests"

  /// The user configuration of a session whose agent leaves no room to compact: a target of 524
  /// tokens of the stub window, under the instructions of a fixture session. The trigger is over
  /// the context of each prompt of this suite, so no prompt compacts by itself.
  private static let noRoomConfig = "compaction:\n  trigger: 0.9\n  target: 0.004\n"

  /// The user configuration of a session whose first tool result crosses the trigger, with a
  /// target that leaves no room: the dead end of a compaction.
  private static let deadEndConfig = "compaction:\n  trigger: 0.008\n  target: 0.004\n"

  /// The text that the scripted model answers.
  private static let answer = "The answer of the model."

  /// The notices of the context window in `updates`, in order.
  private static func windowNotices(in updates: [SessionUpdate]) -> [Notice] {
    updates.compactMap { update in
      guard case .notice(let notice) = update,
        case .string(ContextFit.noticeKind)? = jsonObject(of: notice.meta)?["kind"]
      else { return nil }
      return notice
    }
  }

  /// A new session whose agent leaves no room to compact sends the notice one time, after the
  /// response of `session/new`. A second prompt sends no second notice.
  @Test func aSessionThatCannotCompactTellsThePersonOnce() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.answer), .endPass], label: Self.label,
      userConfigYAML: Self.noRoomConfig)
    let fit = try #require(await fixture.harness.agent.contextFit(of: fixture.sessionId))

    try await ScriptedPromptFixture.runPrompt(on: fixture, text: "The first prompt.")
    let collected = try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: "The second prompt.", count: 2
    ).updates
    let updates = collected.map(\.update)
    await fixture.close()

    #expect(fit.leavesNoRoomToCompact)
    #expect(fit.windowTokens == StubMetadata.window)
    let notices = Self.windowNotices(in: updates)
    #expect(notices.count == 1)
    #expect(notices.first == fit.notice)
    #expect(notices.first?.severity == .warning)
    #expect(notices.first?.description?.contains(ContextFit.text(of: fit.fixedTokens)) == true)
    #expect(notices.first?.description?.contains("131,072") == true)
    #expect(notices.first?.description?.contains(ContextFit.advice) == true)
    // The notice refuses nothing: both prompts got their answer.
    #expect(ScriptedPromptFixture.agentText(in: collected) == Self.answer + Self.answer)
  }

  /// A session whose window holds its agent sends no notice.
  @Test func aSessionThatFitsSendsNoNotice() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.answer), .endPass], label: Self.label)
    let fit = try #require(await fixture.harness.agent.contextFit(of: fixture.sessionId))

    // The notice goes out after the response of `session/new`, so the idle of a later prompt
    // comes after it on the wire.
    let updates = try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: "The first prompt."
    ).updates.map(\.update)
    let history = try #require(await fixture.harness.agent.sessions[fixture.sessionId]).history
    await fixture.close()

    #expect(!fit.needsAChange)
    #expect(fit.usesDefaultAgent)
    #expect(Self.windowNotices(in: updates).isEmpty)
    #expect(Self.windowNotices(in: history.replayedTranscriptUpdates).isEmpty)
  }

  /// The history of the session keeps the notice, so a resume replays it one time and measures
  /// nothing again.
  @Test func aResumeReplaysTheNoticeOnce() async throws {
    let first = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.answer), .endPass], label: Self.label,
      userConfigYAML: Self.noRoomConfig)
    let notice = try #require(await first.harness.agent.contextFit(of: first.sessionId)?.notice)
    try await ScriptedPromptFixture.runPrompt(on: first, text: "The first prompt.")

    let replayed = try await first.closeAndResume(
      makeSecond: {
        try await ScriptedPromptFixture.make(
          script: [.textDelta(Self.answer), .endPass], label: "\(Self.label)-resumed",
          workingDirectory: $0, userConfigYAML: Self.noRoomConfig)
      },
      read: { second, countBefore in
        Array(await second.collector.updates.dropFirst(countBefore)).map(\.update)
      })

    #expect(Self.windowNotices(in: replayed) == [notice])
  }

  /// The dead end: a tool result crosses the trigger, and the compaction has no room for a
  /// summary. The failed entry of the compaction states the window, what the agent needs and what
  /// to change, and no negative token count. The answer goes on.
  @Test func theDeadEndOfACompactionStatesTheNumbers() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [
        try ScriptedPromptFixture.makeRunCodeCall(code: "return \"ok\";"),
        .textDelta(Self.answer), .endPass,
      ],
      label: Self.label, userConfigYAML: Self.deadEndConfig)
    let fit = try #require(await fixture.harness.agent.contextFit(of: fixture.sessionId))

    let collected = try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: "Do one tool call."
    ).updates
    let updates = collected.map(\.update)
    await fixture.close()

    let failed = updates.compactMap { update -> String? in
      guard case .compactionUpdate(let compaction) = update, compaction.status == .failed else {
        return nil
      }
      return patchValue(compaction.error)
    }
    let error = try #require(failed.first)
    #expect(error.hasPrefix("The session was not compacted. \(fit.numbersText) \(fit.noRoomText)"))
    #expect(error.contains(ContextFit.advice))
    #expect(!error.contains("-"))
    #expect(ScriptedPromptFixture.agentText(in: collected).contains(Self.answer))
  }
}
