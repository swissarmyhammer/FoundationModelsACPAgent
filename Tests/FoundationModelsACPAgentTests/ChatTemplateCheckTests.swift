import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The scripted model with a ``ChatTemplateCheck`` fails a pass whose input a real chat template
/// refuses, as a real model fails (card 01M8Y03ETPFSTJR6ZFQ1W8R7KE).
@Suite struct ChatTemplateCheckTests {
  /// The answer of each pass.
  private static let reply = "Done."

  /// The prompt of the pass.
  private static let prompt = "What comes next?"

  /// A text entry of the transcript.
  ///
  /// - Parameter text: The text.
  /// - Returns: The segments.
  private static func segments(_ text: String) -> [Transcript.Segment] {
    [.text(Transcript.TextSegment(content: text))]
  }

  /// The instructions entry.
  private static let instructions = Transcript.Entry.instructions(
    Transcript.Instructions(segments: segments("Be brief."), toolDefinitions: []))

  /// A run event, recorded as a tool output.
  private static let runEvent = Transcript.Entry.toolOutput(
    Transcript.ToolOutput(id: "run-event", toolName: "runCode", segments: segments("stdout: x")))

  /// Plays one pass of the checked scripted model over a session seeded with `entries`.
  ///
  /// - Parameter entries: The seeded transcript.
  /// - Returns: The answer.
  /// - Throws: The error of the pass, such as the error of a template.
  private static func answer(after entries: [Transcript.Entry]) async throws -> String {
    let container = ScriptedLLMContainer(
      script: [.textDelta(reply), .endPass], templateCheck: try .allFamilies())
    let backend = container.makeSession(transcript: Transcript(entries: entries))
    return try await backend.respond(to: prompt, maxTokens: nil)
  }

  /// A pass whose instructions are first plays its script.
  @Test func aPassWithTheInstructionsFirstPlays() async throws {
    #expect(try await Self.answer(after: [Self.instructions, Self.runEvent]) == Self.reply)
  }

  /// A pass whose instructions come after a run event fails with the error of the template.
  @Test func aPassWithTheInstructionsAfterARunEventFails() async throws {
    await #expect(throws: (any Error).self) {
      try await Self.answer(after: [Self.runEvent, Self.instructions])
    }
  }

  /// A pass with no check plays the same input: the scripted model alone reads no template.
  @Test func aPassWithNoCheckPlaysTheRefusedInput() async throws {
    let container = ScriptedLLMContainer(script: [.textDelta(Self.reply), .endPass])
    let backend = container.makeSession(
      transcript: Transcript(entries: [Self.runEvent, Self.instructions]))

    #expect(try await backend.respond(to: Self.prompt, maxTokens: nil) == Self.reply)
  }
}
