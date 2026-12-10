import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import Testing

@testable import FoundationModelsACPAgent

/// Each session starts one agent registry, and its close stops it (card
/// ^bzk6xe7).
///
/// A watching agent registry follows the `changes(under:)` stream of its
/// conflict source. The default source, `FileVersionConflictSource`, adds one
/// `NSFileCoordinator` file presenter for each watched root of the registry,
/// and each coordinated read of the process takes more time for each
/// presenter. So a registry that a session leaves behind is a presenter that
/// stays for the life of the process. The conflict source of each test
/// counts the live streams.
@Suite(.closesHarnesses) struct SessionAgentRegistryLifetimeTests {
  /// The prefix of the directory labels of this suite.
  private static let label = "SessionAgentRegistryLifetimeTests"

  /// The count of sessions that each test opens in one folder.
  private static let sessionCount = 3

  /// Each open session follows one stream, and the close of each session
  /// ends its stream: the count goes back to the count before the first
  /// open.
  @Test func eachSessionFollowsOneStreamUntilItsClose() async throws {
    let source = ProbingConflictVersionSource()
    let agent = try await AgentClientHarness.makeInitializedAgent(
      label: Self.label, agentConflictVersions: source)
    let workingDirectory = makeResolvedDirectory(label: "\(Self.label)-folder")
    let before = source.liveChangeStreams.value

    var sessions: [SessionId] = []
    for _ in 0..<Self.sessionCount {
      let response = try await agent.newSession(
        AgentClientHarness.makeNewSessionRequest(cwd: workingDirectory))
      sessions.append(response.sessionId)
    }
    let open = source.liveChangeStreams.value
    for session in sessions {
      _ = try await agent.closeSession(CloseSessionRequest(sessionId: session))
    }
    _ = try await source.endedChangeStreams.wait(for: "the end of each stream of a session") {
      $0 >= Self.sessionCount
    }

    #expect(open - before == Self.sessionCount)
    #expect(source.liveChangeStreams.value == before)
  }

  /// The agent registry of the scheduler of the process follows the conflict
  /// source of the agent, and not a source of its own that adds a file
  /// presenter.
  @Test func theSchedulerFollowsTheConflictSourceOfTheAgent() async throws {
    let source = ProbingConflictVersionSource()

    _ = try await AgentClientHarness.makeInitializedAgent(
      label: Self.label, agentConflictVersions: source)

    #expect(source.liveChangeStreams.value == 1)
  }
}
