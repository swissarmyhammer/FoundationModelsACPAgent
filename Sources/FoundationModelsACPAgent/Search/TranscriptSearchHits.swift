import Foundation
import FoundationModelsACP
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool

extension SearchHit where Item == TranscriptSearchItem {
  /// The hit of the session search of one match of the registry (D207 (c) (3)). It has no score:
  /// the order of the hits is the result.
  ///
  /// The snippet is the snippet of the registry: a part of the long text of the item around the
  /// most words of the query, with the ranges of the matched words. A chunk gives the wire id of
  /// the entry that holds the first matched word, or the start of the snippet when no word
  /// matches, and the number of its message. A session item gives a hit of the kind `session`
  /// with no entry id. An external item is never the hit of a session result, because its id is
  /// the id of no session of the directory. Its hit is of the kind `session`.
  ///
  /// The hit gives the metadata keys that the match of the registry matched
  /// (`SearchHit.matchedKeys`), so a client can tell why the session matched.
  var sessionSearchHit: SessionSearchHit {
    let snippet = snippet.map(TranscriptHitSnippet.init) ?? TranscriptHitSnippet.empty
    switch item.content {
    case .chunk(let chunk):
      let titleLength = block.count - chunk.text.count
      return SessionSearchHit(
        entryID: Self.entry(of: chunk, at: snippet.anchor - titleLength)?.searchHitID,
        kind: Self.kind(of: chunk.kind), author: chunk.author, date: chunk.date,
        snippet: snippet.text, ranges: snippet.ranges, terms: snippet.terms,
        messageNumber: chunk.number, matchedKeys: matchedKeys)
    case .session:
      return SessionSearchHit(
        entryID: nil, kind: .session, author: nil, date: nil, snippet: snippet.text,
        ranges: snippet.ranges, terms: snippet.terms, matchedKeys: matchedKeys)
    case .external(let summary):
      return SessionSearchHit(
        entryID: nil, kind: .session, author: nil, date: summary.lastDate, snippet: snippet.text,
        ranges: snippet.ranges, terms: snippet.terms, matchedKeys: matchedKeys)
    }
  }

  /// The entry of a chunk that holds an offset of its text: the last entry that starts at or
  /// before the offset, or the first entry.
  ///
  /// - Parameters:
  ///   - chunk: The chunk.
  ///   - offset: The offset in the text of the chunk.
  /// - Returns: The id of the entry, or `nil` when the chunk has no entry.
  private static func entry(of chunk: SessionSearchChunk, at offset: Int) -> SessionEntry.ID? {
    (chunk.entries.last { $0.range.lowerBound <= offset } ?? chunk.entries.first)?.id
  }

  /// The kind of a hit of a chunk.
  ///
  /// - Parameter kind: The kind of the chunk.
  /// - Returns: The kind of the hit.
  static func kind(of kind: SessionSearchChunk.Kind) -> SessionSearchHit.Kind {
    switch kind {
    case .user: .user
    case .agent: .agent
    case .message: .message
    case .tool: .tool
    case .plan: .plan
    case .thought: .thought
    }
  }
}

/// The parts of a snippet of the registry that a hit of the session search gives.
private struct TranscriptHitSnippet {
  /// The snippet of a hit with no snippet.
  static let empty = TranscriptHitSnippet(text: "", start: 0, ranges: [])

  /// The text of the snippet.
  let text: String

  /// The offset of the snippet in the long text of the item, in characters.
  let start: Int

  /// The matched words, as ranges of character offsets in ``text``.
  let ranges: [Range<Int>]

  /// Makes the parts of a snippet of the registry.
  ///
  /// - Parameter snippet: The snippet.
  init(_ snippet: SearchSnippet) {
    self.init(text: snippet.text, start: snippet.start, ranges: snippet.ranges)
  }

  /// Makes the parts of a snippet.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - start: The offset of the snippet in its source text.
  ///   - ranges: The matched words.
  private init(text: String, start: Int, ranges: [Range<Int>]) {
    self.text = text
    self.start = start
    self.ranges = ranges
  }

  /// The offset in the long text of the first matched word, or of the snippet start when no
  /// word matches.
  var anchor: Int {
    start + (ranges.first?.lowerBound ?? 0)
  }

  /// The matched words as the text writes them, each one time, in the order of the text.
  var terms: [String] {
    let characters = Array(text)
    var terms: [String] = []
    for range in ranges where range.upperBound <= characters.count {
      let term = String(characters[range])
      if !terms.contains(term) {
        terms.append(term)
      }
    }
    return terms
  }
}
