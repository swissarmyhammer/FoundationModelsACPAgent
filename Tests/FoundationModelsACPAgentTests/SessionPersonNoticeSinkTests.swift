import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing
import FoundationModelsRouter

@testable import FoundationModelsACPAgent

/// The person notices of a session (card ^59ggexs; D78 (c)): a model's change of an item shows
/// to the person as a notice in the session, and the history keeps it.
@Suite(.closesHarnesses) struct SessionPersonNoticeSinkTests {
  /// The notice of the tests: a model turned off a rule.
  private static let notice = PersonNotice(
    noun: "rule", itemID: "rule-1", itemName: "Review", kind: .turnedOff)

  /// The notice of the tests that is a fault: the record of a call could not be saved.
  private static let notSavedNotice = PersonNotice(
    text: "The result of the call couldn\u{2019}t be saved.", noun: "call", itemID: "call-1",
    kind: .notSaved)

  /// The session notice has the text of the person notice as its title, and the noun, the item
  /// and the change in `_meta`.
  @Test func theSessionNoticeHoldsTheTextAndTheItem() {
    let shown = SessionPersonNoticeSink.sessionNotice(of: Self.notice)

    #expect(shown.title == Self.notice.text)
    #expect(
      shown.meta
        == .object([
          "kind": .string(SessionPersonNoticeSink.kind), "noun": .string("rule"),
          "itemID": .string("rule-1"), "change": .string("turnedOff"),
        ]))
  }

  /// A notice that the app could not save a result is a fault for the person, not a change that
  /// the model made (card ^59ggexs): the session shows it as a warning.
  @Test func aNotSavedNoticeShowsAsAWarning() {
    let shown = SessionPersonNoticeSink.sessionNotice(of: Self.notSavedNotice)

    #expect(shown.severity == .warning)
  }

  /// The `_meta` of a fault names it as a fault, so no client counts it as a model change.
  @Test func aNotSavedNoticeIsNotAPersonNoticeOfAModelChange() {
    let shown = SessionPersonNoticeSink.sessionNotice(of: Self.notSavedNotice)

    #expect(
      shown.meta
        == .object([
          "kind": .string(SessionPersonNoticeSink.faultKind), "noun": .string("call"),
          "itemID": .string("call-1"), "change": .string("notSaved"),
        ]))
  }

  /// A fault goes out live and is not kept as a model change in the history of the session.
  @Test func theHistoryDoesNotKeepANotSavedNoticeAsAModelChange() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [], label: "SessionPersonNoticeSinkTests-not-saved")
    let agent = fixture.harness.agent
    let root = try #require(ULID(ulidString: fixture.sessionId.rawValue))

    await agent.showPersonNotice(Self.notSavedNotice, inSession: root)
    let updates = await agent.sessions[fixture.sessionId]?.history.replayedTranscriptUpdates ?? []
    await fixture.close()

    #expect(updates.isEmpty)
  }

  /// A notice that the agent shows in a root session goes into the history of the session, so a
  /// resume shows it again.
  @Test func theHistoryOfTheSessionKeepsTheNotice() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [], label: "SessionPersonNoticeSinkTests-history")
    let agent = fixture.harness.agent
    let root = try #require(ULID(ulidString: fixture.sessionId.rawValue))

    await agent.showPersonNotice(Self.notice, inSession: root)
    let updates = await agent.sessions[fixture.sessionId]?.history.replayedTranscriptUpdates ?? []
    await fixture.close()

    #expect(
      updates.compactMap { update -> String? in
        guard case .notice(let notice) = update else { return nil }
        return notice.title
      } == [Self.notice.text])
  }
}
