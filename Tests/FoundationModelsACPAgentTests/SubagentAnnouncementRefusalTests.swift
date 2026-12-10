import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The first delivery of an agent run registers the session of the run as a session nested in
/// its parent (``RoutedACPAgent/deliverSubagentReport(_:replacing:link:root:source:)``). When the
/// parent closes after the check of the parent and before the registration, the agent refuses
/// the session, and the delivery closes it: the session keeps no watch on the one folder watcher
/// of the process (card ^y022hpv).
@Suite(.closesHarnesses) struct SubagentAnnouncementRefusalTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SubagentAnnouncementRefusalTests"

  /// A parent that closes at the gate before the registration refuses the session of the run:
  /// the table has no entry for it.
  @Test func aParentThatClosesBeforeTheRegistrationRefusesTheSession() async throws {
    let refused = try await Self.deliverWhileTheParentCloses()

    #expect(await refused.fixture.harness.agent.sessions[refused.sessionId] == nil)
    await refused.fixture.close()
  }

  /// The delivery closes the refused session of the run: the session directory holds no live
  /// session with its id, so its inbox watch ends.
  @Test func theDeliveryClosesTheRefusedSession() async throws {
    let refused = try await Self.deliverWhileTheParentCloses()

    #expect(refused.fixture.harness.agent.sessionDirectory.session(id: refused.runId) == nil)
    await refused.fixture.close()
  }

  /// The refused session of the run keeps no watched folder: its inbox is not watched.
  @Test func theRefusedSessionKeepsNoWatchedInbox() async throws {
    let refused = try await Self.deliverWhileTheParentCloses()

    let kept = HarnessRegistry.watchedFolders(under: [refused.recordingDirectory])
    #expect(kept.isEmpty, "\(HarnessRegistry.describe(kept))")
    await refused.fixture.close()
  }

  // MARK: - Helpers

  /// The session of a run that the agent refused.
  struct RefusedRun {
    /// The wired agent with its root session.
    let fixture: ScriptedPromptFixture

    /// The ACP id of the session of the run.
    let sessionId: SessionId

    /// The Router id of the session of the run.
    let runId: ULID

    /// The recording folder of the session of the run, which holds its inbox.
    let recordingDirectory: URL
  }

  /// Delivers the first report of a run below the root session. The gate between the check of
  /// the parent and the registration closes the root session.
  ///
  /// - Returns: The run.
  /// - Throws: Whatever the fixture throws.
  private static func deliverWhileTheParentCloses() async throws -> RefusedRun {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: label)
    let agent = fixture.harness.agent
    let rootId = fixture.sessionId
    let parentSession = try #require(await agent.sessions[rootId]?.session)
    let run = SessionSetupNestedTests.makeNestedRouterSession(below: parentSession)
    let connection = fixture.harness.connection
    await agent.useChildRegistrationGate { _ in
      do {
        _ = try await connection.closeSession(CloseSessionRequest(sessionId: rootId))
      } catch {
        Issue.record("The close of the parent failed: \(error)")
      }
    }

    _ = await agent.deliverSubagentReport(
      SubagentAnnouncerTests.makeReport(runID: run.id), replacing: nil, link: nil, root: rootId,
      source: SubagentSource(session: run, outputs: AsyncStream { $0.finish() }))

    return RefusedRun(
      fixture: fixture, sessionId: SessionId(rawValue: run.id.description), runId: run.id,
      recordingDirectory: run.recordingDirectory)
  }
}
