import FoundationModelsACP

/// The chunks of the transcript search with readable text (``TranscriptReadableText``): the
/// index reads these chunks, and the snippets come from them.
///
/// `SessionSearchChunker` cuts a long entry into chunks of at most
/// `SessionSearchChunker.maximumChunkLength` characters, and the cut can be in the middle of
/// JSON. Thus the chunks of one entry first join again (``groups(of:)``). Then each entry of a
/// group gets its readable text, and the group is cut again with the rules of the chunker.
///
/// - The title of a tool call stays the first line of its first chunk, one time. A line of the
///   content that is the title again goes away.
/// - A chunk whose readable text is empty, or only the title of its tool call, goes away: it
///   would give a snippet with no text to read.
/// - The chunks get new ordinals, from 0, in the order of the transcript.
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
    var result: [SessionSearchChunk] = []
    for group in groups(of: chunks) {
      for var chunk in readablePieces(of: group) {
        chunk.ordinal = result.count
        result.append(chunk)
      }
    }
    return result
  }

  /// The chunks in groups: the chunks that the chunker cut from one text are one group.
  ///
  /// A chunk continues the chunk before it when the two have the same turn, kind, author and
  /// title, and the last entry of the chunk before it runs to its end and is the first entry of
  /// the chunk, from its start.
  ///
  /// - Parameter chunks: The chunks.
  /// - Returns: The groups, in order.
  static func groups(of chunks: [SessionSearchChunk]) -> [[SessionSearchChunk]] {
    var groups: [[SessionSearchChunk]] = []
    for chunk in chunks {
      if let previous = groups.last?.last, continues(chunk, after: previous) {
        groups[groups.count - 1].append(chunk)
      } else {
        groups.append([chunk])
      }
    }
    return groups
  }

  /// Tells whether a chunk continues the text of the chunk before it.
  ///
  /// - Parameters:
  ///   - chunk: The chunk.
  ///   - previous: The chunk before it.
  /// - Returns: True when the chunker cut the two from one text.
  private static func continues(_ chunk: SessionSearchChunk, after previous: SessionSearchChunk)
    -> Bool
  {
    guard chunk.turn == previous.turn, chunk.kind == previous.kind,
      chunk.author == previous.author, chunk.title == previous.title,
      let last = previous.entries.last, let first = chunk.entries.first
    else {
      return false
    }
    return last.id == first.id && last.range.upperBound == previous.text.count
      && first.range.lowerBound == 0
  }

  /// The text that the chunker removed at the cut after a chunk.
  ///
  /// The chunker cuts at the last line end of its window, else at the last space, else at the
  /// limit with no character removed. A chunk with a line end after its first character had a
  /// line end in the window, so the cut was at a line end. A chunk of the full length with no
  /// white space after its first character was cut at the limit. Else the cut was at a space or
  /// at the only line end of the window: a space keeps the two sides apart in each case, also in
  /// JSON.
  ///
  /// - Parameter chunk: The chunk before the cut.
  /// - Returns: The removed text.
  private static func cutSeparator(after chunk: SessionSearchChunk) -> String {
    let rest = chunk.text.dropFirst()
    if rest.contains(where: \.isNewline) {
      return "\n"
    }
    if chunk.text.count >= SessionSearchChunker.maximumChunkLength,
      !rest.contains(where: \.isWhitespace)
    {
      return ""
    }
    return " "
  }

  /// The parts of the joined text of a group, in order.
  ///
  /// - Parameter group: The chunks of the group.
  /// - Returns: The parts: each entry with its text, and the text between the entries.
  private static func parts(of group: [SessionSearchChunk]) -> [Part] {
    var parts: [Part] = []
    for (place, chunk) in group.enumerated() {
      let characters = Array(chunk.text)
      var cursor = 0
      for (entryPlace, entry) in chunk.entries.enumerated() {
        let lower = min(max(entry.range.lowerBound, cursor), characters.count)
        let upper = min(max(entry.range.upperBound, lower), characters.count)
        if lower > cursor {
          parts.append(Part(id: nil, text: String(characters[cursor..<lower])))
        }
        var text = String(characters[lower..<upper])
        if place > 0, entryPlace == 0, let last = parts.last, last.id == entry.id {
          text = last.text + cutSeparator(after: group[place - 1]) + text
          parts.removeLast()
        }
        parts.append(Part(id: entry.id, text: text))
        cursor = upper
      }
      if cursor < characters.count {
        parts.append(Part(id: nil, text: String(characters[cursor...])))
      }
    }
    return parts
  }

  /// The readable chunks of a group.
  ///
  /// - Parameter group: The chunks of the group. It is not empty.
  /// - Returns: The chunks, each with the ordinal 0.
  private static func readablePieces(of group: [SessionSearchChunk]) -> [SessionSearchChunk] {
    guard let first = group.first else {
      return []
    }
    let title = first.kind == .tool ? first.title : ""
    var text = ""
    var ranges: [SessionSearchChunk.EntryRange] = []
    var titlePending = !title.isEmpty
    var boundary = ""
    for part in parts(of: group) {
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
      return []
    }
    return split(Array(text), ranges: ranges).map { piece in
      SessionSearchChunk(
        turn: first.turn, ordinal: 0, kind: first.kind, author: first.author, date: first.date,
        title: first.title, text: piece.text, entries: piece.ranges)
    }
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

  /// Splits a text into pieces of at most `SessionSearchChunker.maximumChunkLength`
  /// characters, with the rules of the chunker: a cut is at the last line end in the limit, else
  /// at the last space, else at the limit. The line end or the space at a cut is in no piece.
  ///
  /// - Parameters:
  ///   - characters: The characters of the text.
  ///   - ranges: The ranges of the entries in the text.
  /// - Returns: The pieces with the ranges of their entries.
  private static func split(_ characters: [Character], ranges: [SessionSearchChunk.EntryRange])
    -> [(text: String, ranges: [SessionSearchChunk.EntryRange])]
  {
    let limit = SessionSearchChunker.maximumChunkLength
    var pieces: [Range<Int>] = []
    var start = 0
    while characters.count - start > limit {
      let window = (start + 1)...(start + limit)
      if let cut = window.reversed().first(where: { characters[$0].isNewline })
        ?? window.reversed().first(where: { characters[$0] == " " })
      {
        pieces.append(start..<cut)
        start = cut + 1
      } else {
        pieces.append(start..<(start + limit))
        start += limit
      }
    }
    pieces.append(start..<characters.count)
    return pieces.map { piece in
      let pieceRanges = ranges.compactMap { entry -> SessionSearchChunk.EntryRange? in
        let lower = max(entry.range.lowerBound, piece.lowerBound)
        let upper = min(entry.range.upperBound, piece.upperBound)
        guard lower < upper else {
          return nil
        }
        return SessionSearchChunk.EntryRange(
          id: entry.id, range: (lower - piece.lowerBound)..<(upper - piece.lowerBound))
      }
      return (String(characters[piece]), pieceRanges)
    }
  }
}
