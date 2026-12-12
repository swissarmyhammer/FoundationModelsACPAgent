import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The links of the agent runs record a completed call for a caller that is not live (card
/// ^6sxfxve). A restored run whose caller session is not live cannot claim its call, so the
/// runner records the completed call in the journal of the caller through
/// ``AgentRunHost/callRecording``. The next start then reads the call as completed and does not
/// run the work again.
///
/// The first agent records a chain of three sessions and ends with the orderly shutdown, so the
/// `agents` call of the root stays open in its journal. A second agent holds the same recording
/// root and does not resume the root, so the root is not live there.
@Suite(.closesHarnesses) struct CallRecordingTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "CallRecordingTests"

  /// The text of the result that the test records.
  private static let resultText = "the result of the restored run"

  /// The second agent over the working directory of `recording`.
  ///
  /// - Parameter recording: The chain that the first agent recorded.
  /// - Returns: The second agent.
  /// - Throws: Whatever the fixture throws.
  private static func secondAgent(
    for recording: ResumeNestedSessionsTests.Recording
  ) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(label)-second", workingDirectory: recording.cwd)
  }

  /// The key of the open `agents` call in the journal of the root of `recording`.
  ///
  /// - Parameters:
  ///   - recording: The chain that the first agent recorded.
  ///   - directory: The session directory of the second agent.
  /// - Returns: The key of the one call that is an orphan.
  /// - Throws: An issue when the journal holds no such call, or the read error.
  private static func openCall(
    of recording: ResumeNestedSessionsTests.Recording, in directory: RouterSessionDirectory
  ) async throws -> RunKey {
    let root = try #require(ULID(ulidString: recording.root.rawValue))
    let statuses = try await directory.runStatuses(of: root)
    return try #require(statuses.first { $0.value == .orphaned }?.key)
  }

  /// The links record the completed call of a caller that is not live.
  @Test
  func theLinksRecordTheCompletedCallOfACallerThatIsNotLive() async throws {
    let recording = try await ResumeNestedSessionsTests.recordShutDownChain()
    let fixture = try await Self.secondAgent(for: recording)
    let agent = fixture.harness.agent
    let root = try #require(ULID(ulidString: recording.root.rawValue))
    let key = try await Self.openCall(of: recording, in: agent.sessionDirectory)

    let host = agent.makeAgentRunHost(recordingRoot: recording.cwd)
    try await host.callRecording(root, key, .succeeded, Self.resultText)

    let statuses = try await agent.sessionDirectory.runStatuses(of: root)
    #expect(statuses[key] == RunStatus.completed(.succeeded))
    await fixture.close()
  }

  /// The next start does not restore the run whose call the links recorded.
  @Test
  func aSecondStartDoesNotRestoreTheRecordedRun() async throws {
    let recording = try await ResumeNestedSessionsTests.recordShutDownChain()
    let fixture = try await Self.secondAgent(for: recording)
    let agent = fixture.harness.agent
    let root = try #require(ULID(ulidString: recording.root.rawValue))
    let key = try await Self.openCall(of: recording, in: agent.sessionDirectory)
    let host = agent.makeAgentRunHost(recordingRoot: recording.cwd)
    try await host.callRecording(root, key, .succeeded, Self.resultText)

    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: recording.cwd.path), sessionId: recording.root))

    let restored = await agent.sessions[recording.root]?.nestedRestore?.restored ?? []
    #expect(!restored.contains { $0.id.description == recording.child.rawValue })
    await fixture.close()
  }

  /// A write that fails throws to the runner, which gives the person the notice. A live caller
  /// refuses the record, so the links give that error on.
  @Test
  func aLiveCallerRefusesTheRecord() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: "\(Self.label)-live")
    let agent = fixture.harness.agent
    let live = try #require(ULID(ulidString: fixture.sessionId.rawValue))
    let host = agent.makeAgentRunHost(recordingRoot: fixture.cwd)

    await #expect(throws: (any Error).self) {
      try await host.callRecording(
        live, RunKey(tool: "agents", correlationID: "none"), .succeeded, Self.resultText)
    }
    await fixture.close()
  }
}
