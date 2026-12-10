import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The cold resume of a root session registers the restored session of each nested run as a
/// session nested in its caller (``RoutedACPAgent/registerRestoredSession(_:under:)``). When the
/// caller is not in the table, the agent refuses the session, and the resume closes it: the
/// session keeps no watch on the one folder watcher of the process (card ^y022hpv).
@Suite(.closesHarnesses) struct SessionResumeNestedRefusalTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionResumeNestedRefusalTests"

  /// A restored run whose caller is unknown does not register.
  @Test func aRestoredRunWithAnUnknownCallerDoesNotRegister() async throws {
    let restored = try await Self.restoreUnderAnUnknownCaller()

    #expect(!restored.isRegistered)
    await restored.fixture.close()
  }

  /// The resume closes the refused session of the restored run: the session directory holds no
  /// live session with its id, so its inbox watch ends.
  @Test func theResumeClosesTheRefusedSession() async throws {
    let restored = try await Self.restoreUnderAnUnknownCaller()

    #expect(restored.fixture.harness.agent.sessionDirectory.session(id: restored.runId) == nil)
    await restored.fixture.close()
  }

  /// The refused session of the restored run keeps no watched folder: its inbox is not watched.
  @Test func theRefusedRestoredSessionKeepsNoWatchedInbox() async throws {
    let restored = try await Self.restoreUnderAnUnknownCaller()

    let kept = HarnessRegistry.watchedFolders(under: [restored.recordingDirectory])
    #expect(kept.isEmpty, "\(HarnessRegistry.describe(kept))")
    await restored.fixture.close()
  }

  // MARK: - Helpers

  /// The restored session of a run whose caller is unknown.
  struct RestoredRun {
    /// The wired agent with its root session.
    let fixture: ScriptedPromptFixture

    /// Whether the agent registered the session.
    let isRegistered: Bool

    /// The Router id of the session of the run.
    let runId: ULID

    /// The recording folder of the session of the run, which holds its inbox.
    let recordingDirectory: URL
  }

  /// Registers a session of a run below the root session, with a caller that no session of the
  /// table has.
  ///
  /// - Returns: The run.
  /// - Throws: Whatever the fixture throws.
  private static func restoreUnderAnUnknownCaller() async throws -> RestoredRun {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: label)
    let agent = fixture.harness.agent
    let parentSession = try #require(await agent.sessions[fixture.sessionId]?.session)
    let run = SessionSetupNestedTests.makeNestedRouterSession(below: parentSession)
    let unknownCaller = SessionId(rawValue: ULID().ulidString)

    let isRegistered = await agent.registerRestoredSession(run, under: unknownCaller)

    return RestoredRun(
      fixture: fixture, isRegistered: isRegistered, runId: run.id, recordingDirectory: run.recordingDirectory)
  }
}
