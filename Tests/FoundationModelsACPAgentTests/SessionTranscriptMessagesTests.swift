import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// The messages of a transcript for `read session` (^rsq4fbr): the number and the entry id of a
/// message are the number and the entry id of the search hit of the same message.
@Suite(.closesHarnesses) struct SessionTranscriptMessagesTests {
  /// The script of each turn: a thought and an agent message.
  private static let script: [ScriptedPassStep] = [
    .reasoning("I think about it."),
    .textDelta("The answer is here."),
    .endPass,
  ]

  /// Runs two turns and checks the messages of the session in `agent`.
  private static func expectMessages(
    of session: SessionId, in agent: RoutedACPAgent, equalTo chunks: [SessionSearchChunk]
  ) async throws {
    let source = AgentTranscriptMessageSource(agent: agent)
    let messages = try await source.messages(of: try session.ulid())

    #expect(messages.map(\.number) == chunks.map(\.number))
    #expect(messages.map(\.entryID) == chunks.map { $0.id.searchHitID })
    #expect(messages.map(\.text) == chunks.map(\.text))
    #expect(messages.map(\.number) == messages.map(\.number).sorted())
    #expect(Set(messages.map(\.number)).count == messages.count)
  }

  /// A session in the table gives all messages, the thoughts too, with the numbers of its search
  /// chunks.
  @Test func anOpenSessionGivesItsMessagesWithTheNumbersOfItsChunks() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.script, label: "SessionTranscriptMessagesTests-open")
    for (index, prompt) in ["First.", "Second."].enumerated() {
      try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt, count: index + 1)
    }
    let agent = fixture.harness.agent
    let chunks = try #require(await agent.sessions[fixture.sessionId]).history.searchChunks
    let messages = try await AgentTranscriptMessageSource(agent: agent)
      .messages(of: try fixture.sessionId.ulid())
    try await Self.expectMessages(of: fixture.sessionId, in: agent, equalTo: chunks)
    await fixture.close()

    #expect(messages.map(\.kind).contains(.thought))
    #expect(messages.map(\.kind).contains(.user))
    #expect(messages.map(\.kind).contains(.agent))
    #expect(messages.first?.kind == .user)
  }

  /// A closed session, read by another agent from the recording, gives the same messages as it
  /// gave when it was open.
  @Test func aClosedSessionGivesTheSameMessagesFromItsRecording() async throws {
    let first = try await ScriptedPromptFixture.make(
      script: Self.script, label: "SessionTranscriptMessagesTests-closed")
    try await ScriptedPromptFixture.runPrompt(on: first, text: "First.", count: 1)
    let open = try await AgentTranscriptMessageSource(agent: first.harness.agent)
      .messages(of: try first.sessionId.ulid())
    await first.close()
    let second = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "SessionTranscriptMessagesTests-closed-second",
      workingDirectory: first.cwd)
    let closed = try await AgentTranscriptMessageSource(agent: second.harness.agent)
      .messages(of: try first.sessionId.ulid())
    await second.close()

    #expect(!open.isEmpty)
    #expect(closed.map(\.number) == open.map(\.number))
    #expect(closed.map(\.entryID) == open.map(\.entryID))
    #expect(closed.map(\.text) == open.map(\.text))
  }

  /// A session that this server does not know throws, and the source gives no message of an
  /// external session (the agent cannot count them).
  @Test func anUnknownSessionThrowsAndAnExternalSessionGivesNil() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "SessionTranscriptMessagesTests-unknown")
    let source = AgentTranscriptMessageSource(agent: fixture.harness.agent)
    let external = try await source.messages(
      ofExternal: ExternalSessionID(source: "claude-code", sourceID: "abc"))
    var thrown: (any Error)?
    do {
      _ = try await source.messages(of: ULID())
    } catch {
      thrown = error
    }
    await fixture.close()

    #expect(external == nil)
    #expect(thrown as? SessionTranscriptExportError == .noHistory)
  }
}
