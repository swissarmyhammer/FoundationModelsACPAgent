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
