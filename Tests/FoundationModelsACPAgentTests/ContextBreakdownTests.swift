import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The token count of each part of the context (Testudo D228): the measure
/// of a fixed transcript, the sum of the parts, and the wire shape of the
/// `_meta` of the `usage_update`.
///
/// The counter of these tests counts one token for each character, and it
/// counts the name and the description of each tool definition as well
/// (``DefinitionCountingTokenCounter``). So each part has a count that a
/// reader can calculate from the fixture text.
@Suite struct ContextBreakdownTests {
  // MARK: - Constants

  /// The base prompt of the fixture instructions.
  private static let systemText = "SYSTEM-PROMPT-TEXT"

  /// The one agent section of the fixture instructions: an `AGENTS.md`
  /// section of the assembler.
  private static let agentSection = "AGENT-SECTION"

  /// The text that joins two sections of the instructions.
  private static let sectionSeparator = InstructionsAssembler.sectionSeparator

  /// The name of the one tool of the fixture.
  private static let toolName = "note"

  /// The description of the one tool of the fixture.
  private static let toolDescription = "Writes a note."

  /// The id of the one tool call of the fixture.
  private static let callId = "call-1"

  /// The arguments of the one tool call of the fixture, as JSON.
  private static let callArguments = #"{"label":"first"}"#

  /// The text of the one prompt of the fixture.
  private static let promptText = "USER-PROMPT-TEXT"

  /// The text of the one tool output of the fixture.
  private static let outputText = "TOOL-OUTPUT-TEXT"

  /// The text of the one response of the fixture.
  private static let responseText = "MODEL-ANSWER-TEXT"

  /// The tokens that the template of a real model adds to the fixture,
  /// for the case where `used` is more than the measured transcript.
  private static let templateOverhead = 40

  /// The tokens that `used` misses of the fixture, for the case where
  /// `used` is less than the measured transcript.
  private static let estimateShortfall = 7

  /// The wire names of the parts, in the fixed order.
  private static let wirePartNames = [
    "systemPrompt", "toolDefinitions", "agentInstructions", "messages", "toolCalls",
    "toolOutput", "other",
  ]

  // MARK: - Fixtures

  /// The text of the instructions entry: the base prompt, then the agent
  /// section, joined as the assembler joins them.
  private static var instructionsText: String {
    systemText + sectionSeparator + agentSection
  }

  /// The arguments of the one tool call, as the transcript holds them.
  private static var arguments: GeneratedContent {
    get throws { try GeneratedContent(json: callArguments) }
  }

  /// The fixture transcript: the instructions with one tool definition,
  /// one prompt, one tool call, its output and one response.
  private static var transcript: Transcript {
    get throws {
      Transcript(entries: [
        .instructions(
          Transcript.Instructions(
            segments: [.text(Transcript.TextSegment(content: instructionsText))],
            toolDefinitions: [
              Transcript.ToolDefinition(
                name: toolName, description: toolDescription,
                parameters: String.generationSchema)
            ])),
        .prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: promptText))])),
        .toolCalls(
          Transcript.ToolCalls([
            Transcript.ToolCall(id: callId, toolName: toolName, arguments: try arguments)
          ])),
        .toolOutput(
          Transcript.ToolOutput(
            id: callId, toolName: toolName,
            segments: [.text(Transcript.TextSegment(content: outputText))])),
        .response(
          Transcript.Response(segments: [.text(Transcript.TextSegment(content: responseText))])),
      ])
    }
  }

  /// The breakdown of the fixture transcript.
  ///
  /// - Parameter sections: The agent sections of the instructions.
  /// - Returns: The breakdown.
  /// - Throws: What the fixture or the count throws.
  private static func measure(agentSections sections: [String] = [agentSection]) throws
    -> ContextBreakdown
  {
    try ContextBreakdown(
      measuring: transcript, agentSections: sections, with: DefinitionCountingTokenCounter())
  }

  /// The tokens that the test counter gives the fixture transcript.
  private static var wholeTokens: Int {
    get throws { try DefinitionCountingTokenCounter().count(transcript) }
  }

  /// The expected count of each measured part of the fixture.
  ///
  /// - Parameter part: The part.
  /// - Returns: The count.
  /// - Throws: What the fixture throws.
  private static func expectedTokens(of part: ContextBreakdown.Part) throws -> Int {
    switch part {
    case .systemPrompt:
      return instructionsText.count - agentSection.count
    case .toolDefinitions:
      return toolName.count + toolDescription.count
    case .agentInstructions:
      return agentSection.count
    case .messages:
      return promptText.count + responseText.count
    case .toolCalls:
      return toolName.count + (try arguments).jsonString.count
    case .toolOutput:
      return outputText.count
    case .other:
      return 0
    }
  }

  /// The tokens of `part` in `parts`.
  ///
  /// - Parameters:
  ///   - part: The part to read.
  ///   - parts: The parts of a breakdown.
  /// - Returns: The tokens, or `nil` when `parts` has no such part.
  private static func tokens(
    of part: ContextBreakdown.Part, in parts: [ContextBreakdown.PartTokens]
  ) -> Int? {
    parts.first { $0.part == part }?.tokens
  }

  /// The `contextBreakdown` array of the wire form of a usage update with
  /// the breakdown of the fixture.
  ///
  /// - Parameter used: The `used` of the usage update.
  /// - Returns: The array.
  /// - Throws: What the fixture, the encode or a requirement throws.
  private static func wireBreakdown(used: Int) throws -> [FoundationModelsACP.JSONValue] {
    var usage = UsageUpdate(size: used, used: used)
    usage.meta = try measure().meta(used: used)
    let wire = try #require(try wireObject(of: .usageUpdate(usage)))
    let namespace = try #require(jsonObject(of: wire["_meta"])?["sah"])
    guard case .array(let items) = jsonObject(of: namespace)?["contextBreakdown"] else {
      Issue.record("the `_meta.sah` object has no `contextBreakdown` array: \(wire)")
      return []
    }
    return items
  }

  // MARK: - The count of each part

  /// Each measured part has the count of its text in the fixture.
  @Test(arguments: [
    ContextBreakdown.Part.systemPrompt, .toolDefinitions, .agentInstructions, .messages,
    .toolCalls, .toolOutput,
  ])
  func eachPartHasTheCountOfItsText(part: ContextBreakdown.Part) throws {
    let parts = try Self.measure().parts(used: try Self.wholeTokens)

    #expect(Self.tokens(of: part, in: parts) == (try Self.expectedTokens(of: part)))
  }

  /// When `used` is the measured transcript, the `other` part is zero.
  @Test func theOtherPartIsZeroWhenUsedIsTheMeasuredTranscript() throws {
    let parts = try Self.measure().parts(used: try Self.wholeTokens)

    #expect(Self.tokens(of: .other, in: parts) == 0)
  }

  /// The agent instructions never count more than the instructions entry.
  /// The base prompt then counts zero.
  @Test func theAgentInstructionsStopAtTheCostOfTheInstructions() throws {
    let longSection = String(repeating: Self.agentSection, count: Self.instructionsText.count)
    let parts = try Self.measure(agentSections: [longSection]).parts(used: try Self.wholeTokens)

    #expect(Self.tokens(of: .agentInstructions, in: parts) == Self.instructionsText.count)
  }

  /// A session with no agent section gives the whole instructions entry to
  /// the system prompt.
  @Test func noAgentSectionGivesTheInstructionsToTheSystemPrompt() throws {
    let parts = try Self.measure(agentSections: []).parts(used: try Self.wholeTokens)

    #expect(Self.tokens(of: .systemPrompt, in: parts) == Self.instructionsText.count)
  }

  // MARK: - The sum of the parts

  /// When `used` is more than the measured transcript, the parts add up to
  /// `used`.
  @Test func thePartsAddUpToAUsedThatIsMoreThanTheTranscript() throws {
    let used = try Self.wholeTokens + Self.templateOverhead

    #expect(try Self.measure().parts(used: used).map(\.tokens).reduce(0, +) == used)
  }

  /// When `used` is less than the measured transcript, the parts add up to
  /// `used`.
  @Test func thePartsAddUpToAUsedThatIsLessThanTheTranscript() throws {
    let used = try Self.wholeTokens - Self.estimateShortfall

    #expect(try Self.measure().parts(used: used).map(\.tokens).reduce(0, +) == used)
  }

  /// When `used` is less than the measured transcript, the `other` part is
  /// negative.
  @Test func theOtherPartIsNegativeWhenUsedIsLessThanTheTranscript() throws {
    let parts = try Self.measure().parts(used: try Self.wholeTokens - Self.estimateShortfall)

    #expect(Self.tokens(of: .other, in: parts) == -Self.estimateShortfall)
  }

  /// When `used` is more than the measured transcript, the `other` part is
  /// the difference.
  @Test func theOtherPartIsPositiveWhenUsedIsMoreThanTheTranscript() throws {
    let parts = try Self.measure().parts(used: try Self.wholeTokens + Self.templateOverhead)

    #expect(Self.tokens(of: .other, in: parts) == Self.templateOverhead)
  }

  // MARK: - A count that fails

  /// A counter that cannot render the transcript gives no breakdown.
  @Test func aCounterThatThrowsGivesNoBreakdown() throws {
    #expect(throws: UnrenderableTranscript.self) {
      try ContextBreakdown(
        measuring: try Self.transcript, agentSections: [], with: ThrowingTokenCounter())
    }
  }

  // MARK: - The wire shape

  /// The `_meta` of the usage update holds the parts under
  /// `sah.contextBreakdown`, in the fixed order, with no `attachments`
  /// part.
  @Test func theWireHoldsThePartNamesInTheFixedOrder() throws {
    let items = try Self.wireBreakdown(used: try Self.wholeTokens)

    let names = items.map { jsonString(of: jsonObject(of: $0)?["part"]) }
    #expect(names == Self.wirePartNames)
  }

  /// Each item of the wire array has exactly the fields `part` and
  /// `tokens`.
  @Test func eachWireItemHasThePartAndTheTokens() throws {
    let items = try Self.wireBreakdown(used: try Self.wholeTokens)

    #expect(items.allSatisfy { jsonObject(of: $0).map { Set($0.keys) } == ["part", "tokens"] })
  }

  /// The `tokens` of the wire items add up to `used`.
  @Test func theWireTokensAddUpToUsed() throws {
    let used = try Self.wholeTokens + Self.templateOverhead
    let items = try Self.wireBreakdown(used: used)

    let tokens = items.compactMap { item -> Double? in
      guard case .number(let value) = jsonObject(of: item)?["tokens"] else { return nil }
      return value
    }
    #expect(tokens.reduce(0, +) == Double(used))
  }
}

// MARK: - Test counters

/// A ``CharacterCountTokenCounter`` that also counts the name and the
/// description of each tool definition, as the chat template of a real
/// model renders the tool definitions.
private struct DefinitionCountingTokenCounter: TokenCounter {
  /// The counter of the text of the entries.
  private let characters = CharacterCountTokenCounter()

  /// The number of `Character`s in `text`.
  ///
  /// - Parameter text: The text to count.
  /// - Returns: The count.
  func count(_ text: String) -> Int {
    characters.count(text)
  }

  /// The characters of the entries, and of the name and the description of
  /// each tool definition.
  ///
  /// - Parameter transcript: The transcript to count.
  /// - Returns: The count.
  /// - Throws: What the character counter throws.
  func count(_ transcript: Transcript) throws -> Int {
    let definitions = transcript.reduce(0) { total, entry in
      guard case .instructions(let instructions) = entry else { return total }
      return instructions.toolDefinitions.reduce(total) { $0 + $1.name.count + $1.description.count }
    }
    return try characters.count(transcript) + definitions
  }

  /// The first `limit` `Character`s of `text`.
  ///
  /// - Parameters:
  ///   - text: The text to cut.
  ///   - limit: The number of tokens to keep.
  /// - Returns: The prefix.
  func prefix(of text: String, tokens limit: Int) -> String {
    characters.prefix(of: text, tokens: limit)
  }
}

/// The failure of ``ThrowingTokenCounter``: the transcript does not render.
private struct UnrenderableTranscript: Error {}

/// A counter whose chat template cannot render any transcript.
private struct ThrowingTokenCounter: TokenCounter {
  /// The number of `Character`s in `text`.
  ///
  /// - Parameter text: The text to count.
  /// - Returns: The count.
  func count(_ text: String) -> Int {
    text.count
  }

  /// Throws, as a chat template that cannot render the transcript does.
  ///
  /// - Parameter transcript: The transcript to count.
  /// - Returns: Never returns.
  /// - Throws: ``UnrenderableTranscript``.
  func count(_ transcript: Transcript) throws -> Int {
    throw UnrenderableTranscript()
  }

  /// The first `limit` `Character`s of `text`.
  ///
  /// - Parameters:
  ///   - text: The text to cut.
  ///   - limit: The number of tokens to keep.
  /// - Returns: The prefix.
  func prefix(of text: String, tokens limit: Int) -> String {
    String(text.prefix(max(0, limit)))
  }
}
