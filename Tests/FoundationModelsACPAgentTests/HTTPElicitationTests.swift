import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import MCP
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// An elicitation in the first call to an HTTP MCP server (card ^v2cjdg4). A request of an MCP
/// server can come before the event stream (`GET`) of the client transport is open. The server
/// transport then stores the request. The test holds the event stream in an in-process loopback
/// server (`LoopbackHTTPServer`) until the first `tools/call` request reaches it, and routes the
/// HTTP server of a session to the loopback through ``MCPComposition/HTTPConfiguration``. The test
/// uses no clock: each wait is an event.
@Suite(.closesHarnesses) struct HTTPElicitationTests {
  /// The name of the HTTP server.
  private static let serverName = "httpElicitor"

  /// The prompt of the test.
  private static let promptText = "Run the HTTP eliciting tool pass"

  /// A session configuration that a closure of ``MCPComposition/HTTPConfiguration`` gives. The
  /// loopback made it, and one connect at a time uses it.
  private struct SharedConfiguration: @unchecked Sendable {
    /// The configuration.
    let value: URLSessionConfiguration
  }

  /// Workaround, card ^v2cjdg4: the first agent of the process hangs in its model load when a
  /// loopback was started before it, and an agent made before the loopback does not hang. The cause
  /// is not found. A test that starts a loopback calls this before.
  private static func makeAgentBeforeTheLoopback() async throws {
    let warmUp = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(script: []), label: "HTTPElicitationTests-warm-up")
    await warmUp.close()
  }

  /// The first call to an HTTP server that elicits, over a loopback that holds its event stream
  /// until the call arrives, ends with the answer of the person.
  @Test func anElicitationBeforeTheEventStreamIsOpenGetsItsAnswer() async throws {
    try await Self.makeAgentBeforeTheLoopback()
    let scripted = ScriptedServer(name: Self.serverName)
    await scripted.addLoopbackTools()
    let (release, releaseEnd) = AsyncStream<Void>.makeStream()
    let loopback = LoopbackHTTPServer(
      serving: scripted,
      beforeEventStream: { for await _ in release {} },
      didReceive: { request in
        if request.method == "POST", let body = request.body,
          String(decoding: body, as: UTF8.self).contains("tools/call")
        {
          releaseEnd.finish()
        }
      })
    let (endpoint, configuration) = try await loopback.start()
    let shared = SharedConfiguration(value: configuration)
    let code =
      "return await tools.\(Self.serverName).\(ScriptedServer.elicitEchoToolName)({});"
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(
        script: try ScriptedPromptFixture.makeToolPromptScript(
          code: code, onPromptContaining: Self.promptText)),
      label: "HTTPElicitationTests",
      mcpServers: [.http(MCPServerHTTP(name: Self.serverName, url: endpoint.absoluteString))],
      resolvesRequests: true,
      mcpHTTPConfiguration: { _ in shared.value })
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.promptText))

    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
    await MainActor.run {
      fixture.session.acceptElicitation(
        pending.id,
        content: .object([ScriptedServer.elicitEchoAnswerField: .string("blue")]))
    }
    // The call can answer `pending` at once. Then the result comes as mail and starts one more
    // turn. So the wait ends with the result in the updates, or with the second idle: a result that
    // is not there then fails the check below, and the wait does not go on for ever.
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "an idle update and the result of the call"
    ) { updates in
      let idles = ScriptedPromptFixture.idleCount(in: updates)
      return idles >= 2
        || (idles >= 1 && ((try? encodedWireText(of: updates))?.contains("elicitation accept") == true))
    }
    let wire = try encodedWireText(of: updates)
    await fixture.close()
    await loopback.stop()

    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .endTurn)
    #expect(wire.contains("elicitation accept"))
  }

  /// A server with an old SDK never sends a question that comes before the event stream of the
  /// client is open. The call then does not end by itself, and a cancel of the prompt ends it. The
  /// loopback drops each question of the server (``QuestionDroppingTransport``), so it plays that
  /// server. The test cancels when the call reached the server.
  @Test func aCancelEndsACallWhoseQuestionNeverArrives() async throws {
    try await Self.makeAgentBeforeTheLoopback()
    let scripted = ScriptedServer(name: Self.serverName)
    await scripted.addLoopbackTools()
    let (callArrived, callArrivedEnd) = AsyncStream<Void>.makeStream()
    let loopback = LoopbackHTTPServer(
      serving: scripted,
      wrapServerTransport: { QuestionDroppingTransport(wrapping: $0) },
      didReceive: { request in
        // The client writes `/` as `\/`, so the check reads the decoded method.
        if request.method == "POST", let body = request.body,
          let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
          message["method"] as? String == "tools/call"
        {
          callArrivedEnd.finish()
        }
      })
    let (endpoint, configuration) = try await loopback.start()
    let shared = SharedConfiguration(value: configuration)
    let code =
      "return await tools.\(Self.serverName).\(ScriptedServer.elicitEchoToolName)({});"
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(
        script: try ScriptedPromptFixture.makeToolPromptScript(
          code: code, onPromptContaining: Self.promptText)),
      label: "HTTPElicitationTests-cancel",
      mcpServers: [.http(MCPServerHTTP(name: Self.serverName, url: endpoint.absoluteString))],
      resolvesRequests: true,
      mcpHTTPConfiguration: { _ in shared.value })

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.promptText) {
      await TestWait.guarding("the stream loop over _ in callArrived") {
        for await _ in callArrived {}
      }
      try await fixture.harness.connection.sessionCancel(
        CancelSessionNotification(sessionId: fixture.sessionId))
    }
    await fixture.close()
    await loopback.stop()

    #expect(ScriptedPromptFixture.idleStopReason(in: run.updates) == .cancelled)
  }
}
