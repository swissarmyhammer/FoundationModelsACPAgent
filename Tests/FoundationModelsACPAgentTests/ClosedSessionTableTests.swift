import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// A closed root session leaves no entry in the session table of the agent (card ^1xa46ze).
///
/// The table kept the entry of each closed root session for the life of the agent, so an app that
/// runs for days grew it by one entry for each session that closed and was never resumed. The
/// teardown now removes the entry at its end, after it wrote the history. The answers that read
/// the closed entry come from the session store: a second close, a config option, a prompt, and
/// a resume of the same id.
@Suite(.closesHarnesses) struct ClosedSessionTableTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ClosedSessionTableTests"

  /// The number of sessions that the growth test opens and closes.
  private static let sessionCount = 3

  /// A config option of the model slot, with a value that any session accepts.
  private static let optionId = ConfigOptions.modelOptionId

  // MARK: - The table

  /// N open and close of root sessions leave the table as it was at the start.
  @Test
  func theTableHasNoEntryAfterEachSessionClosed() async throws {
    let (agent, folder) = try await Self.makeAgent(named: "growth")
    let start = await agent.sessions.count

    for _ in 0..<Self.sessionCount {
      let opened = try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
      _ = try await agent.closeSession(CloseSessionRequest(sessionId: opened.sessionId))
    }

    #expect(await agent.sessions.count == start)
  }

  // MARK: - The answers that read the closed session

  /// A second close of a closed session answers `{}`.
  @Test
  func aSecondCloseOfAClosedSessionAnswersTheEmptyResponse() async throws {
    let (agent, folder) = try await Self.makeAgent(named: "second-close")
    let opened = try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
    _ = try await agent.closeSession(CloseSessionRequest(sessionId: opened.sessionId))

    let response = try await agent.closeSession(CloseSessionRequest(sessionId: opened.sessionId))

    #expect(response == CloseSessionResponse())
  }

  /// The close of an id that no session has still gives the unknown-session error.
  @Test
  func aCloseOfAnIdWithNoSessionGivesTheUnknownSessionError() async throws {
    let (agent, _) = try await Self.makeAgent(named: "unknown-close")
    let unknown = SessionId(rawValue: ULID().ulidString)

    await #expect(throws: RequestError.unknownSession(id: unknown)) {
      try await agent.closeSession(CloseSessionRequest(sessionId: unknown))
    }
  }

  /// A config option on a closed session gives the closed-session error, not the unknown-session
  /// error.
  @Test
  func aConfigOptionOfAClosedSessionGivesTheClosedSessionError() async throws {
    let (agent, folder) = try await Self.makeAgent(named: "config")
    let opened = try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
    _ = try await agent.closeSession(CloseSessionRequest(sessionId: opened.sessionId))

    await #expect(throws: RequestError.closedSession(id: opened.sessionId)) {
      try await agent.setSessionConfigOption(
        SetSessionConfigOptionRequest(
          configId: Self.optionId, sessionId: opened.sessionId, value: .id(SessionConfigValueId(rawValue: ModelSlot.standard.rawValue))))
    }
  }

  /// A prompt on a closed session gives the closed-session error, with the hint to resume.
  @Test
  func aPromptOfAClosedSessionGivesTheClosedSessionError() async throws {
    let (agent, folder) = try await Self.makeAgent(named: "prompt")
    let opened = try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
    _ = try await agent.closeSession(CloseSessionRequest(sessionId: opened.sessionId))

    await #expect(throws: RequestError.closedSession(id: opened.sessionId)) {
      try await agent.prompt(
        AgentClientHarness.makePromptRequest(sessionId: opened.sessionId, text: "hello"))
    }
  }

  /// A resume of a closed id loads the session from the store: the table holds an open entry
  /// again.
  @Test
  func aResumeOfAClosedSessionLoadsItFromTheStore() async throws {
    let (agent, folder) = try await Self.makeAgent(named: "resume")
    let opened = try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
    _ = try await agent.closeSession(CloseSessionRequest(sessionId: opened.sessionId))

    _ = try await agent.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: folder.path), sessionId: opened.sessionId))

    #expect(await agent.sessions[opened.sessionId]?.isClosed == false)
  }

  // MARK: - Helpers

  /// Makes an initialized agent and a folder for its sessions.
  ///
  /// - Parameter name: The label of the test, for the folders.
  /// - Returns: The agent and the folder.
  /// - Throws: Whatever the construction throws.
  private static func makeAgent(named name: String) async throws -> (RoutedACPAgent, URL) {
    let agent = try await AgentClientHarness.makeInitializedAgent(label: "\(label)-\(name)")
    return (agent, makeResolvedDirectory(label: "\(label)-\(name)-repo"))
  }
}
