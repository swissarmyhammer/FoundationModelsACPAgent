import FoundationModels
import FoundationModelsACP

/// The model transcript of an imported session (D209, Q83): the FoundationModels `Transcript`
/// that the Router directory writes as the recording of the new session.
///
/// The transcript comes from the updates of an `ACPImport` reader:
///
/// - Each user message is one prompt. The text chunks of one message join with no separator.
/// - The agent messages and the tool calls after a prompt are one response. Each agent message
///   and each tool call is one paragraph of the response.
/// - A tool call is a short text: `Tool <title>: <status>`, then its content on the next lines:
///   the diff of an edit as a unified diff (``ImportedDiff``), then its text output. The content
///   is cut at ``outputLimit`` bytes. A cut content ends with a mark that tells the model the kept
///   and the full size.
/// - A thought of the agent is not in the transcript.
/// - An image is one line with its type: `[image: <type>]`.
/// - The other updates (plans, compactions, the state of the session) are not in the
///   transcript.
///
/// The transcript has no instructions entry. The restore of the new session gives the
/// instructions of its agent, and Router then puts them first in the model transcript.
enum ImportedTranscript {
  /// The most bytes of the content of a tool call (its diff and its text output) that the
  /// transcript keeps: 4 KB. The source of the number is the decision D209, the part about the
  /// model history (Q83). The retained history of the new session keeps the full content.
  ///
  /// The limit is not a token budget: a copy has no model. The new session gets its model when it
  /// opens, and the `ToolContext` of a call that copies is the context of the calling session.
  static let outputLimit = 4096

  /// The text between two paragraphs of a response.
  static let paragraphSeparator = "\n\n"

  /// Makes the transcript of the updates of a reader.
  ///
  /// - Parameter updates: The updates of the source session, in the order of the file.
  /// - Returns: The transcript: a prompt for each user message, and a response for the agent
  ///   messages and the tool calls of each turn.
  static func make(from updates: [SessionUpdate]) -> Transcript {
    var builder = ImportedTranscriptBuilder()
    for update in updates {
      builder.add(update)
    }
    return Transcript(entries: builder.finishedEntries())
  }

  /// The text of an image: one line with its type.
  ///
  /// - Parameter image: The image.
  /// - Returns: The line, for example `[image: image/png]`.
  static func line(of image: ImageContent) -> String {
    "[image: \(image.mimeType.rawValue)]"
  }

  /// The mark of an unknown kind of content block or of tool call content. The transcript leaves
  /// nothing out with no mark (card ^0apddfw).
  static let unknownContentMark = "[content: unknown]"

  /// The text of a content of a tool call in the transcript: the text of a content block, the
  /// unified diff of a diff, and a mark for a terminal. A terminal content is a reference to a
  /// terminal and holds no output, so the mark names the terminal only.
  ///
  /// - Parameter content: The content of the tool call.
  /// - Returns: The text. Each kind of content has a text or a mark.
  static func text(of content: ToolCallContent) -> String {
    switch content {
    case .content(let block):
      text(of: block.content)
    case .diff(let diff):
      ImportedDiff.text(of: diff)
    case .terminal(let terminal):
      "[terminal: \(terminal.terminalId.rawValue)]"
    case .unknown:
      unknownContentMark
    }
  }

  /// The text of a content block in the transcript: the text of a text block, the text of an
  /// embedded text resource, and one line with the type or the address for each other block:
  /// `[image: <type>]`, `[audio: <type>]`, `[resource: <uri>]`. The text of an embedded text
  /// resource is a text of the user or of the agent, so it is not cut: only the content of a
  /// tool call is cut (``cut(_:)``).
  ///
  /// - Parameter block: The content block.
  /// - Returns: The text. Each kind of block has a text or a mark.
  static func text(of block: ContentBlock) -> String {
    switch block {
    case .text(let text):
      text.text
    case .image(let image):
      line(of: image)
    case .audio(let audio):
      "[audio: \(audio.mimeType.rawValue)]"
    case .resourceLink(let link):
      "[resource: \(link.uri)]"
    case .resource(let embedded):
      text(of: embedded)
    case .unknown:
      unknownContentMark
    }
  }

  /// The text of an embedded resource: its text when it is a text resource, else the line with
  /// its address.
  ///
  /// - Parameter embedded: The embedded resource.
  /// - Returns: The text, or `[resource: <uri>]`, or the mark of unknown content when the
  ///   resource has no address.
  private static func text(of embedded: EmbeddedResource) -> String {
    guard case .object(let fields) = embedded.resource else { return unknownContentMark }
    if case .string(let text)? = fields["text"] { return text }
    guard case .string(let uri)? = fields["uri"] else { return unknownContentMark }
    return "[resource: \(uri)]"
  }

  /// The start of a text, cut at ``outputLimit`` bytes of UTF-8 on the edge of a character, with
  /// a mark of the cut. The mark has the form of the mark that the Router puts on a capped tool
  /// output.
  ///
  /// - Parameter text: The text.
  /// - Returns: The text when it is short enough, else its longest start that holds at most
  ///   ``outputLimit`` bytes and the mark, for example `… [truncated: 4096 of 8192 bytes]`.
  static func cut(_ text: String) -> String {
    let fullSize = text.utf8.count
    guard fullSize > outputLimit else { return text }
    var kept = ""
    var keptSize = 0
    for character in text {
      let nextSize = keptSize + character.utf8.count
      guard nextSize <= outputLimit else { break }
      kept.append(character)
      keptSize = nextSize
    }
    return "\(kept)… [truncated: \(keptSize) of \(fullSize) bytes]"
  }
}

/// The state of ``ImportedTranscript/make(from:)`` while it reads the updates.
private struct ImportedTranscriptBuilder {
  /// One paragraph of the response of the open turn.
  private enum Paragraph {
    /// The text of one agent message.
    case message(id: String, text: String)

    /// One tool call, by its id.
    case toolCall(id: String)
  }

  /// One tool call of the open turn.
  private struct ToolCall {
    /// The title of the call.
    var title = ""

    /// The status of the call, as it crosses the wire.
    var status = ToolCallStatus.pending.wireValue

    /// The text of the content of the call, one part for each content: the content of its last
    /// change, then the content chunks after that change.
    var content: [String] = []

    /// The short text of the call in the response.
    var text: String {
      let header = "Tool \(title): \(status)"
      let body = ImportedTranscript.cut(content.joined(separator: "\n"))
      return body.isEmpty ? header : header + "\n" + body
    }
  }

  /// The finished entries of the transcript, in order.
  private var entries: [Transcript.Entry] = []

  /// The id and the text of the user message that the open prompt holds, or `nil` when no
  /// prompt is open.
  private var prompt: (id: String, text: String)?

  /// The paragraphs of the response of the open turn, in order.
  private var paragraphs: [Paragraph] = []

  /// The tool calls of the open turn, by their id.
  private var toolCalls: [String: ToolCall] = [:]

  /// Reads one update.
  ///
  /// - Parameter update: The update.
  mutating func add(_ update: SessionUpdate) {
    switch update {
    case .userMessageChunk(let chunk):
      addUser(chunk)
    case .agentMessageChunk(let chunk):
      addAgent(chunk)
    case .toolCallUpdate(let call):
      addToolCall(call)
    case .toolCallContentChunk(let chunk):
      addToolOutput(chunk)
    case .agentThoughtChunk, .agentThought, .userMessage, .agentMessage, .stateUpdate,
      .terminalUpdate, .terminalOutputChunk, .planUpdate, .availableCommandsUpdate,
      .configOptionUpdate, .sessionInfoUpdate, .usageUpdate, .notice, .compactionUpdate,
      .compactionSummaryChunk, .subagentUpdate, .sessionMessage, .sessionMessageChunk, .unknown:
      // The model transcript holds no thought (Q83), and no plan, compaction or state of the
      // session. The readers of `ACPImport` give each message as chunks, never as a whole
      // message.
      break
    }
  }

  /// The entries of the transcript, with the open turn closed.
  ///
  /// - Returns: The entries.
  mutating func finishedEntries() -> [Transcript.Entry] {
    closePrompt()
    closeResponse()
    return entries
  }

  /// Reads a chunk of a user message. A chunk of a new message closes the open turn.
  ///
  /// - Parameter chunk: The chunk.
  private mutating func addUser(_ chunk: ContentChunk) {
    let text = ImportedTranscript.text(of: chunk.content)
    let id = chunk.messageId.rawValue
    guard let open = prompt, open.id == id else {
      closePrompt()
      closeResponse()
      prompt = (id, text)
      return
    }
    prompt = (id, Self.joined(open.text, text, isLine: Self.isLine(chunk.content)))
  }

  /// Reads a chunk of an agent message: the text adds to the paragraph of its message.
  ///
  /// - Parameter chunk: The chunk.
  private mutating func addAgent(_ chunk: ContentChunk) {
    let text = ImportedTranscript.text(of: chunk.content)
    closePrompt()
    let id = chunk.messageId.rawValue
    if case .message(let openID, let openText) = paragraphs.last, openID == id {
      paragraphs[paragraphs.count - 1] = .message(
        id: id, text: Self.joined(openText, text, isLine: Self.isLine(chunk.content)))
      return
    }
    paragraphs.append(.message(id: id, text: text))
  }

  /// Reads a change of a tool call: a new call is a paragraph of the response, and a known
  /// call takes its new title, its new status and its new content. A new content replaces the
  /// content of the call, as in ACP.
  ///
  /// - Parameter update: The change.
  private mutating func addToolCall(_ update: ToolCallUpdate) {
    closePrompt()
    let id = update.toolCallId.rawValue
    var call = openCall(id)
    if case .value(let title) = update.title { call.title = title }
    if case .value(let status) = update.status { call.status = status.wireValue }
    if case .value(let content) = update.content {
      call.content = content.map(ImportedTranscript.text(of:))
    }
    toolCalls[id] = call
  }

  /// Reads a content chunk of a tool call: its text adds to the content of the call.
  ///
  /// - Parameter chunk: The content chunk.
  private mutating func addToolOutput(_ chunk: ToolCallContentChunk) {
    let text = ImportedTranscript.text(of: chunk.content)
    closePrompt()
    let id = chunk.toolCallId.rawValue
    var call = openCall(id)
    call.content.append(text)
    toolCalls[id] = call
  }

  /// The tool call with an id in the open turn. A new call starts a paragraph.
  ///
  /// - Parameter id: The id of the call.
  /// - Returns: The call.
  private mutating func openCall(_ id: String) -> ToolCall {
    if let call = toolCalls[id] { return call }
    paragraphs.append(.toolCall(id: id))
    return ToolCall()
  }

  /// Puts the open prompt in the entries.
  private mutating func closePrompt() {
    guard let open = prompt else { return }
    entries.append(.prompt(Transcript.Prompt(segments: [Self.segment(open.text)])))
    prompt = nil
  }

  /// Puts the response of the open turn in the entries, when the turn has a paragraph.
  private mutating func closeResponse() {
    defer {
      paragraphs = []
      toolCalls = [:]
    }
    let texts = paragraphs.map { paragraph in
      switch paragraph {
      case .message(_, let text): text
      case .toolCall(let id): toolCalls[id]?.text ?? ""
      }
    }
    guard !texts.isEmpty else { return }
    entries.append(
      .response(
        Transcript.Response(
          segments: [Self.segment(texts.joined(separator: ImportedTranscript.paragraphSeparator))])))
  }

  /// One text segment.
  ///
  /// - Parameter text: The text.
  /// - Returns: The segment.
  private static func segment(_ text: String) -> Transcript.Segment {
    .text(Transcript.TextSegment(content: text))
  }

  /// True when the text of a content block is a line of its own: each block except a text block
  /// (an image, an audio block, a resource and an unknown block give a mark or a line).
  ///
  /// - Parameter block: The block.
  /// - Returns: True for a block that is not a text block.
  private static func isLine(_ block: ContentBlock) -> Bool {
    guard case .text = block else { return true }
    return false
  }

  /// Two texts of one message, joined. A line of its own starts on a new line.
  ///
  /// - Parameters:
  ///   - first: The text before.
  ///   - second: The text after.
  ///   - isLine: True when `second` is a line of its own.
  /// - Returns: The joined text.
  private static func joined(_ first: String, _ second: String, isLine: Bool) -> String {
    guard isLine, !first.isEmpty, !first.hasSuffix("\n") else { return first + second }
    return first + "\n" + second
  }
}
