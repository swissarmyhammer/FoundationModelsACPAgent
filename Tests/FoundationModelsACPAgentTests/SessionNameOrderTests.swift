import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The order of the name of a new session and the echo of its first prompt (task ^6ragbvy).
///
/// The agent sends the `session_info_update` with the default name after the `session/new`
/// response, in the deferred work of that request. The echo of a prompt goes out in the deferred
/// work of the `session/prompt` request. A client can send its prompt when it has the response of
/// `session/new`, so the two pieces of deferred work run at the same time. The name must still come
/// before the echo of the first prompt.
///
/// The wire keeps back the frame of the name, so the test controls when the name goes out. No test
/// here has a time. Without the wait of the prompt for the name, the echo goes out while the wire
/// keeps the name.
@Suite(.closesHarnesses) struct SessionNameOrderTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionNameOrderTests"

  /// The text that only the frame of a `session_info_update` contains.
  private static let nameFrameMarker = "\"session_info_update\""

  /// The text of the first prompt.
  private static let promptText = "Tell me about the market."

  /// The wire positions of the name and of the echo of the first prompt, in the order of the
  /// collector.
  ///
  /// - Parameters:
  ///   - updates: The updates on the wire.
  ///   - session: The session.
  /// - Returns: The position of the first `session_info_update` and of the first `user_message`.
  private static func positions(
    in updates: [UpdateSessionNotification], of session: SessionId
  ) -> (name: Int?, echo: Int?) {
    let own = updates.filter { $0.sessionId == session }.map(\.update.kind)
    return (own.firstIndex(of: .sessionInfoUpdate), own.firstIndex(of: .userMessage))
  }

  @Test("the name of a new session comes before the echo of its first prompt")
  func theNameComesBeforeTheEchoOfTheFirstPrompt() async throws {
    let wire = HarnessWire.makeInMemory()
    let gate = FrameHoldingTransport(
      wrapping: wire.agentEnd, holdingFirstFrameContaining: Self.nameFrameMarker)
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("done"), .endPass], label: Self.label,
      wire: wire.replacingAgentEnd(with: gate))
    let root = fixture.sessionId
    await gate.waitUntilHolding()

    let name = try #require(await fixture.harness.agent.sessions[root]).nameAnnouncement

    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: root, text: Self.promptText))
    let echoCameFirst = try await withThrowingTaskGroup(of: Bool.self) { group in
      group.addTask {
        _ = try await fixture.collector.wait(for: "the echo of the prompt") { updates in
          Self.positions(in: updates, of: root).echo != nil
        }
        return true
      }
      group.addTask {
        await name.waitUntilAwaited()
        return false
      }
      let first = try await group.next() ?? true
      group.cancelAll()
      gate.release()
      return first
    }
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector, count: 1)
    await fixture.close()

    #expect(!echoCameFirst)
    let order = Self.positions(in: updates, of: root)
    #expect(try #require(order.name) < #require(order.echo))
  }
}
