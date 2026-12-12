import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Testing

@testable import FoundationModelsACPAgent

/// The GraphQL schemas of the agent itself are built one time for the process (card ^68jh0c1).
/// The GraphQL library never frees a schema that it builds, so a weak reference cannot prove
/// that a schema is freed. The test counts the builds instead (``OwnSchemaBuilds``).
@Suite(.closesHarnesses) struct OwnSchemaBuildTests {
  /// The number of sessions that the test opens and closes after the first one.
  private static let extraSessionCount = 5

  /// The agent has built its schemas and its name hints when its first session exists. Then more
  /// sessions open and close, and no build runs again.
  @Test
  func openingAndClosingSessionsBuildsNoSchemaAgain() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "OwnSchemaBuildTests")
    defer { await fixture.close() }
    let before = OwnSchemaBuilds.snapshot

    for _ in 0..<Self.extraSessionCount {
      let opened = try await fixture.harness.connection.newSession(
        AgentClientHarness.makeNewSessionRequest(cwd: fixture.cwd))
      _ = try await fixture.harness.connection.closeSession(
        CloseSessionRequest(sessionId: opened.sessionId))
    }

    #expect(OwnSchemaBuilds.snapshot == before)
  }

  /// The two Graphiti schemas of the agent are each built one time, however many agents the
  /// process has. A count of one proves that the agent built them, and not one more time.
  @Test
  func eachGraphitiSchemaOfTheAgentIsBuiltOnce() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "OwnSchemaBuildTests-once")
    defer { await fixture.close() }

    let counts = OwnSchemaBuilds.snapshot

    #expect(counts[OwnSchemaBuilds.modelsSchema] == 1)
    #expect(counts[OwnSchemaBuilds.settingsSchema] == 1)
  }
}
