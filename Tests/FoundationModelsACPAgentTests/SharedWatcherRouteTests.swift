import FolderWatch
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@_spi(Testing) @testable import FoundationModelsACPAgent

/// The routes that sessions and agents leave on the one folder watcher of the process
/// (``HostFolderWatcher/shared``, card ^qytf60q).
///
/// The process has one watcher, thus each watch that a session or an agent does not stop stays on
/// it for the life of the process, and each event batch goes over it. Each test here uses the
/// shared watcher, as the product does, and reads the folders of its own directories that the
/// watcher still watches (``HarnessRegistry/watchedFoldersOfTheCurrentTest()``). The directories
/// of each test are new, so the watches of tests that run at the same time are not in the read.
///
/// A session that closes, in each way that a session ends (a close, a child run, a fork, a
/// resume, a move to the Trash), leaves no watched folder below its working folder. An agent that
/// shuts down leaves no watched folder of the test.
///
/// Each watch that this package starts (``HostWatchOwners``) ended when the close or the shutdown
/// returns. A watch of a package below can end a moment later, when its start was in progress at
/// the stop, so the tests wait for the end of those
/// (``HarnessRegistry/waitUntilUnwatched(_:on:sourceLocation:kept:)``).
@Suite(.closesHarnesses) struct SharedWatcherRouteTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SharedWatcherRouteTests"

  /// The number of sessions that ``sessionsThatCloseLeaveNoRouteOfTheirFolders()`` opens and
  /// closes. More than one, so that a leak of each session adds up.
  private static let sessionCount = 3

  /// The name of the agent of the child run.
  private static let childAgent = "route-child"

  /// The prompt of the root that starts the child run.
  private static let rootPrompt = "ROUTE-ROOT-STARTS-A-CHILD"

  /// The prompt of the child run.
  private static let childPrompt = "ROUTE-CHILD-RUNS"

  /// The key of the profile in the settings, for a read of the user level.
  private static let profileKey = "profile"

  /// The text of each answer of the scripted model.
  private static let answerText = "done"

  /// The script of a session that answers each prompt with one text.
  private static let answerScript: [ScriptedPassStep] = [.textDelta(answerText), .endPass]

  /// The text that the model gives before it holds the pass, and the text of its prompt.
  private static let heldText = "ROUTE-HELD-PROMPT"

  // MARK: - Session close

  /// Sessions that open and close on the shared watcher leave no route of their folders: the
  /// watched folders of the test after the closes are the folders that the agent watched before
  /// the first session.
  @Test func sessionsThatCloseLeaveNoRouteOfTheirFolders() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-close-cache"))
    HarnessRegistry.endAfterTheCurrentTest(agent)
    await agent.waitForStartWatches(on: HostFolderWatcher.shared)
    let base = Set(HarnessRegistry.watchedFoldersOfTheCurrentTest())

    for index in 0..<Self.sessionCount {
      let session = try await DeviceSessionFixture.open(
        on: agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-close-\(index)"))
      _ = try await session.harness.connection.closeSession(
        CloseSessionRequest(sessionId: session.sessionId))
      await session.harness.close()
    }

    let kept: @Sendable () -> [URL] = {
      HarnessRegistry.watchedFoldersOfTheCurrentTest().filter { !base.contains($0) }
    }
    Self.expectNoOwnWatch(in: kept())
    await HarnessRegistry.waitUntilUnwatched("the closed sessions", kept: kept)
  }

  // MARK: - Agent shutdown

  /// An agent that shuts down leaves no route of the test: each watch of the agent and of its
  /// sessions stops.
  @Test func anAgentShutdownLeavesNoRoute() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-shutdown-cache"))
    let session = try await DeviceSessionFixture.open(
      on: agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-shutdown-cwd"))
    await session.harness.close()

    await Self.shutDown(agent)

    await Self.expectNoRouteOfTheTest()
  }

  /// A shutdown that is cancelled while it closes a session with a held prompt still stops each
  /// watch of the agent: each stop of the shutdown completes, also when its caller is cancelled.
  /// The cancelled shutdown does not wait for its stops, and a second shutdown finds no session to
  /// stop, so the test waits for the end of the watches (the reproduction of lane T, card
  /// ^b4zf9hh).
  @Test func aCancelledShutdownLeavesNoRoute() async throws {
    let hold = ScriptedHold()
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.heldText), .holdUntilReleased(hold), .endPass],
      label: "\(Self.label)-cancelled-shutdown")
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.heldText))
    _ = try await fixture.collector.wait(for: "the first text of the held prompt") { updates in
      ScriptedPromptFixture.agentText(in: updates).contains(Self.heldText)
    }

    let shutdown = Task { await fixture.harness.agent.shutdown() }
    shutdown.cancel()
    await shutdown.value
    hold.release()
    await fixture.harness.agent.shutdown()

    await Self.expectNoRouteOfTheTest()
  }

  /// A read of the user settings after the shutdown starts no watch: the shutdown ended the
  /// watches of the settings store for good (`SettingsStore.endWatching()`).
  @Test func aReadOfTheSettingsAfterTheShutdownStartsNoWatch() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-read-cache"))
    await Self.shutDown(agent)

    _ = try await agent.settingsStore.value(at: [Self.profileKey], cwd: nil)

    await Self.expectNoRouteOfTheTest()
  }

  // MARK: - The library watches of a folder

  /// Two sessions of one folder open; the close of one of them leaves the library watch of the
  /// folder of the other. The open of a session counts before its first suspension, so a close of
  /// a sibling session in that time does not end the watches of the folder.
  @Test func theCloseOfASiblingSessionKeepsTheLibraryWatchOfTheFolder() async throws {
    let folder = makeResolvedDirectory(label: "\(Self.label)-library")
    let root = folder.appendingPathComponent(".agents", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let watches = LibraryWatches(watchService: HostDotfolderWatch.shared)
    watches.open(folder: folder)
    watches.open(folder: folder)
    let (changes, continuation) = AsyncStream<Void>.makeStream()
    watches.startFileWatch(
      of: LibraryDomain(kind: .agent, level: .folder(folder)), root: root
    ) { continuation.yield() }
    var iterator = changes.makeAsyncIterator()
    _ = await iterator.nextWithDeadline("the next element of iterator")

    await watches.release(folder: folder)

    #expect(!HarnessRegistry.watchedFolders(under: [root]).isEmpty)
    await watches.release(folder: folder)
    #expect(HarnessRegistry.watchedFolders(under: [root]).isEmpty)
  }

  /// A sibling session of a folder closes while a second session of the folder follows the
  /// folder, through the agent: the library watch of the folder stays, because the second session
  /// counted its open before the close.
  @Test func theCloseOfASiblingDuringAFollowKeepsTheLibraryWatchOfTheFolder() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-sibling-cache"))
    HarnessRegistry.endAfterTheCurrentTest(agent)
    let folder = makeResolvedDirectory(label: "\(Self.label)-sibling")
    let root = folder.appendingPathComponent(".agents", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let sibling = try await DeviceSessionFixture.open(on: agent, workingDirectory: folder)
    agent.libraryWatches.startFileWatch(
      of: LibraryDomain(kind: .agent, level: .folder(folder)), root: root
    ) {}
    await Self.waitUntilWatched(root)
    let gateRan = WatchedValue(false)
    await agent.useFollowGate { _ in
      guard !gateRan.value else { return }
      gateRan.update { $0 = true }
      do {
        _ = try await sibling.harness.connection.closeSession(
          CloseSessionRequest(sessionId: sibling.sessionId))
      } catch {
        Issue.record("The close of the sibling session failed: \(error)")
      }
    }

    _ = try await DeviceSessionFixture.open(on: agent, workingDirectory: folder)

    #expect(!HarnessRegistry.watchedFolders(under: [root]).isEmpty)
  }

  // MARK: - Ways that a session ends

  /// A child run that ended, and the close of its root, leave no route below the working folder.
  @Test func aChildRunLeavesNoRouteAfterItsRootCloses() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-child-repo")
    try AgentsToolTests.writeAgent(named: Self.childAgent, in: cwd)
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: Self.childPrompt, play: Self.answerScript),
      .onPrompt(
        containing: Self.rootPrompt,
        play: [
          AgentsToolTests.startAgentCall(agent: Self.childAgent, prompt: Self.childPrompt), .endPass,
        ]),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: "\(Self.label)-child", workingDirectory: cwd)
    let root = fixture.sessionId
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: root, text: Self.rootPrompt))
    _ = try await fixture.collector.wait(for: "the answer of the child") { updates in
      ScriptedPromptFixture.agentText(in: updates.filter { $0.sessionId != root })
        .contains(Self.answerText)
    }

    await Self.expectNoRouteAfterTheClose(of: fixture)
  }

  /// A fork and its source, after their close, leave no route below the working folder.
  @Test func aForkLeavesNoRouteAfterItsClose() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.answerScript, label: "\(Self.label)-fork")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: "first")
    _ = try await fixture.harness.connection.forkSession(
      ForkSessionRequest(cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))

    await Self.expectNoRouteAfterTheClose(of: fixture)
  }

  /// A session that closes, resumes and closes again leaves no route below the working folder.
  @Test func aResumedSessionLeavesNoRouteAfterItsClose() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.answerScript, label: "\(Self.label)-resume")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: "first")
    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))
    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))

    await Self.expectNoRouteAfterTheClose(of: fixture)
  }

  /// A session in the Trash leaves no route below the working folder.
  @Test func aTrashedSessionLeavesNoRoute() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.answerScript, label: "\(Self.label)-trash")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: "first")
    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: fixture.sessionId))

    await Self.expectNoRouteAfterTheClose(of: fixture)
  }

  // MARK: - Helpers

  /// Closes each session of `fixture` and its harness, and expects that each watch below the
  /// working folder ends. Then it shuts the agent down, and expects that each watch of the test
  /// ends.
  ///
  /// - Parameter fixture: The fixture.
  private static func expectNoRouteAfterTheClose(of fixture: ScriptedPromptFixture) async {
    await fixture.close()
    let cwd = fixture.cwd
    let kept: @Sendable () -> [URL] = { HarnessRegistry.watchedFolders(under: [cwd]) }
    let ownWatches = Self.ownWatches(in: kept())
    let agent = fixture.harness.agent
    let followers = await agent.settingsStore.followerCount(of: fixture.cwd)
    let leases = await agent.marketplaceStores.leaseCount(of: fixture.cwd)
    let watchesLevel = await agent.settingsStore.watchesLevel(of: fixture.cwd)
    #expect(
      ownWatches.isEmpty,
      """
      \(HarnessRegistry.describe(ownWatches)); settings followers \(followers), settings level watched \(watchesLevel), \
      marketplace leases \(leases)
      """)
    await HarnessRegistry.waitUntilUnwatched("the closed sessions", kept: kept)
    await shutDown(agent)
    await expectNoRouteOfTheTest()
  }

  /// Shuts `agent` down, and expects that each watch of this package ended when the shutdown
  /// returned.
  ///
  /// - Parameter agent: The agent.
  private static func shutDown(_ agent: RoutedACPAgent) async {
    await agent.shutdown()
    expectNoOwnWatch(in: HarnessRegistry.watchedFoldersOfTheCurrentTest())
  }

  /// The folders that this package itself watches (``HostWatchOwners``), and not a package below.
  ///
  /// - Parameter folders: The watched folders.
  /// - Returns: The folders with an owner, in the order of `folders`.
  private static func ownWatches(in folders: [URL]) -> [URL] {
    folders.filter { !HostWatchOwners.owners(of: $0).isEmpty }
  }

  /// Expects that this package itself watches none of `folders`.
  ///
  /// - Parameter folders: The watched folders.
  private static func expectNoOwnWatch(in folders: [URL]) {
    let own = ownWatches(in: folders)
    #expect(own.isEmpty, "\(HarnessRegistry.describe(own))")
  }

  /// Waits until the shared watcher watches `folder` or a folder below it. The watcher gives its
  /// states at once and again after each change, so the wait needs no clock.
  ///
  /// - Parameter folder: The folder.
  private static func waitUntilWatched(_ folder: URL) async {
    _ = await TestWait.first(
      of: HostFolderWatcher.shared.stateChanges(), "the shared watcher watches \(folder.path)"
    ) { _ in !HarnessRegistry.watchedFolders(under: [folder]).isEmpty }
  }

  /// Expects that each watch of the shared watcher on a folder of the test ends.
  private static func expectNoRouteOfTheTest() async {
    await HarnessRegistry.waitUntilUnwatched("the test") {
      HarnessRegistry.watchedFoldersOfTheCurrentTest()
    }
  }
}
