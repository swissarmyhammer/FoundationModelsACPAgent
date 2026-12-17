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

  /// The updates that a resume replayed for the session `sessionId`, in order.
  ///
  /// The second fixture of a resume opens a session of its own before it resumes, and that
  /// session can get a notice of its own. The agent sends that notice after the response of
  /// `session/new`, so it can come after the count that the resume helper takes. An update of
  /// that session is not a part of the replay: the session id tells the two apart, in each
  /// order of arrival.
  ///
  /// - Parameters:
  ///   - sessionId: The resumed session.
  ///   - second: The fixture of the agent that resumed it.
  ///   - countBefore: The count of updates of the collector before the resume.
  /// - Returns: The replayed updates.
  private static func replayedUpdates(
    of sessionId: SessionId, in second: ScriptedPromptFixture, after countBefore: Int
  ) async -> [SessionUpdate] {
    await second.collector.updates.dropFirst(countBefore)
      .filter { $0.sessionId == sessionId }.map(\.update)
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
        await Self.replayedUpdates(of: first.sessionId, in: second, after: countBefore)
      })

    #expect(Self.windowNotices(in: replayed) == [notice])
  }

  /// A resume onto a window that is too small now, of a session whose history has no notice, adds
  /// the notice one time: the replay ends with it. The first agent has the default settings, so
  /// its session fits. The second agent has a target under the instructions.
  @Test func aResumeOntoATooSmallWindowAddsTheNotice() async throws {
    let first = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.answer), .endPass], label: Self.label)
    try #require(await first.harness.agent.contextFit(of: first.sessionId)?.notice == nil)
    try await ScriptedPromptFixture.runPrompt(on: first, text: "The first prompt.")

    let (replayed, fit) = try await first.closeAndResume(
      makeSecond: {
        try await ScriptedPromptFixture.make(
          script: [.textDelta(Self.answer), .endPass], label: "\(Self.label)-smaller",
          workingDirectory: $0, userConfigYAML: Self.noRoomConfig)
      },
      read: { second, countBefore in
        (
          await Self.replayedUpdates(of: first.sessionId, in: second, after: countBefore),
          await second.harness.agent.contextFit(of: first.sessionId)
        )
      })

    let notice = try #require(fit?.notice)
    #expect(Self.windowNotices(in: replayed) == [notice])
  }

  /// The flash model of ``twoModelConfiguration``: another model than the standard model of the
  /// stub profile.
  private static let flashModel: ModelRef = "mlx-community/Qwen3-1.7B-4bit"

  /// A configuration whose profile has two models: the standard model of the stub profile, and
  /// ``flashModel`` in the flash slot. The stub profile itself has one model in both slots.
  private static var twoModelConfiguration: AgentConfiguration {
    var configuration = AgentConfiguration()
    configuration.profile = ProfileConfiguration(
      definition: ProfileDefinition(
        name: StubProfileConfiguration.definition.name,
        standard: [StubProfileConfiguration.standardModel], flash: [flashModel]))
    return configuration
  }

  /// A model slot switch moves the session to another model. When the window of that model is
  /// too small for the agent, the person learns it at the switch, one time for that model. A
  /// prompt on the same model sends no second notice, and a switch back says it for that model
  /// again, because the person chose it again.
  @Test func aModelSlotSwitchToATooSmallWindowTellsThePersonOnce() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(script: [.textDelta(Self.answer), .endPass]),
      configuration: Self.twoModelConfiguration, label: Self.label,
      userConfigYAML: Self.noRoomConfig)
    let agent = fixture.harness.agent
    let standard = try #require(await agent.contextFit(of: fixture.sessionId))

    try await fixture.switchModelSlot(to: .flash)
    let flash = try #require(await agent.contextFit(of: fixture.sessionId))
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: "A prompt on the flash model.")
    try await fixture.switchModelSlot(to: .standard)
    let updates = try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: "A prompt on the standard model.", count: 2
    ).updates.map(\.update)
    await fixture.close()

    #expect(standard.model != flash.model)
    // The agent needs the same on each model: the switch keeps the instructions and the tools.
    #expect(flash.fixedTokens == standard.fixedTokens)
    let expected = [standard.notice, flash.notice, standard.notice].compactMap { $0 }
    #expect(expected.count == 3, "standard \(standard), flash \(flash)")
    #expect(Self.windowNotices(in: updates) == expected)
  }

  /// A model slot switch that keeps the model, as in a profile with one model in both slots,
  /// sends no second notice: the person already knows it for this model.
  @Test func aModelSlotSwitchThatKeepsTheModelSendsNoSecondNotice() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.answer), .endPass], label: Self.label,
      userConfigYAML: Self.noRoomConfig)
    let agent = fixture.harness.agent
    let standard = try #require(await agent.contextFit(of: fixture.sessionId))

    try await fixture.switchModelSlot(to: .flash)
    let flash = try #require(await agent.contextFit(of: fixture.sessionId))
    let updates = try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: "A prompt on the flash slot."
    ).updates.map(\.update)
    await fixture.close()

    #expect(flash == standard)
    #expect(Self.windowNotices(in: updates) == [standard.notice].compactMap { $0 })
    #expect(standard.notice != nil)
  }

  /// A model slot switch to a model whose window holds the agent sends no notice.
  @Test func aModelSlotSwitchToAWindowThatFitsSendsNoNotice() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.answer), .endPass], label: Self.label)

    try await fixture.switchModelSlot(to: .flash)
    let flash = try #require(await fixture.harness.agent.contextFit(of: fixture.sessionId))
    let updates = try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: "A prompt on the flash model."
    ).updates.map(\.update)
    await fixture.close()

    #expect(!flash.needsAChange)
    #expect(Self.windowNotices(in: updates).isEmpty)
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
