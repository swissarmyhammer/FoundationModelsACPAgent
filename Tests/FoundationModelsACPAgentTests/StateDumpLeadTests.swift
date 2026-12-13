import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Synchronization
import Testing

/// The state dump that a test body prints when it does not end
/// (``HarnessRegistry/describeState()``). Its lead names the facts that a reader needs first.
@Suite(.closesHarnesses) struct StateDumpLeadTests {
  /// The text of the question that the script asks.
  private static let questionText = "Which colour do you want?"

  /// The marker of the prompt that asks.
  private static let askMarker = "Ask the dump question"

  /// The snippet that asks one question.
  private static let askingSnippet =
    #"return await tools.ask.text({ message: "\#(questionText)" });"#

  @Test
  func theLeadNamesTheStartTheStatusTheOpenQuestionAndTheLastUpdates() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [
        .onPrompt(
          containing: Self.askMarker,
          play: try ScriptedPromptFixture.makeToolPromptScript(code: Self.askingSnippet)),
        .endPass,
      ],
      label: "StateDumpLeadTests-open-question",
      runClock: ManualRunClock(),
      resolvesRequests: true)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.askMarker))
    _ = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
    _ = try await fixture.collector.wait(for: "the requires_action update") { updates in
      updates.contains { isRequiresActionState($0.update) }
    }

    let dump = try #require(await HarnessRegistry.current?.describeState())
    await fixture.close()

    let lead = String(try #require(dump.components(separatedBy: "\nDETAILS\n").first))
    #expect(lead.contains("init: done"))
    #expect(lead.contains("session/new: finished for 1 session(s)"))
    #expect(lead.contains("status=requiresAction"))
    #expect(lead.contains("open questions: 1"))
    #expect(lead.contains("open questions at the client: 1"))
    #expect(lead.contains(Self.questionText))
    #expect(lead.contains("the last 5 update(s) the client saw"))
  }

  /// A sleeper that does not come fails the test with the count wanted, the count seen and the
  /// note on the settle wait of a script that asks a question.
  @Test
  func aSleeperThatDoesNotComeFailsWithAMessageThatNamesTheSettleWait() async {
    let clock = ManualRunClock()
    let messages = Mutex<[String]>([])
    await withKnownIssue {
      await TestWait.withDeadline(.milliseconds(100)) {
        await clock.waitForSleepersWithDeadline(atLeast: 1)
        // The timer cancels the wait first and records the issue after: keep the scope of the
        // known issue open until the issue came.
        await TestWait.yieldUntil("the issue of the timed out wait is recorded") {
          !messages.withLock { $0.isEmpty }
        }
      }
    } matching: { issue in
      messages.withLock { $0.append(issue.description) }
      return true
    }
    let text = messages.withLock { $0.joined() }
    #expect(text.contains("1 sleeper(s) on the ManualRunClock"))
    #expect(text.contains("0 sleeper(s) seen"))
    #expect(text.contains("ends its settle wait at once"))
  }
}
