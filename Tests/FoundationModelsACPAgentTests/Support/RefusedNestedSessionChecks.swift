import Foundation
import FoundationModelsACPAgentTestSupport
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The checks that a nested session that the agent refused keeps nothing open (card ^y022hpv).
///
/// A refused nested session is not in the table of the agent, so the code that made it must close
/// it. The suites of each way that the agent refuses such a session (the first delivery of an
/// agent run, the cold resume of a run) use these checks, so each suite tests the same result.
enum RefusedNestedSessionChecks {
  /// Expects that the session directory of `agent` holds no live session with the id `runId`: the
  /// refused session closed, so its inbox watch ended.
  ///
  /// - Parameters:
  ///   - runId: The Router id of the refused session.
  ///   - agent: The agent that refused it.
  ///   - sourceLocation: The location of the check in the test.
  static func expectNoLiveSession(
    _ runId: ULID, in agent: RoutedACPAgent, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    #expect(agent.sessionDirectory.session(id: runId) == nil, sourceLocation: sourceLocation)
  }

  /// Expects that the shared folder watcher watches no folder in the recording folder of the
  /// refused session: its inbox is not watched.
  ///
  /// - Parameters:
  ///   - recordingDirectory: The recording folder of the refused session, which holds its inbox.
  ///   - sourceLocation: The location of the check in the test.
  static func expectNoWatchedInbox(
    in recordingDirectory: URL, sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let kept = HarnessRegistry.watchedFolders(under: [recordingDirectory])
    #expect(kept.isEmpty, "\(HarnessRegistry.describe(kept))", sourceLocation: sourceLocation)
  }
}
