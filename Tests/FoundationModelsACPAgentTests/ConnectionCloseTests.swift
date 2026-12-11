import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import MCPTestServer
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The end of a connection with no `session/close`.
///
/// A client can drop the wire at any time: it closes the standard input of
/// a stdio agent, or a host lets the transport go. The agent then frees each
/// session of the connection, and the session goes on with no owner
/// (ACPA-5d). At its end the host runs the `session/close` path for each open
/// session (``RoutedACPAgent/closeOpenSessions()``). It finishes the shell
/// stream, shuts the MCP servers down, and writes `session-history.json`.
/// Then the agent goes, and gives back its models. Without that close, the
/// agent goes first, and the `SurfaceRefresher` of a session that mounts a
/// server goes while its watch task runs: Multitool then stops the debug
/// build (task `^56jbp35`).
///
/// No case here sends `session/close`. Each case drops the client end of the
/// wire, so the agent end reads the end of its input.
///
/// This suite has the `.closesHarnesses` trait, so each test holds a slot of
/// the gate. A harness that closed leaves the registry of the trait, so the
/// tests can wait for the release of the agent.
@Suite(.closesHarnesses) struct ConnectionCloseTests {
  /// The directory label of the fixture of the mounted session.
  private static let fixtureLabel = "ConnectionCloseTests-mounted"

  /// The name of the client-supplied MCP server, and so its noun.
  private static let serverName = "dropped"

  /// The text of the prompt.
  private static let promptText = "Say hello."

  /// The answer the scripted model gives.
  private static let answerText = "Hello."

  /// The close reason name of a client that closed its end of the wire.
  private static let endOfInputName = "endOfInput"

  /// The close reason name of a transport whose input stream failed.
  private static let transportFailedName = "transportFailed"

  /// The close reason name of a connection that the agent side closed.
  private static let closedLocallyName = "closedLocally"

  /// The error of a failed input stream in the reason-name case.
  private struct StreamFailure: Error {}

  @Test
  func aDroppedWireFreesAnOpenMountedSessionAndTheHostCloseWritesItsHistoryAndReleasesTheAgent()
    async throws
  {
    // The agent and the Router session are actors with no deinit event,
    // so the case waits for proxies of their release
    // (`Support/ReleaseWatch.swift`).
    let lifetimes = BackendLifetimes()
    let released: WatchedValue<Bool>
    let updates: [UpdateSessionNotification]
    let transcriptDirectory: URL
    do {
      let (sentinel, sentinelReleased) = AgentReleaseSentinel.make()
      released = sentinelReleased
      let fixture = try await Self.makeMountedFixture(lifetimes: lifetimes, sentinel: sentinel)
      let agent = fixture.harness.agent
      let entry = try #require(await agent.sessions[fixture.sessionId])
      transcriptDirectory = entry.transcriptDirectory
      try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.promptText)
      // The end of the prompt wrote the history. The case removes the
      // file, so only the close path of the dropped wire can write it
      // again.
      try FileManager.default.removeItem(
        at: transcriptDirectory.appendingPathComponent(SessionHistoryFile.fileName))
      updates = await fixture.collector.updates
      await Self.dropClientEnd(of: fixture.harness)
      // The dropped wire frees the session and does not close it
      // (ACPA-5d): the history is not written yet.
      await agent.waitForTeardown(of: fixture.harness.routedConnection.id)
      #expect(await agent.sessions[fixture.sessionId]?.isClosed == false)
      #expect(agent.connections.owner(of: fixture.sessionId) == nil)
      #expect(try SessionHistoryFile.read(from: transcriptDirectory) == nil)
      // The host closes the open sessions at its end. The agent stays usable after this close,
      // so a later read of its settings store watches a level again. The trait ends the watches
      // of the store after the test, and starts no watch after that end.
      HarnessRegistry.current?.endAfterTheTest(agent.settingsStore)
      await agent.closeOpenSessions()
      // The registry of the trait holds the agent until the end of the test; the case waits for
      // its release, so it hands the agent back.
      HarnessRegistry.current?.letGo(of: agent)
    }

    _ = try await released.wait(for: "the agent is released") { $0 }
    #expect(!updates.contains { if case .compactionUpdate = $0.update { true } else { false } })
    try await RouterSessionReleaseWatch.waitForRelease(of: lifetimes)
    #expect(try SessionHistoryFile.read(from: transcriptDirectory) != nil)
  }

  /// A dropped wire during a prompt that does not end by itself: the
  /// teardown of the connection ends while the prompt still runs, and the
  /// prompt ends later at its own end. Before, the deferred telemetry work
  /// of the prompt waited for the end of the prompt, the connection gave
  /// `closed` only after that work, and the teardown waited for ever.
  @Test
  func aDroppedWireDuringAHeldPromptEndsTheTeardownBeforeThePromptEnds() async throws {
    let hold = ScriptedHold()
    let fixture = try await QueuedScriptedFixture.make(
      script: [.holdUntilReleased(hold), .textDelta(Self.answerText), .endPass],
      label: "ConnectionCloseTests-held")
    let harness = fixture.base.harness
    let agent = harness.agent
    try await fixture.prompt(fixture.firstSessionId, text: Self.promptText)
    try await fixture.passCounter.wait(for: "the pass is held") { $0.running == 1 }

    await Self.dropClientEnd(of: harness)
    await agent.waitForTeardown(of: harness.routedConnection.id)

    #expect(fixture.passCounter.runningCount == 1)
    #expect(agent.connections.owner(of: fixture.firstSessionId) == nil)
    hold.release()
    try await fixture.passCounter.wait(for: "the pass ended") { $0.running == 0 }
    await agent.closeOpenSessions()
  }

  @Test
  func aDroppedWireWritesOneNoticeThatNamesTheEndOfInput() async throws {
    let reasonKey = ACPAgentTelemetry.LogMetadataKey.connectionCloseReason
    let records = try await TelemetryCapture.run(forbidding: []) { context in
      let harness = try await AgentClientHarness.makeRecording()
      _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
      await Self.dropClientEnd(of: harness)
      await harness.agent.waitForConnectionTeardown()
      return context.logRecords
    }

    let closeRecords = records.filter { $0.metadata[reasonKey] != nil }
    #expect(closeRecords.count == 1)
    let record = try #require(closeRecords.first)
    #expect(record.level == .notice)
    #expect(record.metadata[reasonKey] == .string(Self.endOfInputName))
  }

  @Test func eachCloseReasonHasItsCaseName() {
    #expect(RoutedACPAgent.connectionCloseReasonName(.endOfInput) == Self.endOfInputName)
    #expect(
      RoutedACPAgent.connectionCloseReasonName(.transportFailed(StreamFailure()))
        == Self.transportFailedName)
    #expect(RoutedACPAgent.connectionCloseReasonName(.closedLocally) == Self.closedLocallyName)
  }

  /// Wires a scripted fixture whose one session mounts the `mcp-test-server`
  /// executable in echo mode, so the session has a running
  /// `SurfaceRefresher`.
  ///
  /// - Parameters:
  ///   - lifetimes: The count of the scripted backends of the agent.
  ///   - sentinel: The provider whose release follows the release of the
  ///     agent.
  /// - Returns: The fixture.
  /// - Throws: Whatever the wiring throws.
  private static func makeMountedFixture(
    lifetimes: BackendLifetimes, sentinel: AgentReleaseSentinel
  ) async throws -> ScriptedPromptFixture {
    let server = FoundationModelsACP.MCPServer.stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: try BuiltProductLocator.mcpTestServerURL().path),
        name: serverName,
        args: [ServerMode.flagName, ServerMode.echo.rawValue]))
    return try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(
        script: [.textDelta(answerText), .endPass], lifetimes: lifetimes),
      label: fixtureLabel, mcpServers: [server], commandProviders: [sentinel])
  }

  /// Drops the client end of the wire with no `session/close`: the client
  /// connection closes, and the wire closes, so the agent end reads the end
  /// of its input. The agent connection is not closed here.
  /// `HookCompositionTests` drops the client end the same way.
  ///
  /// The harness also leaves the registry of `.closesHarnesses`. The registry
  /// still holds the agent; a test that waits for the release of the agent
  /// hands it back (`HarnessRegistry.letGo(of:)`).
  ///
  /// - Parameter harness: The harness whose client goes away.
  static func dropClientEnd(of harness: AgentClientHarness) async {
    HarnessRegistry.current?.remove(harness.lifetime)
    await harness.connection.close()
    harness.wire.close()
  }
}
