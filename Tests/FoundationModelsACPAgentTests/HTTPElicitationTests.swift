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

  /// The first call to an HTTP server that elicits, over a loopback that holds its event stream
  /// until the call arrives, ends with the answer of the person.
  @Test func anElicitationBeforeTheEventStreamIsOpenGetsItsAnswer() async throws {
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
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    let wire = try encodedWireText(of: updates)
    await fixture.close()
    await loopback.stop()

    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .endTurn)
    #expect(wire.contains("elicitation accept"))
  }
}
