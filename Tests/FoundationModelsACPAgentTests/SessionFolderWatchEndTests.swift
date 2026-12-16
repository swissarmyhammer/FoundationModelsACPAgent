import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The end of the watch of the session folder that a `files` or a `git` call of a session starts.
///
/// A `cursor` call of the group `files`, or of the group `git`, starts a watch of the session
/// folder with the one folder watcher of the host, and the endpoint of the group holds that
/// watch. The agent keeps copies of the endpoint after the session closed, so the watch stayed
/// for the life of the process. The close of the session now closes the registry of the session
/// (`MultiTool.Registry.close()`, Multitool 4ceff99d), which stops the watch before it returns.
///
/// Each case ends a session in one of the ways a host does, and then reads the watched folders
/// of the watcher itself (`FolderWatcher.states`). No case reads a clock: a case waits on the
/// state changes of the watcher (``HarnessRegistry/waitUntilUnwatched(_:on:sourceLocation:kept:)``).
@Suite(.closesHarnesses) struct SessionFolderWatchEndTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionFolderWatchEndTests"

  /// The document of a client, or of a model, that reads the cursor of the files.
  private static let filesCursorQuery = "{ files { cursor } }"

  /// The document of a client that reads the cursor of the repository.
  private static let gitCursorQuery = "{ git { cursor } }"

  /// The prompt of the root whose model reads the cursor of the files itself.
  private static let cursorPrompt = "WATCH-ROOT-READS-THE-CURSOR"

  /// The prompt of the root that starts a sub-agent.
  private static let startPrompt = "WATCH-ROOT-STARTS-A-CHILD"

  /// The prompt of the sub-agent, whose model reads the cursor of the files.
  private static let childPrompt = "WATCH-CHILD-READS-THE-CURSOR"

  /// The name of the agent of the sub-agent run.
  private static let childAgent = "watch-child"

  /// The branch of the repository of each session folder.
  private static let branch = "main"

  /// The `graphql` tool call of a model that reads the cursor of the files.
  ///
  /// - Returns: The step of the call.
  /// - Throws: When the arguments cannot be encoded.
  private static func filesCursorCall() throws -> ScriptedPassStep {
    let arguments = String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": filesCursorQuery]),
      as: UTF8.self)
    return .toolCall(name: ToolCatalog.graphQLToolName, argumentsJSON: arguments)
  }

  /// The script of the model of each case: the model of ``cursorPrompt`` and the model of
  /// ``childPrompt`` read the cursor of the files, the model of ``startPrompt`` starts the
  /// sub-agent, and each other pass plays nothing.
  ///
  /// - Returns: The script.
  /// - Throws: When the arguments of a call cannot be encoded.
  private static func script() throws -> [ScriptedPassStep] {
    [
      .onPrompt(containing: childPrompt, play: [try filesCursorCall(), .endPass]),
      .onPrompt(containing: cursorPrompt, play: [try filesCursorCall(), .endPass]),
      .onPrompt(
        containing: startPrompt,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childPrompt), .endPass]),
      .endPass,
    ]
  }

  /// One agent whose folder watcher has a fake FSEvents service: the one watcher of the host.
  private struct Host {
    /// The folder watcher of the agent.
    let watcher: FolderWatcher

    /// The agent under test.
    let agent: RoutedACPAgent

    /// Makes the agent, and waits for the watches of its start.
    ///
    /// - Returns: The host.
    /// - Throws: Whatever the agent throws.
    static func make() async throws -> Host {
      let watcher = FolderWatcher(events: GivenFolderEvents(), clock: GivenClock())
      let agent = try await makeStubAgent(
        name: AgentClientHarness.dotfolderName,
        cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"),
        loader: makeScriptedModelLoader(script: try script()),
        inlineSettleGrace: 0,
        folderWatcher: watcher)
      await agent.waitForStartWatches(on: watcher)
      return Host(watcher: watcher, agent: agent)
    }

    /// Opens a session in a new folder that is a git repository and has the agent of the
    /// sub-agent run.
    ///
    /// - Parameter name: The name of the session folder among the folders of the case.
    /// - Returns: The connection and its session.
    /// - Throws: Whatever the repository, the agent file or the wire throws.
    func openSession(_ name: String = "cwd") async throws -> DeviceSessionFixture {
      let folder = makeResolvedDirectory(label: "\(label)-\(name)")
      try await GitVerbSupport.makeRepository(in: folder, branch: branch)
      try AgentsToolTests.writeAgent(named: childAgent, in: folder)
      return try await openSession(in: folder)
    }

    /// Opens one more session in the folder of a session, on a connection of its own.
    ///
    /// - Parameter folder: The folder of a session that ``openSession(_:)`` opened.
    /// - Returns: The connection and its session.
    /// - Throws: Whatever the wire throws.
    func openSession(in folder: URL) async throws -> DeviceSessionFixture {
      try await DeviceSessionFixture.open(on: agent, workingDirectory: folder)
    }

    /// Whether the watcher of the host watches a folder itself. A watch of a folder inside it,
    /// such as the rule folder of the session, is another watch.
    ///
    /// - Parameter folder: The folder.
    /// - Returns: `true` while the folder is in the states of the watcher.
    func watches(_ folder: URL) -> Bool {
      watcher.states.keys.contains { $0.canonicalPath == folder.canonicalPath }
    }

    /// Waits until the watcher of the host watches none of some session folders.
    ///
    /// - Parameters:
    ///   - sessions: The sessions whose folders the watch must leave.
    ///   - sourceLocation: The line that a watch that stays is reported at.
    func waitUntilUnwatched(
      _ sessions: DeviceSessionFixture...,
      sourceLocation: SourceLocation = #_sourceLocation
    ) async {
      let folders = sessions.map(\.workingDirectory)
      await HarnessRegistry.waitUntilUnwatched(
        "the closed sessions", on: watcher, sourceLocation: sourceLocation
      ) {
        folders.filter(watches)
      }
    }
  }

  /// Reads a cursor of a session through the GraphQL tunnel, as the app does, and proves that
  /// the call started the watch of the session folder.
  ///
  /// - Parameters:
  ///   - query: The document of the cursor.
  ///   - session: The session.
  ///   - host: The host of the session.
  /// - Throws: Whatever the wire throws, and a failed requirement when the call has an error or
  ///   started no watch.
  private static func readCursor(
    _ query: String, of session: DeviceSessionFixture, on host: Host
  ) async throws {
    let result = try await session.harness.execute(sessionId: session.sessionId, query: query)
    try #require(result.errors == nil, "\(query)")
    try #require(host.watches(session.workingDirectory), "\(query) started no watch")
  }

  /// Sends a prompt to a session, and waits until it is idle.
  ///
  /// - Parameters:
  ///   - text: The text of the prompt.
  ///   - session: The session.
  /// - Throws: Whatever the wire throws.
  private static func runPrompt(_ text: String, on session: DeviceSessionFixture) async throws {
    _ = try await ScriptedPromptFixture.runPrompt(
      AgentClientHarness.makePromptRequest(sessionId: session.sessionId, text: text),
      through: session.harness)
  }

  // MARK: - The close of a session

  /// A session that read a cursor through the tunnel, of its files or of its repository, and
  /// then closed, leaves its folder unwatched.
  @Test(arguments: [filesCursorQuery, gitCursorQuery])
  func aSessionCloseEndsTheWatchOfATunnelCall(query: String) async throws {
    let host = try await Host.make()
    let session = try await host.openSession()
    try #require(!host.watches(session.workingDirectory), "a session watches its folder at its start")
    try await Self.readCursor(query, of: session, on: host)

    _ = try await session.harness.connection.closeSession(
      CloseSessionRequest(sessionId: session.sessionId))

    await host.waitUntilUnwatched(session)
  }

  /// A session whose model read the cursor of the files with the `graphql` tool, and that then
  /// closed, leaves its folder unwatched.
  @Test func aSessionCloseEndsTheWatchOfAModelCall() async throws {
    let host = try await Host.make()
    let session = try await host.openSession()
    try await Self.runPrompt(Self.cursorPrompt, on: session)
    try #require(host.watches(session.workingDirectory), "the call of the model started no watch")

    _ = try await session.harness.connection.closeSession(
      CloseSessionRequest(sessionId: session.sessionId))

    await host.waitUntilUnwatched(session)
  }

  /// Two sessions of one folder have a registry each, and each registry has its own watch of
  /// the folder. The close of one session ends only its own: the folder stays watched for the
  /// other session, and the close of that one ends the watch.
  @Test func theCloseOfOneSessionKeepsTheWatchOfAnotherSessionOfItsFolder() async throws {
    let host = try await Host.make()
    let first = try await host.openSession()
    let second = try await host.openSession(in: first.workingDirectory)
    try await Self.readCursor(Self.filesCursorQuery, of: first, on: host)
    try await Self.readCursor(Self.filesCursorQuery, of: second, on: host)

    _ = try await first.harness.connection.closeSession(
      CloseSessionRequest(sessionId: first.sessionId))

    #expect(host.watches(second.workingDirectory), "the close of a session ended the watch of another")
    let afterTheFirst = try await second.harness.execute(
      sessionId: second.sessionId, query: Self.filesCursorQuery)
    #expect(afterTheFirst.errors == nil)

    _ = try await second.harness.connection.closeSession(
      CloseSessionRequest(sessionId: second.sessionId))

    await host.waitUntilUnwatched(second)
  }

  // MARK: - The session of a sub-agent

  /// The session of a sub-agent borrows the surface of its root, so the registry is the one of
  /// the root. The end of the sub-agent session closes nothing of it: the watch that the call
  /// of the sub-agent started goes on, and the feed of the root still answers. The close of the
  /// root then ends the watch.
  @Test func theEndOfASubagentSessionKeepsTheWatchAndTheCloseOfItsRootEndsIt() async throws {
    let host = try await Host.make()
    let session = try await host.openSession()
    let root = session.sessionId
    let collector = try #require(session.harness.collector)
    try await Self.runPrompt(Self.startPrompt, on: session)
    let updates = try await collector.wait(for: "the first update of the sub-agent session") {
      $0.contains { $0.sessionId != root }
    }
    let child = try #require(updates.first { $0.sessionId != root }?.sessionId)
    await TestWait.yieldUntil("the agent retired the sub-agent session \(child.rawValue)") {
      await !host.agent.isLive(child)
    }

    #expect(host.watches(session.workingDirectory), "the end of the sub-agent closed the registry of its root")
    let afterTheChild = try await session.harness.execute(
      sessionId: root, query: Self.filesCursorQuery)
    #expect(afterTheChild.errors == nil)

    _ = try await session.harness.connection.closeSession(CloseSessionRequest(sessionId: root))

    await host.waitUntilUnwatched(session)
  }

  // MARK: - The shutdown of the agent

  /// An agent that shuts down with sessions open closes the registry of each one: no session
  /// folder stays watched.
  @Test func anAgentShutdownEndsTheWatchOfEachOpenSession() async throws {
    let host = try await Host.make()
    let first = try await host.openSession("first")
    let second = try await host.openSession("second")
    try await Self.readCursor(Self.filesCursorQuery, of: first, on: host)
    try await Self.readCursor(Self.gitCursorQuery, of: second, on: host)

    await host.agent.shutdown()

    await host.waitUntilUnwatched(first, second)
  }
}
