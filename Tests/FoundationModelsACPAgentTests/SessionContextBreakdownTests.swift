import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The agent measures the parts of the context of a session (Testudo D228)
/// with the transcript of its Router session, the token counter of its slot
/// and the agent sections of its assembled instructions.
@Suite(.closesHarnesses) struct SessionContextBreakdownTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionContextBreakdownTests"

  /// The text of the project `AGENTS.md` of the session.
  private static let agentsText = "PROJECT-AGENTS-TEXT"

  /// The scripted model of the stub profile counts one token for each
  /// character.
  private static let counter = CharacterCountTokenCounter()

  /// Opens a session whose working directory is a repository root with an
  /// `AGENTS.md`.
  ///
  /// - Returns: The fixture.
  /// - Throws: What the fixture or the file write throws.
  private static func makeFixtureWithAgentsDocument() async throws -> ScriptedPromptFixture {
    let workingDirectory = makeResolvedDirectory(label: "\(label)-repo")
    try FileManager.default.createDirectory(
      at: workingDirectory.appendingPathComponent(".git", isDirectory: true),
      withIntermediateDirectories: true)
    try TestFileFixture.write(
      agentsText, named: InstructionsAssembler.agentsFileName, in: workingDirectory)
    return try await ScriptedPromptFixture.make(
      script: [.endPass], label: label, workingDirectory: workingDirectory)
  }

  /// The breakdown counts the transcript of the Router session of the
  /// session with the counter of its slot.
  @Test func theBreakdownCountsTheTranscriptOfTheSession() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: Self.label)
    let agent = fixture.harness.agent
    let session = try #require(await agent.sessions[fixture.sessionId]?.session)

    let breakdown = try #require(await agent.contextBreakdown(of: fixture.sessionId))

    #expect(breakdown.transcriptTokens == (try Self.counter.count(await session.transcript)))
    await fixture.close()
  }

  /// The entry of a session holds the project `AGENTS.md` as an agent
  /// section.
  @Test func theEntryHoldsTheAgentsDocumentAsAnAgentSection() async throws {
    let fixture = try await Self.makeFixtureWithAgentsDocument()

    let entry = try #require(await fixture.harness.agent.sessions[fixture.sessionId])

    #expect(entry.agentInstructionSections.contains { $0.contains(Self.agentsText) })
    await fixture.close()
  }

  /// The agent instructions part counts the agent sections of the session.
  @Test func theAgentInstructionsPartCountsTheAgentSections() async throws {
    let fixture = try await Self.makeFixtureWithAgentsDocument()
    let agent = fixture.harness.agent
    let entry = try #require(await agent.sessions[fixture.sessionId])

    let breakdown = try #require(await agent.contextBreakdown(of: fixture.sessionId))

    let sectionTokens = entry.agentInstructionSections.map(Self.counter.count).reduce(0, +)
    #expect(breakdown.agentInstructions == sectionTokens)
    await fixture.close()
  }

  /// A nested session does not take the agent sections of its parent: the
  /// assembler did not make its instructions.
  @Test func aNestedSessionHasNoAgentSection() async throws {
    let fixture = try await Self.makeFixtureWithAgentsDocument()
    let agent = fixture.harness.agent

    let childId = try await SessionSetupNestedTests.openNestedSession(
      in: fixture, below: fixture.sessionId)

    #expect(await agent.sessions[childId]?.agentInstructionSections == [])
    await fixture.close()
  }

  /// A session that is not in the table has no breakdown.
  @Test func anUnknownSessionHasNoBreakdown() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: Self.label)

    let breakdown = await fixture.harness.agent.contextBreakdown(
      of: SessionId(rawValue: ULID.generate().description))

    #expect(breakdown == nil)
    await fixture.close()
  }
}
