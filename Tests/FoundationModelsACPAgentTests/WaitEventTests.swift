import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The product events that a test waits on in place of a poll: the keep of a send in a session
/// gate, the change of a retained history, and the registration of a session. Each test reads the
/// first event of its stream. A stream that ends with no event fails the test, and does not hang
/// it.
@Suite(.closesHarnesses) struct WaitEventTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "WaitEventTests"

  /// The text of the update of each test.
  private static let text = "WAIT-EVENT-TEXT"

  /// The number of sends that wait in the gate after the first keep.
  private static let sendsAfterTheFirstKeep = 1

  /// An update of the agent with ``text``.
  private static var update: SessionUpdate {
    .agentMessageChunk(
      ContentChunk(
        content: .text(TextContent(text: text)), messageId: ACPEventTranslator.makeMessageId()))
  }

  /// A closed gate gives an event when it keeps a send.
  @Test func aClosedGateGivesAnEventWhenItKeepsASend() async {
    let gate = SessionAnnouncementGate(isOpen: false)
    let keeps = gate.keptSends()
    let submit = Task { await gate.submit {} }

    let keep = await keeps.first { _ in true }

    #expect(keep?.pendingCount == Self.sendsAfterTheFirstKeep)
    await gate.open()
    await submit.value
  }

  /// A retained history gives an event when it records an update.
  @Test func aRetainedHistoryGivesAnEventWhenItRecordsAnUpdate() async {
    let history = RetainedHistory()
    let changes = history.changes()

    history.apply(Self.update)
    let change = await changes.first { _ in true }

    #expect(change != nil)
  }

  /// The agent gives the id of a new session when it registers the session.
  @Test func theAgentGivesTheIdOfANewSessionWhenItRegistersIt() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: Self.label)
    let registrations = fixture.harness.agent.registrations()

    let session = try await fixture.harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: Self.label))
    ).sessionId
    let registered = await registrations.first { _ in true }

    #expect(registered == session)
    await fixture.close()
  }
}
