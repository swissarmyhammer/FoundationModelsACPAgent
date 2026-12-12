import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Testing

@testable import FoundationModelsACPAgent

/// The `ask` tool of a session over the wire (card ^s5ars3s): a model call of the direct tool
/// `ask` reaches the elicitation of the person, and the model gets the answer of the person as
/// `{ action, content, reason }`. A client with no elicitation capability gives a headless
/// session, which has no `ask` tool.
@Suite(.closesHarnesses) struct AskToolMountTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "AskToolMountTests"

  /// The name of the `ask` tool of Multitool.
  private static let askName = "ask"

  /// The prompt that makes the model call the `ask` tool.
  private static let promptText = "Ask the person to confirm the delete."

  /// The question of the `confirm` call.
  private static let question = "Delete the branch?"

  /// The one field of the form of each `ask` operation but `form`.
  private static let answerField = "answer"

  /// The direct call of the `ask` tool that the model makes: `ask({ op: "confirm", message })`.
  private static let confirmCall = ScriptedPassStep.toolCall(
    name: askName, argumentsJSON: #"{"op":"confirm","message":"\#(question)"}"#)

  /// The script of the model: the `confirm` call for the prompt, then a text.
  private static let script: [ScriptedPassStep] = [
    .onPrompt(containing: promptText, play: [confirmCall, .endPass]), .textDelta("done"), .endPass,
  ]

  /// The answer that the model gets when the person accepts with yes.
  private static let acceptedYes: [String: FoundationModelsACP.JSONValue] = [
    "action": .string("accept"), "content": .bool(true), "reason": .null,
  ]

  /// Runs the prompt of the suite in a new session of a client with elicitation. While the
  /// prompt runs, the person accepts the first question with yes.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The question that reached the person, and the output texts of the tool calls
  ///   of the session.
  /// - Throws: Whatever the fixture, the prompt or a wait throws.
  private static func runAcceptedConfirm(name: String) async throws
    -> (question: String, outputs: [String])
  {
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: "\(label)-\(name)", resolvesRequests: true)
    var asked = ""
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: promptText) {
      let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
      asked = pending.request.message
      await MainActor.run {
        fixture.session.acceptElicitation(
          pending.id, content: .object([answerField: .bool(true)]))
      }
    }
    await fixture.close()
    return (asked, ToolOutputText.rawOutputStrings(of: run.updates, in: fixture.sessionId))
  }

  /// A model's `ask({ op: "confirm", message })` reaches the person as an elicitation with
  /// the message of the call.
  @Test func aConfirmCallOfTheModelReachesThePerson() async throws {
    let run = try await Self.runAcceptedConfirm(name: "question")

    #expect(run.question == Self.question)
  }

  /// The model gets the answer of the person as `{ action, content, reason }`: an accept with
  /// yes gives `{ action: "accept", content: true, reason: null }`.
  @Test func theModelGetsTheAnswerOfThePerson() async throws {
    let run = try await Self.runAcceptedConfirm(name: "answer")

    let answers = try run.outputs.map {
      try JSONDecoder().decode([String: FoundationModelsACP.JSONValue].self, from: Data($0.utf8))
    }
    #expect(answers == [Self.acceptedYes])
  }

  /// A client with no elicitation capability gives a headless session, and a headless session
  /// has no `ask` tool.
  @Test func aSessionOfAClientWithNoElicitationHasNoAskTool() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.script, label: "\(Self.label)-headless", capabilities: ClientCapabilities(),
      resolvesRequests: true)

    let names = await fixture.harness.agent.sessions[fixture.sessionId]?.surface.tools.map(\.name)
    await fixture.close()

    #expect(try #require(names).contains(Self.askName) == false)
  }

  /// A client with elicitation gives a session with a person, and that session has the `ask`
  /// tool.
  @Test func aSessionOfAClientWithElicitationHasTheAskTool() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.script, label: "\(Self.label)-person",
      resolvesRequests: true)

    let names = await fixture.harness.agent.sessions[fixture.sessionId]?.surface.tools.map(\.name)
    await fixture.close()

    #expect(try #require(names).contains(Self.askName))
  }
}
