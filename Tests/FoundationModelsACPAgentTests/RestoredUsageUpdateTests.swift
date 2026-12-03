import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// A restored session and a fork send their context use at once, before any new prompt (card
/// 01M8Y8QKVR0RAY59JWBKF3QE4P).
///
/// The user forked a session with turns. The gauge of the client showed 0%, and it changed to
/// the true value only when the first turn of the fork ended. A restore and a fork have a model
/// transcript before their first turn, so the agent sends one `usage_update` for that transcript
/// right after the restore and right after the fork opens.
///
/// The real agent records the session through Router, and the scripted model plays the turns.
/// Its token counter counts one token for each character. No weights load, and no network is used.
@Suite(.closesHarnesses, .timeLimit(.minutes(1))) struct RestoredUsageUpdateTests {
  /// The first prompt of each session.
  private static let firstPrompt = "Tell me about the stocks."

  /// The answer of each pass.
  private static let reply = "The stocks went up today, and the market closed high."

  /// The directory label of the suite.
  private static let label = "RestoredUsageUpdateTests"

  /// Runs one turn in a new session and waits until the session is idle and its journal holds
  /// the turn.
  ///
  /// - Parameter name: The name of the test, for the directories.
  /// - Returns: The fixture, and the `used` of the `usage_update` of the turn.
  /// - Throws: Whatever the wiring or the prompt throws, or a missing `usage_update`.
  private static func sessionWithATurn(_ name: String) async throws -> (
    fixture: ScriptedPromptFixture, turnUsed: Int
  ) {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(reply), .endPass], label: "\(label)-\(name)")
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: firstPrompt))
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    try await ResumeSessionFixture.waitForJournal(of: fixture.sessionId, in: fixture.harness.agent)
    let turnUsage = try #require(updates.compactMap { usageReport(of: $0.update) }.last)
    return (fixture, turnUsage.used)
  }

  /// Waits for the first `usage_update` of `sessionId` after the first `after` updates of the
  /// collector.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - after: The count of the updates that came before the restore or the fork.
  ///   - fixture: The fixture.
  /// - Returns: The update.
  /// - Throws: A cancelled wait (the time limit of the suite), or a failed requirement.
  private static func nextUsageUpdate(
    of sessionId: SessionId, after: Int, in fixture: ScriptedPromptFixture
  ) async throws -> UsageUpdate {
    let isUsage: @Sendable (UpdateSessionNotification) -> Bool = { notification in
      notification.sessionId == sessionId && usageReport(of: notification.update) != nil
    }
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "a usage_update of \(sessionId.rawValue)"
    ) { updates in
      updates.dropFirst(after).contains(where: isUsage)
    }
    return try #require(
      updates.dropFirst(after).first(where: isUsage).flatMap { usageReport(of: $0.update) })
  }

  /// Expects that `usage` is the context use of `transcript`: its `used` is the token count of
  /// the transcript, its `size` is the window of the stub profile, and it has a breakdown.
  ///
  /// - Parameters:
  ///   - usage: The `usage_update`.
  ///   - transcript: The model transcript of the session.
  ///   - turnUsed: The `used` of the turn that the session (or its source) ended with.
  ///   - sourceLocation: The location of the caller.
  /// - Throws: The count error of the counter.
  private static func expectUsage(
    _ usage: UsageUpdate, of transcript: Transcript, turnUsed: Int,
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    let count = try CharacterCountTokenCounter().count(transcript)
    #expect(usage.used == count, sourceLocation: sourceLocation)
    #expect(usage.used == turnUsed, "the turn ended at \(turnUsed)", sourceLocation: sourceLocation)
    #expect(usage.size == StubMetadata.window, sourceLocation: sourceLocation)
    #expect(usage.meta != nil, "the update has no context breakdown", sourceLocation: sourceLocation)
  }

  /// A resume of a closed session with a turn sends the context use of the restored transcript
  /// before any prompt.
  @Test func aRestoreSendsTheContextUseBeforeAnyPrompt() async throws {
    let (fixture, turnUsed) = try await Self.sessionWithATurn("restore")
    let before = await fixture.collector.updates.count

    await fixture.harness.agent.markSessionClosed(fixture.sessionId)
    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    let usage = try await Self.nextUsageUpdate(of: fixture.sessionId, after: before, in: fixture)
    let restored = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)

    try Self.expectUsage(usage, of: await restored.transcript, turnUsed: turnUsed)
  }

  /// A fork of a session with a turn sends the context use of its copied transcript before
  /// any prompt.
  @Test func aForkSendsTheContextUseBeforeAnyPrompt() async throws {
    let (fixture, turnUsed) = try await Self.sessionWithATurn("fork")
    let before = await fixture.collector.updates.count

    let fork = try await fixture.harness.connection.forkSession(
      ForkSessionRequest(cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    let usage = try await Self.nextUsageUpdate(of: fork.sessionId, after: before, in: fixture)
    let session = try #require(await fixture.harness.agent.sessions[fork.sessionId]?.session)

    try Self.expectUsage(usage, of: await session.transcript, turnUsed: turnUsed)
  }
}
