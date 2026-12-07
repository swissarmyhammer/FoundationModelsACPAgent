import FoundationModelsACP

/// The chunks of the transcript search with readable text (``TranscriptReadableText``): the
/// index reads these chunks, and the snippets come from them.
///
/// `SessionSearchChunker` gives one chunk for each message, with no cut. Each entry of a chunk
/// gets its readable text:
///
/// - The title of a tool call stays the first line of the chunk, one time. A line of the
///   content that is the title again goes away.
/// - A chunk whose readable text is empty, or only the title of its tool call, goes away: it
///   would give a snippet with no text to read. Each other chunk keeps its id and its number.
enum TranscriptReadableChunks {
  /// The text between two entries of a chunk when the text between them has a line end.
  private static let entrySeparator = "\n"

  /// A part of a joined text: one entry with its range, or the text between two entries.
  private struct Part {
    /// The entry of the part, or `nil` for the text between two entries.
    let id: SessionEntry.ID?

    /// The text of the part.
    let text: String
  }

  /// The chunks with readable text.
  ///
  /// - Parameter chunks: The chunks, from `SessionSearchChunker.chunks(of:dates:)`.
  /// - Returns: The chunks with readable text.
  static func readable(_ chunks: [SessionSearchChunk]) -> [SessionSearchChunk] {
    chunks.compactMap(readableChunk(of:))
  }

  /// The parts of the text of a chunk, in order.
  ///
  /// - Parameter chunk: The chunk.
  /// - Returns: The parts: each entry with its text, and the text between the entries.
  private static func parts(of chunk: SessionSearchChunk) -> [Part] {
    var parts: [Part] = []
    let characters = Array(chunk.text)
    var cursor = 0
    for entry in chunk.entries {
      let lower = min(max(entry.range.lowerBound, cursor), characters.count)
      let upper = min(max(entry.range.upperBound, lower), characters.count)
      if lower > cursor {
        parts.append(Part(id: nil, text: String(characters[cursor..<lower])))
      }
      parts.append(Part(id: entry.id, text: String(characters[lower..<upper])))
      cursor = upper
    }
    if cursor < characters.count {
      parts.append(Part(id: nil, text: String(characters[cursor...])))
    }
    return parts
  }

  /// The readable chunk of a chunk, with its id and its number.
  ///
  /// - Parameter first: The chunk.
  /// - Returns: The readable chunk, or `nil` when it has no readable text.
  private static func readableChunk(of first: SessionSearchChunk) -> SessionSearchChunk? {
    let title = first.kind == .tool ? first.title : ""
    var text = ""
    var ranges: [SessionSearchChunk.EntryRange] = []
    var titlePending = !title.isEmpty
    var boundary = ""
    for part in parts(of: first) {
      let separator = Self.separator(at: boundary + part.text.prefix(while: \.isWhitespace))
      boundary = part.id == nil ? boundary + part.text : String(part.text.reversed().prefix(while: \.isWhitespace))
      var body = part.text
      var lines: [String] = []
      if titlePending, text.isEmpty, part.id != nil, body.hasPrefix(title) {
        let afterTitle = body.dropFirst(title.count)
        if afterTitle.isEmpty || afterTitle.first?.isWhitespace == true {
          lines.append(title)
          body = String(afterTitle)
        }
      }
      titlePending = false
      lines += TranscriptReadableText.readable(body).split(separator: "\n").map(String.init)
        .filter { title.isEmpty || $0 != title }
      guard !lines.isEmpty else {
        continue
      }
      append(
        lines.joined(separator: "\n"), of: part.id, after: separator,
        to: &text, ranges: &ranges)
    }
    guard !text.isEmpty, text != title else {
      return nil
    }
    var chunk = first
    chunk.text = text
    chunk.entries = ranges
    return chunk
  }

  /// The separator of the readable text at a boundary between two parts: a line end when the
  /// text at the boundary has a line end, else a space when it has white space or other text,
  /// else no text, so that a word that two parts share stays one word.
  ///
  /// - Parameter boundary: The text at the boundary: the white space at the end of the part
  ///   before, the text between the two entries, and the white space at the start of the part.
  /// - Returns: The separator.
  private static func separator(at boundary: String) -> String {
    if boundary.contains(where: \.isNewline) {
      return entrySeparator
    }
    return boundary.isEmpty ? "" : " "
  }

  /// Adds the text of a part to a text, with a separator before it. Two parts of one entry next
  /// to each other make one range. A part with no entry (text that no entry range of the chunk
  /// covers) gets no range.
  ///
  /// - Parameters:
  ///   - part: The text of the part.
  ///   - id: The entry of the part, or `nil`.
  ///   - separator: The text before the part (``separator(at:)``).
  ///   - text: The text.
  ///   - ranges: The ranges of the entries in the text.
  private static func append(
    _ part: String, of id: SessionEntry.ID?, after separator: String, to text: inout String,
    ranges: inout [SessionSearchChunk.EntryRange]
  ) {
    let separatorLength = text.isEmpty ? 0 : separator.count
    if !text.isEmpty {
      text += separator
    }
    let start = text.count
    text += part
    guard let id else {
      return
    }
    if let last = ranges.last, last.id == id, last.range.upperBound + separatorLength == start {
      ranges[ranges.count - 1].range = last.range.lowerBound..<text.count
    } else {
      ranges.append(SessionSearchChunk.EntryRange(id: id, range: start..<text.count))
    }
  }
}
