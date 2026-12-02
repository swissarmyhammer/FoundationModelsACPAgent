import FoundationModels
import FoundationModelsACP
import FoundationModelsRouter

/// The token count of each part of the context of a session (Testudo D228).
///
/// The end of a prompt and the end of a run send it to the client in the
/// `_meta` of their `usage_update`, as
/// `{"sah": {"contextBreakdown": [{"part": <name>, "tokens": <Int>}, ...]}}`
/// (``meta(used:)``). The items have the fixed order of ``Part``, and each
/// part is always present. The `tokens` of the items add up to the `used` of
/// the update exactly.
///
/// The measure uses the token counter of the model, and it removes the
/// parts from the transcript one at a time (``init(measuring:agentSections:with:)``).
/// Each part is the difference of two counts, so the counts of the measured
/// parts add up to the count of the whole transcript. The ``Part/other`` part
/// is the difference between `used` and that count.
///
/// The breakdown has no `attachments` part. The agent folds each resource
/// link and each embedded resource into the one text of the prompt
/// (``PromptContent/modelPrompt(from:resolver:)``), and it consumes no image.
/// So the transcript holds no attachment apart from the messages, and the
/// messages part counts the attachments.
struct ContextBreakdown: Sendable, Equatable {
  /// The `_meta` key of the object that holds the breakdown.
  static let namespaceKey = "sah"

  /// The field of the ``namespaceKey`` object that holds the array of the
  /// parts.
  static let fieldKey = "contextBreakdown"

  /// The field names of one item of the array.
  private enum Field {
    /// The name of the part.
    static let part = "part"

    /// The token count of the part.
    static let tokens = "tokens"
  }

  /// One part of the context. The order of the cases is the order on the
  /// wire, and the raw value is the name on the wire.
  enum Part: String, CaseIterable, Sendable {
    /// The instructions entry, without the agent sections: the style text,
    /// the name section, the tool mode section and the base prompt.
    case systemPrompt

    /// The tool definitions of the instructions entry.
    case toolDefinitions

    /// The agent sections of the instructions entry: the preloaded skill
    /// bodies, the user `AGENTS.md` and the project documents
    /// (``AssembledInstructions/agentSections``).
    case agentInstructions

    /// The prompts and the responses.
    case messages

    /// The tool-call entries.
    case toolCalls

    /// The tool-output entries.
    case toolOutput

    /// The difference between `used` and the count of the whole transcript.
    /// The chat template adds tokens that no entry holds, so the value is
    /// usually positive. It is negative when `used` is less than the count:
    /// `used` comes from the fill of the last generation call, and the
    /// transcript can hold entries that the call did not feed, for example
    /// the response of the call. The value is signed, so the parts always
    /// add up to `used` exactly.
    case other
  }

  /// The token count of one part.
  struct PartTokens: Sendable, Equatable {
    /// The part.
    let part: Part

    /// The tokens of the part. Only ``Part/other`` can be negative with a
    /// counter that counts each entry apart.
    let tokens: Int
  }

  /// The tokens of the instructions entry without the agent sections.
  let systemPrompt: Int

  /// The tokens of the tool definitions.
  let toolDefinitions: Int

  /// The tokens of the agent sections, at most the tokens of the
  /// instructions entry.
  let agentInstructions: Int

  /// The tokens of the prompts and the responses.
  let messages: Int

  /// The tokens of the tool-call entries.
  let toolCalls: Int

  /// The tokens of the tool-output entries.
  let toolOutput: Int

  /// The tokens of the whole transcript. The measured parts add up to it.
  let transcriptTokens: Int

  /// Measures the parts of `transcript` with `counter`.
  ///
  /// The measure removes the parts one at a time, and each part is the
  /// count before its removal minus the count after it. First the tool
  /// definitions go, then the tool outputs, then the tool calls, then the
  /// instructions entry. What is left is the messages. The agent sections
  /// take their own count out of the instructions entry, at most the whole
  /// entry, and the system prompt is the rest of it.
  ///
  /// The order of the removals sets where the tokens of the chat template
  /// go: the frame of a message goes to the part of its entry.
  ///
  /// - Parameters:
  ///   - transcript: The transcript of the session.
  ///   - sections: The agent sections of the instructions of the session.
  ///   - counter: The token counter of the model of the session.
  /// - Throws: What `counter` throws when it cannot render a transcript.
  init(measuring transcript: Transcript, agentSections sections: [String], with counter: any TokenCounter)
    throws
  {
    let count = { (entries: [Transcript.Entry]) in try counter.count(Transcript(entries: entries)) }
    let entries = Array(transcript)
    let withoutDefinitions = entries.map(Self.removingToolDefinitions)
    let withoutOutputs = withoutDefinitions.filter { !Self.isToolOutput($0) }
    let withoutCalls = withoutOutputs.filter { !Self.isToolCalls($0) }
    let withoutInstructions = withoutCalls.filter { !Self.isInstructions($0) }
    let wholeCount = try count(entries)
    let noDefinitionsCount = try count(withoutDefinitions)
    let noOutputsCount = try count(withoutOutputs)
    let noCallsCount = try count(withoutCalls)
    let messagesCount = try count(withoutInstructions)
    let instructions = noCallsCount - messagesCount
    let sectionTokens = sections.map(counter.count).reduce(0, +)
    transcriptTokens = wholeCount
    toolDefinitions = wholeCount - noDefinitionsCount
    toolOutput = noDefinitionsCount - noOutputsCount
    toolCalls = noOutputsCount - noCallsCount
    agentInstructions = min(sectionTokens, max(instructions, 0))
    systemPrompt = instructions - agentInstructions
    messages = messagesCount
  }

  /// The token count of each part, in the order of ``Part``.
  ///
  /// - Parameter used: The tokens in the context: the `used` of the
  ///   `usage_update`.
  /// - Returns: The parts. Their tokens add up to `used`.
  func parts(used: Int) -> [PartTokens] {
    Part.allCases.map { PartTokens(part: $0, tokens: tokens(of: $0, used: used)) }
  }

  /// The `_meta` object of a `usage_update` with this breakdown.
  ///
  /// - Parameter used: The `used` of the `usage_update`.
  /// - Returns: The object.
  func meta(used: Int) -> FoundationModelsACP.JSONValue {
    let items = parts(used: used).map { share in
      FoundationModelsACP.JSONValue.object([
        Field.part: .string(share.part.rawValue), Field.tokens: .number(Double(share.tokens)),
      ])
    }
    return .object([Self.namespaceKey: .object([Self.fieldKey: .array(items)])])
  }

  /// The tokens of one part.
  ///
  /// - Parameters:
  ///   - part: The part.
  ///   - used: The tokens in the context.
  /// - Returns: The tokens.
  private func tokens(of part: Part, used: Int) -> Int {
    switch part {
    case .systemPrompt: systemPrompt
    case .toolDefinitions: toolDefinitions
    case .agentInstructions: agentInstructions
    case .messages: messages
    case .toolCalls: toolCalls
    case .toolOutput: toolOutput
    case .other: used - transcriptTokens
    }
  }

  // MARK: - The removals

  /// `entry` with no tool definitions, when it is the instructions entry.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: The entry, with an empty tool definition list.
  private static func removingToolDefinitions(_ entry: Transcript.Entry) -> Transcript.Entry {
    guard case .instructions(let instructions) = entry else { return entry }
    return .instructions(
      Transcript.Instructions(
        id: instructions.id, segments: instructions.segments, toolDefinitions: []))
  }

  /// Whether `entry` is the instructions entry.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: `true` for the instructions entry.
  private static func isInstructions(_ entry: Transcript.Entry) -> Bool {
    if case .instructions = entry { return true }
    return false
  }

  /// Whether `entry` is a tool-calls entry.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: `true` for a tool-calls entry.
  private static func isToolCalls(_ entry: Transcript.Entry) -> Bool {
    if case .toolCalls = entry { return true }
    return false
  }

  /// Whether `entry` is a tool-output entry.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: `true` for a tool-output entry.
  private static func isToolOutput(_ entry: Transcript.Entry) -> Bool {
    if case .toolOutput = entry { return true }
    return false
  }
}
