import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// A cancel of the prompt ends a call to an MCP server that never answers
/// (card ^v2cjdg4). A server of another vendor can keep a call open with no
/// end, and a client cannot correct that server. The rule: the cancel ends
/// the call at once, the client sees the call as cancelled, and the session
/// answers its next prompt.
///
/// The server is a shell script on stdio, as the servers of
/// `MCPCompositionTests` that do not answer are. It answers `initialize` and
/// `tools/list`, and it never answers `tools/call`. When `tools/call` comes,
/// it writes one byte to a named pipe, so the test cancels the prompt only
/// while the call is open at the server. No wait of the test reads a clock.
@Suite(.closesHarnesses) struct MCPCallCancelTests {
  /// The name of the server that never answers a call, and so its noun.
  private static let serverName = "holding"

  /// The name of the one tool of the server.
  private static let toolName = "hold"

  /// The shell that runs the script of the server.
  private static let shellCommand = "/bin/sh"

  /// The flag that makes the shell run its next argument as a script.
  private static let shellScriptFlag = "-c"

  /// The file name of the named pipe that the server writes when the call
  /// comes.
  private static let callPipeName = "call-arrived"

  /// The text that only the prompt that calls the tool contains.
  private static let callMarker = "call the holding server"

  /// The text that only the prompt after the cancel contains.
  private static let nextMarker = "answer after the cancel"

  /// The text that the model writes for the prompt after the cancel.
  private static let nextAnswer = "The session still answers."

  /// The status that the status report gives a server that connected.
  private static let connectedStatus = "connected"

  /// The snippet that calls the one tool of the server.
  private static let callSnippet = "return await tools.\(serverName).\(toolName)({});"

  /// The script of the server: an MCP server on stdio that never answers
  /// `tools/call`.
  ///
  /// The script reads one JSON-RPC message on each line. It copies the id of
  /// a request, and for `initialize` the protocol version of the client, into
  /// its answer. The client encodes `/` as `\/`, so each method pattern takes
  /// both forms. The read ends when the client closes the input of the
  /// process, and the script then ends.
  ///
  /// - Parameter callPipe: The named pipe that the script writes one byte to
  ///   when `tools/call` comes.
  /// - Returns: The script.
  private static func serverScript(writingTo callPipe: URL) -> String {
    #"""
    while IFS= read -r line; do
      id=$(printf '%s\n' "$line" | sed -n -E 's/.*"id":("[^"]*"|[0-9]+).*/\1/p')
      case "$line" in
      *'"method":"initialize"'*)
        version=$(printf '%s\n' "$line" | sed -n -E 's/.*"protocolVersion":"([^"]*)".*/\1/p')
        printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":"%s","capabilities":{"tools":{}},"serverInfo":{"name":"\#(serverName)","version":"1"}}}\n' "$id" "$version" ;;
      *'tools\/list'* | *'tools/list'*)
        printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"\#(toolName)","inputSchema":{"type":"object"}}]}}\n' "$id" ;;
      *'tools\/call'* | *'tools/call'*)
        printf 'x' > '\#(callPipe.path)' ;;
      esac
    done
    """#
  }

  /// The client MCP server entry of the server that never answers a call.
  ///
  /// - Parameter callPipe: The named pipe that the server writes when the
  ///   call comes.
  /// - Returns: The server entry.
  private static func holdingServer(writingTo callPipe: URL) -> FoundationModelsACP.MCPServer {
    .stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: shellCommand),
        name: serverName,
        args: [shellScriptFlag, serverScript(writingTo: callPipe)]))
  }

  /// The script of the model: the prompt with ``callMarker`` calls the tool,
  /// and the prompt with ``nextMarker`` answers ``nextAnswer``.
  ///
  /// - Returns: The script.
  /// - Throws: The arguments-encoding error.
  private static func modelScript() throws -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: callMarker,
        play: [try ScriptedPromptFixture.makeRunCodeCall(code: callSnippet), .endPass]),
      .onPrompt(containing: nextMarker, play: [.textDelta(nextAnswer), .endPass]),
      .endPass,
    ]
  }

  /// The `status` member of each MCP server status update, in arrival
  /// order.
  ///
  /// - Parameter updates: The updates of the session.
  /// - Returns: The status texts.
  private static func serverStatuses(in updates: [UpdateSessionNotification]) -> [JSONValue] {
    updates.compactMap { notification in
      guard case .unknown(MCPServerStatusReport.updateKind, .object(let members)) = notification.update
      else {
        return nil
      }
      return members[MCPServerStatusReport.MemberName.status]
    }
  }

  /// The last status that each tool call got, by the id of the call.
  ///
  /// - Parameter updates: The updates of the session.
  /// - Returns: The final status of each call that got a status.
  private static func finalToolCallStatuses(in updates: [UpdateSessionNotification])
    -> [ToolCallId: ToolCallStatus]
  {
    let statuses = updates.compactMap { notification -> (ToolCallId, ToolCallStatus)? in
      guard case .toolCallUpdate(let update) = notification.update,
        case .value(let status) = update.status
      else {
        return nil
      }
      return (update.toolCallId, status)
    }
    return Dictionary(statuses) { _, newer in newer }
  }

  /// The stop reason of the last `idle` of the session.
  ///
  /// - Parameter updates: The updates of the session.
  /// - Returns: The stop reason, or `nil` when no `idle` came.
  private static func lastIdleStopReason(in updates: [UpdateSessionNotification]) -> StopReason? {
    updates.compactMap { ScriptedPromptFixture.idleStopReason(in: [$0]) }.last
  }

  /// Sends one prompt with `text` to the session of `fixture`.
  ///
  /// - Parameters:
  ///   - text: The text of the prompt.
  ///   - fixture: The wired fixture.
  /// - Throws: Whatever the prompt request throws.
  private static func prompt(_ text: String, in fixture: ScriptedPromptFixture) async throws {
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: text))
  }

  /// Waits until the call reached the server, or until the prompt ended
  /// first. A prompt that ends first is a failure: then the call never
  /// reached the server, for example because the snippet failed. Its `idle`
  /// is the end event: a task waits for it and writes one byte to the pipe,
  /// so the read of the pipe ends in both cases.
  ///
  /// - Parameters:
  ///   - callPipe: The named pipe that the server writes.
  ///   - signal: The open read of the pipe.
  ///   - fixture: The wired fixture.
  /// - Throws: When the prompt ended before the call reached the server, and
  ///   what the read of the pipe throws.
  private static func waitForTheCall(
    at callPipe: URL, signal: NamedPipeSignal, in fixture: ScriptedPromptFixture
  ) async throws {
    let collector = fixture.collector
    let endedFirst = Task {
      _ = try await ScriptedPromptFixture.waitForIdle(collector)
      let writer = try FileHandle(forWritingTo: callPipe)
      try writer.write(contentsOf: Data(endedFirstByte.utf8))
      try writer.close()
    }
    try await signal.wait()
    endedFirst.cancel()
    let promptEndedFirst = (try? await endedFirst.value) != nil
    try #require(!promptEndedFirst, "the prompt ended before its call reached the server")
  }

  /// The byte that the test writes to the pipe when the prompt ended before
  /// the call reached the server.
  private static let endedFirstByte = "e"

  /// A cancel of the prompt while a call to a stdio MCP server is open, and
  /// the server never answers it, ends the prompt with `cancelled`. The open
  /// `runCode` call gets the final status `cancelled`, and the next prompt of
  /// the session ends with `end_turn` and its answer.
  ///
  /// The wait for the `cancelled` idle is the subject of this test, and it
  /// has no other end event: if a cancel does not end a call that the server
  /// never answers, this test HANGS until the run is cancelled; it does not
  /// fail. Each wait of the test ends on a cancel of the run.
  @Test
  func aCancelEndsACallToAStdioServerThatNeverAnswersAndTheSessionAnswersAgain() async throws {
    let directory = makeResolvedDirectory(label: "MCPCallCancelTests-stdio")
    let callPipe = directory.appendingPathComponent(Self.callPipeName)
    try BlockingFIFO.makePipe(at: callPipe)
    let callArrived = try NamedPipeSignal(pipe: callPipe)
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: try Self.modelScript()),
      label: "MCPCallCancelTests-stdio",
      mcpServers: [Self.holdingServer(writingTo: callPipe)])

    let outcome: Result<[UpdateSessionNotification], any Error>
    do {
      let reported = try await ScriptedPromptFixture.waitForUpdates(
        of: fixture.collector, toReach: "the status update of the server"
      ) { !Self.serverStatuses(in: $0).isEmpty }
      try #require(
        Self.serverStatuses(in: reported) == [.string(Self.connectedStatus)],
        "the server that never answers a call did not connect")

      try await Self.prompt(Self.callMarker, in: fixture)
      try await Self.waitForTheCall(at: callPipe, signal: callArrived, in: fixture)
      try await fixture.harness.connection.sessionCancel(
        CancelSessionNotification(sessionId: fixture.sessionId))
      let cancelled = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      try #require(
        Self.lastIdleStopReason(in: cancelled) == .cancelled,
        "the cancel did not end the prompt with cancelled")

      try await Self.prompt(Self.nextMarker, in: fixture)
      outcome = .success(try await ScriptedPromptFixture.waitForIdle(fixture.collector, count: 2))
    } catch {
      outcome = .failure(error)
    }
    await fixture.close()

    let updates = try outcome.get()
    #expect(Array(Self.finalToolCallStatuses(in: updates).values) == [.cancelled])
    #expect(Self.lastIdleStopReason(in: updates) == .endTurn)
    #expect(ScriptedPromptFixture.agentText(in: updates).contains(Self.nextAnswer))
  }
}
