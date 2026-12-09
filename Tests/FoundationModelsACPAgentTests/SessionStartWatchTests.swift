import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The FSEvents stream starts of one `session/new` (card ^5havsyn).
///
/// Each watch of the host goes through the one folder watcher of the agent. A watch that waits
/// for its own stream start makes the next watch wait too, so serial watches make one start for
/// each watch. The agent of this suite has a folder watcher over a fake event service
/// (`GivenFolderEvents` of FolderWatch), which records the folders of each started stream and
/// starts no FSEvents stream.
@Suite(.closesHarnesses) struct SessionStartWatchTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionStartWatchTests"

  /// The most stream starts of one `session/new`: one start for the folders that the session
  /// adds together, and one start for a folder that a part adds later in the background (card
  /// ^5havsyn, "Expected: 1–2 stream starts per session start").
  private static let maximumStarts = 2

  /// One `session/new` starts at most ``maximumStarts`` streams. The failure message gives the
  /// folders of each start of the session.
  ///
  /// The fake starts a stream at once, so watches that each wait for their own start would make
  /// one start each. Measured on 2026-12-09 (FolderWatch f3a6b46, Rules c38a6d7, Skills
  /// 1695a35): one start, with the working folder of the session beside the folders that the
  /// agent watched before.
  @Test func aSessionStartStartsAtMostTwoStreams() async throws {
    let events = GivenFolderEvents()
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-cache"),
      folderWatcher: FolderWatcher(events: events, clock: GivenClock()))
    let before = events.startedPaths.count

    let session = try await DeviceSessionFixture.open(
      on: agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-cwd"))
    let starts = Array(events.startedPaths.dropFirst(before))
    await session.harness.close()

    #expect(starts.count <= Self.maximumStarts, "\(starts)")
  }
}
