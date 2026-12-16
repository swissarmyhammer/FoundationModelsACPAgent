import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@_spi(Testing) @testable import FoundationModelsACPAgent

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

  /// The most stream starts of an agent start with no session: the watchers that the agent
  /// starts at its start share one start (card ^khw8n3t). Each start costs up to 283 ms on a
  /// test Mac, and a second start waits behind the first.
  private static let maximumStartsBeforeASession = 1

  /// An agent start with no session starts one stream. The failure message gives the folders of
  /// each start.
  @Test func anAgentStartWithNoSessionStartsOneStream() async throws {
    let events = GivenFolderEvents()
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-no-session-cache"),
      folderWatcher: FolderWatcher(events: events, clock: GivenClock()))
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let starts = events.startedPaths
    await harness.close()

    #expect(starts.count <= Self.maximumStartsBeforeASession, "\(starts)")
  }

  /// The number of sessions that ``theSessionsThatCloseWatchNoFolder()`` opens and closes.
  private static let sessionCount = 3

  /// Sessions that open and close leave no folder watched: the count of the watched folders of
  /// the watcher of the agent returns to its count before the first session. Each session
  /// watches the folders of its rule book and of its skills registry; its close stops them
  /// (`RuleBook.stopWatching()`, Rules 77842fe), also when the agent keeps the entry of the
  /// closed session.
  ///
  /// The close does not wait for a watch whose start is in progress: that watch stops itself
  /// when its start ends. So the test waits for the end of the watches
  /// (``HarnessRegistry/waitUntilUnwatched(_:on:sourceLocation:kept:)``, card ^gc7h255).
  @Test func theSessionsThatCloseWatchNoFolder() async throws {
    let watcher = FolderWatcher(events: GivenFolderEvents(), clock: GivenClock())
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-close-cache"),
      folderWatcher: watcher)
    await agent.waitForStartWatches(on: watcher)
    let base = Set(watcher.states.keys)

    for index in 0..<Self.sessionCount {
      let session = try await DeviceSessionFixture.open(
        on: agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-close-\(index)"))
      _ = try await session.harness.connection.closeSession(
        CloseSessionRequest(sessionId: session.sessionId))
      await session.harness.close()
    }

    await HarnessRegistry.waitUntilUnwatched("the closed sessions", on: watcher) {
      Set(watcher.states.keys).subtracting(base).sorted { $0.path < $1.path }
    }
  }
}
