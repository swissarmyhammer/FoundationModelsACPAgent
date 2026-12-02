import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// A scripted turn sends a `usage_update` with the context use and the context breakdown, as a
/// live turn does (Testudo D228, task ^0hvt6rr).
///
/// The scripted backend reports the usage of each generation call. A call reads the transcript
/// at its start and adds its output, and the backend counts both with the counter of the
/// scripted slot: one token for each character. Router thus sends one `.generationCall` for
/// each call, and the end of the turn has a measured context over the stub window.
@Suite(.closesHarnesses) struct ScriptedUsageUpdateTests {
  // MARK: - Constants

  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ScriptedUsageUpdateTests"

  /// The session instructions of the backend unit test.
  private static let instructionsText = "SCRIPTED-INSTRUCTIONS"

  /// The prompt of each turn.
  private static let promptText = "SCRIPTED-USAGE-PROMPT"

  /// The answer text of each turn.
  private static let answerText = "The scripted answer."

  /// The label that the tool of the tool turn gives back.
  private static let noteLabel = "zebra"

  /// The script of a turn with text only.
  private static let textScript: [ScriptedPassStep] = [.textDelta(answerText), .endPass]

  /// The script of a turn with one tool call before its text: two generation calls.
  private static let toolScript: [ScriptedPassStep] = [
    .toolCall(name: NoteTool.toolName, argumentsJSON: #"{"label":"\#(noteLabel)"}"#),
    .textDelta(answerText),
    .endPass,
  ]

  // MARK: - Fixtures

  /// A tool that gives back its label.
  struct NoteTool: Tool {
    /// The name of the tool, which the tool step of the script calls.
    static let toolName = "note"

    let name = toolName
    let description = "Note a label."

    /// The arguments of the tool.
    @Generable struct LabelArguments {
      /// The label to give back.
      @Guide(description: "The label.") var label: String
    }

    /// Gives back the label.
    ///
    /// - Parameter arguments: The arguments of the call.
    /// - Returns: The label.
    func call(arguments: LabelArguments) async throws -> String {
      arguments.label
    }
  }

  /// Plays one turn of `script` through the agent, and reads its one `usage_update`.
  ///
  /// - Parameter script: The steps the scripted model plays.
  /// - Returns: The `usage_update` of the turn.
  /// - Throws: Whatever the fixture or the prompt throws, or a missing `usage_update`.
  private static func usageUpdate(ofTurn script: [ScriptedPassStep]) async throws -> UsageUpdate {
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: label, hostTools: [NoteTool()])
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: promptText))
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    await fixture.close()
    return try #require(updates.compactMap { usageReport(of: $0.update) }.first)
  }

  /// The tokens of each part of the breakdown of `usage`, by part.
  ///
  /// - Parameter usage: The usage update.
  /// - Returns: The tokens by part name, or `nil` when the update has no breakdown.
  private static func breakdown(of usage: UsageUpdate) -> [String: Double]? {
    let namespace = jsonObject(of: usage.meta)?[ContextBreakdown.namespaceKey]
    guard case .array(let items) = jsonObject(of: namespace)?[ContextBreakdown.fieldKey] else {
      return nil
    }
    return Dictionary(
      uniqueKeysWithValues: items.compactMap { item -> (String, Double)? in
        let members = jsonObject(of: item)
        guard let part = jsonString(of: members?["part"]),
          case .number(let tokens) = members?["tokens"]
        else { return nil }
        return (part, tokens)
      })
  }

  // MARK: - The backend

  /// The usage of one scripted pass is the context it leaves: the characters of the transcript
  /// after the pass.
  @Test func theUsageOfAPassIsTheContextThatItLeaves() async throws {
    let backend = ScriptedSessionBackend(
      playbook: .everyPass(Self.textScript), tools: [], instructions: Self.instructionsText)
    _ = try await backend.respond(to: Self.promptText, maxTokens: nil)

    let usage = try #require(backend.usageTokenCounts())
    let context = try CharacterCountTokenCounter().count(
      Transcript(entries: backend.transcriptEntries()))
    #expect(usage.input + usage.output == context)
  }

  // MARK: - The turn

  /// The `usage_update` of a scripted turn has the stub window as its size.
  @Test func aScriptedTurnSendsTheStubWindowAsTheSize() async throws {
    let usage = try await Self.usageUpdate(ofTurn: Self.textScript)

    #expect(usage.size == StubMetadata.window)
  }

  /// The `usage_update` of a scripted turn has a used context.
  @Test func aScriptedTurnSendsAUsedContext() async throws {
    let usage = try await Self.usageUpdate(ofTurn: Self.textScript)

    #expect(usage.used > 0)
  }

  /// The parts of the transcript alone make up the `used` of a scripted turn.
  ///
  /// The `other` part is the remainder `used` minus the transcript count, so a check of the
  /// sum alone is always true. The scripted backend counts the context with the counter of
  /// the breakdown, thus `other` must be zero, and the messages must have tokens.
  @Test func theTranscriptPartsOfAScriptedTurnMakeUpUsed() async throws {
    let usage = try await Self.usageUpdate(ofTurn: Self.textScript)
    let parts = try #require(Self.breakdown(of: usage))

    #expect(parts[ContextBreakdown.Part.other.rawValue] == 0)
    #expect((parts[ContextBreakdown.Part.messages.rawValue] ?? 0) > 0)
    #expect(parts.values.reduce(0, +) == Double(usage.used))
  }

  /// The `used` of a turn with a tool call is the context after the last generation call, not
  /// the sum of the two calls.
  ///
  /// The transcript of the tool turn is the transcript of the text turn plus the tool call and
  /// the tool output. Thus its `used` is the `used` of the text turn plus those two parts. A
  /// `used` that summed the two calls would count the prompt two times and be larger.
  @Test func theUsedOfAToolTurnIsTheContextOfItsLastCall() async throws {
    let textUsage = try await Self.usageUpdate(ofTurn: Self.textScript)
    let toolUsage = try await Self.usageUpdate(ofTurn: Self.toolScript)
    let parts = try #require(Self.breakdown(of: toolUsage))
    let toolCalls = try #require(parts[ContextBreakdown.Part.toolCalls.rawValue])
    let toolOutput = try #require(parts[ContextBreakdown.Part.toolOutput.rawValue])

    #expect(toolCalls > 0)
    #expect(toolOutput > 0)
    #expect(Double(toolUsage.used) == Double(textUsage.used) + toolCalls + toolOutput)
    #expect(parts[ContextBreakdown.Part.other.rawValue] == 0)
  }
}
