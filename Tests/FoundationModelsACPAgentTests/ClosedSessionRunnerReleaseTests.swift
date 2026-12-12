import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import Testing

@testable import FoundationModelsACPAgent

/// A closed root session keeps no agent runner (card ^hqr34pp). The runner keeps each run that it
/// started, so a runner that stays in memory keeps its runs too.
@Suite(.closesHarnesses) struct ClosedSessionRunnerReleaseTests {
  /// A weak reference to a runner.
  private struct WeakRunner {
    weak var runner: AgentRunner?
  }

  /// After `session/close`, nothing keeps the runner of the session: not the session table, not
  /// the hooks of the host, not the announcer.
  @Test
  func theRunnerOfAClosedSessionIsFreed() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let cwd = try makeResolvedDirectory(label: "ClosedSessionRunnerReleaseTests")
    let sessionId = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: cwd)
    ).sessionId
    let weak = await Self.weakRunner(of: sessionId, in: agent)
    try #require(weak.runner != nil)

    _ = try await harness.connection.closeSession(CloseSessionRequest(sessionId: sessionId))

    #expect(weak.runner == nil)
  }

  /// Reads the runner of a session without keeping it.
  private static func weakRunner(of sessionId: SessionId, in agent: RoutedACPAgent) async
    -> WeakRunner
  {
    WeakRunner(runner: await agent.sessions[sessionId]?.surface.agents?.runner)
  }
}
