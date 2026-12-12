import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool

/// One item of the catalog of the transcript search (D207 (b) (1)): a chunk of the transcript of
/// a session, or a session itself.
///
/// The `MetadataSearcher` of the registry reads two kinds of text of each item (`QUERY.md` of the
/// registry, "Short metadata and long text"): the short metadata of ``searchMetadata``, which the
/// trigram signal and the terms of a query read, and the long text (the `description` and
/// ``renderBody(from:)``), which BM25 and the embedding read. The registry decides what matches.
///
/// - A **chunk item** holds one chunk of `SessionSearchChunker` of FoundationModelsACP: one
///   message. Its id is `<session key>/<message number>`. Its body is the text of the chunk, with
///   the title of a tool call as its first line. Its metadata is `from` (the kind), `author`,
///   `created` and `updated` (the date of the chunk), and the reference to its session with the
///   role `parent`. It takes the keys of ``keysFromParent`` from its session.
/// - A **session item** holds the facts of one session (``TranscriptSessionMetadata``). Its id
///   is `<session key>`, the id of the parent reference of its chunk items, so the registry puts
///   it in the group of its chunks. Its metadata is the facts of the session. Its long text is
///   the recap (its `description`) and the last summary.
/// - An **external item** holds one typed session of another agent, such as Claude Code or Codex,
///   as the index of the external sessions gives it (D212, design section 5.2). Its id is
///   `external:<source>/<id>`. Its metadata is `name` (the title) and the dates. Its long text is
///   the first prompt, the last prompt, the folder and the branch. The item holds no text of a
///   turn, and no item reads a session file.
///
/// The session key is the session id with each "%" and each "/" in the percent form
/// (``sessionKey(of:)``), so it holds no "/" (^8qsp7hb). Thus the ids are unique for each session
/// id string: a session item id holds no "/", and a chunk item id holds one "/", after its
/// session key and before its message number. The text before the first "/" of a chunk item id
/// is its session key. The id of an external item starts with `external:`. No session of the
/// session directory has such an id, so an external item is never a session result.
public struct TranscriptSearchItem: SearchableMetadata, Codable, Hashable {
  /// What an item holds.
  public enum Content: Hashable, Sendable {
    /// A chunk of the transcript of the session.
    case chunk(SessionSearchChunk)

    /// The facts of the session.
    case session(TranscriptSessionMetadata)

    /// A typed session of another agent, as the index of the external sessions gives it.
    case external(ExternalSessionSummary)

    /// Hashes the content. `ExternalSessionSummary` is not `Hashable`, so an external content
    /// hashes the source and the id of its session and its index fields. Two equal contents
    /// have equal hashes, because the equality compares each fact of the summary.
    ///
    /// - Parameter hasher: The hasher.
    public func hash(into hasher: inout Hasher) {
      switch self {
      case .chunk(let chunk):
        hasher.combine(0)
        hasher.combine(chunk)
      case .session(let metadata):
        hasher.combine(1)
        hasher.combine(metadata)
      case .external(let summary):
        hasher.combine(2)
        hasher.combine(summary.id)
        for field in TranscriptSearchItem.externalFields(of: summary) {
          hasher.combine(field.text)
        }
      }
    }
  }

  /// The noun of the session item, as the references of the chunk items name their parent.
  static let sessionNoun = "session"

  /// The text at the start of the id of an external item.
  static let externalIDPrefix = "external:"

  /// The text between the session key and the message number in the id of a chunk item, and
  /// between the source and the id in the id of an external item.
  private static let idSeparator = "/"

  /// The percent form of each character that a session key does not hold, in the order of the
  /// replacement: "%" first, so the percent form of "/" is not changed again.
  private static let sessionKeyEscapes = [("%", "%25"), ("/", "%2F")]

  /// The metadata keys that a chunk item takes from its session when it does not have them
  /// itself (decision B5 of the Multitool card ^3szpszn): the tags, the folder, the keys of the
  /// agent (`agent`, `agent.id` and `agent.name`) and the Trash state. A chunk has its own
  /// `created` and `updated`: `after:` and `before:` test the date of the message, and a message
  /// with no date has none.
  public static let keysFromParent: Set<String> = TranscriptSearchKey.agentKeys.union([
    SearchMetadata.Key.tags, TranscriptSearchKey.folder, SearchMetadata.Key.trashed,
  ])

  /// The text between two lines of a block.
  private static let lineSeparator = "\n"

  /// The id of the item: `<session key>/<message number>` for a chunk item, `<session key>` for a
  /// session item, and `external:<source>/<id>` for an external item. The ids are unique in one
  /// catalog, for each session id string.
  public let id: String

  /// The session of the item.
  public let sessionId: SessionId

  /// What the item holds.
  public let content: Content

  /// Makes the chunk item of one chunk of the transcript of a session.
  ///
  /// - Parameters:
  ///   - chunk: The chunk, from `SessionSearchChunker.chunks(of:dates:)`.
  ///   - session: The session of the transcript.
  public init(chunk: SessionSearchChunk, session: SessionId) {
    id = "\(Self.sessionKey(of: session))\(Self.idSeparator)\(chunk.number)"
    sessionId = session
    content = .chunk(chunk)
  }

  /// Makes the session item of a session.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - metadata: The facts of the session.
  public init(session: SessionId, metadata: TranscriptSessionMetadata) {
    id = Self.sessionKey(of: session)
    sessionId = session
    content = .session(metadata)
  }

  /// Makes the external item of a session of another agent.
  ///
  /// - Parameter summary: The session, as the index of the external sessions gives it.
  public init(external summary: ExternalSessionSummary) {
    id = Self.externalID(of: summary.id)
    sessionId = SessionId(rawValue: id)
    content = .external(summary)
  }

  /// The id of the external item of a session of another agent: `external:<source>/<id>`.
  ///
  /// - Parameter session: The source and the id of the session.
  /// - Returns: The id.
  static func externalID(of session: ExternalSessionID) -> String {
    "\(externalIDPrefix)\(session.source)\(idSeparator)\(session.sourceID)"
  }

  /// The key of a session in the ids of its items, and in the reference of its chunk items to
  /// it: the session id with each "%" and each "/" in the percent form. A ULID holds neither, so
  /// the key of a session of the server is its ULID text.
  ///
  /// - Parameter session: The session.
  /// - Returns: The key.
  static func sessionKey(of session: SessionId) -> String {
    sessionKeyEscapes.reduce(session.rawValue) { key, escape in
      key.replacingOccurrences(of: escape.0, with: escape.1)
    }
  }

  /// The session key of the item with an id: the text before the first "/" of a chunk item id,
  /// or the whole id of a session item. An external item has no session key.
  ///
  /// - Parameter id: The id of an item.
  /// - Returns: The session key, or `nil` for an external item.
  static func sessionKey(ofItemID id: String) -> String? {
    guard !id.hasPrefix(externalIDPrefix) else {
      return nil
    }
    return String(id.prefix { String($0) != idSeparator })
  }

  /// The reference of a chunk item to its session, with the role `parent`.
  ///
  /// - Parameter session: The session.
  /// - Returns: The reference.
  static func parentReference(to session: SessionId) -> MetadataReference {
    MetadataReference(
      noun: Self.sessionNoun, id: sessionKey(of: session),
      role: MetadataReference.Role.parent)
  }

  /// The metadata of the item (D207 (b) (1)). See the description of the type for each kind.
  public var searchMetadata: SearchMetadata {
    switch content {
    case .chunk(let chunk):
      return SearchMetadata(
        [
          TranscriptSearchKey.from: .text(chunk.kind.rawValue),
          TranscriptSearchKey.author: chunk.author.map(MetadataValue.text) ?? .null,
          SearchMetadata.Key.created: chunk.date.map(MetadataValue.date) ?? .null,
          SearchMetadata.Key.updated: chunk.date.map(MetadataValue.date) ?? .null,
        ], references: [Self.parentReference(to: sessionId)])
    case .session(let metadata):
      return metadata.searchMetadata
    case .external(let summary):
      return SearchMetadata([
        SearchMetadata.Key.name: summary.title.map(MetadataValue.text) ?? .null,
        SearchMetadata.Key.created: summary.firstDate.map(MetadataValue.date) ?? .null,
        SearchMetadata.Key.updated: summary.lastDate.map(MetadataValue.date) ?? .null,
      ])
    }
  }

  /// The body of the item, which the registry reads with the `description` as the long text:
  /// the block of a chunk, the last summary of a session (its recap is its `description`), and
  /// the first prompt, the last prompt, the folder and the branch of an external session, one on
  /// each line.
  ///
  /// - Parameter block: The block of the item.
  /// - Returns: The body, or `nil` for an item with no body.
  public func renderBody(from block: String) -> String? {
    switch content {
    case .chunk:
      return block
    case .session(let metadata):
      return metadata.lastSummary.flatMap { $0.isEmpty ? nil : $0 }
    case .external(let summary):
      let lines = Self.externalFields(of: summary).dropFirst().map(\.text).filter { !$0.isEmpty }
      return lines.isEmpty ? nil : lines.joined(separator: Self.lineSeparator)
    }
  }

  /// Renders the item to the text of its search surface: the text of a chunk, with the title of
  /// a tool call as its first line, the facts of a session, one on each line, or the index
  /// fields of a session of another agent, one on each line.
  ///
  /// - Returns: The block.
  public func renderBlock() -> String {
    switch content {
    case .chunk(let chunk):
      return Self.block(of: chunk)
    case .session(let metadata):
      return metadata.blockLines.joined(separator: Self.lineSeparator)
    case .external(let summary):
      return Self.externalFields(of: summary).map(\.text).joined(separator: Self.lineSeparator)
    }
  }

  /// The index fields of a session of another agent, in the order of the lines of its block:
  /// the title, the first prompt, the last prompt, the folder and the branch. A field that the
  /// session does not have is an empty text, so each field always has the same line.
  ///
  /// - Parameter summary: The session.
  /// - Returns: The name of each field, as ``ExternalSessionQueryResult/field`` gives it, with
  ///   its text.
  static func externalFields(of summary: ExternalSessionSummary) -> [(name: String, text: String)]
  {
    [
      (ExternalSessionQueryResult.titleField, summary.title ?? ""),
      (ExternalSessionQueryResult.firstPromptField, summary.firstPrompt ?? ""),
      (ExternalSessionQueryResult.lastPromptField, summary.lastPrompt ?? ""),
      (ExternalSessionQueryResult.folderField, summary.cwd?.path ?? ""),
      (ExternalSessionQueryResult.branchField, summary.gitBranch ?? ""),
    ]
  }

  /// The block of a chunk: its text, with the title of a tool call as its first line. The first
  /// piece of a tool call holds its title as its first line already. A later piece of a long tool
  /// call does not, so its block gets the title.
  ///
  /// - Parameter chunk: The chunk.
  /// - Returns: The block.
  private static func block(of chunk: SessionSearchChunk) -> String {
    let firstLine = chunk.text.prefix { !$0.isNewline }
    guard chunk.kind == .tool, !chunk.title.isEmpty, firstLine != chunk.title else {
      return chunk.text
    }
    return chunk.title + lineSeparator + chunk.text
  }

  // MARK: - Coding

  /// The keys of the coded form. The id is not coded: the decode makes it again from the session
  /// and the content.
  private enum CodingKeys: String, CodingKey {
    /// The session id.
    case sessionId
    /// The chunk of a chunk item.
    case chunk
    /// The facts of a session item.
    case session
    /// The session of another agent of an external item.
    case external
  }

  /// Decodes an item from the form that ``encode(to:)`` writes.
  ///
  /// - Parameter decoder: The decoder.
  /// - Throws: `DecodingError` when the form has no chunk, no facts and no external session, or
  ///   when a chunk does not read.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if let summary = try container.decodeIfPresent(ExternalSessionSummary.self, forKey: .external) {
      self.init(external: summary)
      return
    }
    let session = try container.decode(SessionId.self, forKey: .sessionId)
    if let chunk = try container.decodeIfPresent(CodedChunk.self, forKey: .chunk) {
      self.init(chunk: try chunk.chunk(codingPath: container.codingPath), session: session)
      return
    }
    guard
      let metadata = try container.decodeIfPresent(TranscriptSessionMetadata.self, forKey: .session)
    else {
      throw DecodingError.dataCorruptedError(
        forKey: .session, in: container,
        debugDescription: "A transcript search item holds no chunk and no session facts.")
    }
    self.init(session: session, metadata: metadata)
  }

  /// Encodes the session and the content of the item.
  ///
  /// - Parameter encoder: The encoder.
  /// - Throws: Whatever the encoder throws.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(sessionId, forKey: .sessionId)
    switch content {
    case .chunk(let chunk):
      try container.encode(CodedChunk(chunk), forKey: .chunk)
    case .session(let metadata):
      try container.encode(metadata, forKey: .session)
    case .external(let summary):
      try container.encode(summary, forKey: .external)
    }
  }
}

/// The coded form of a `SessionSearchChunk`: the kind as its raw value, and each entry id as its
/// text form (`SessionEntry.ID.searchHitID`) with the bounds of its range.
///
/// An entry with no wire id has no text form, because its position can name another entry after
/// a replay. The coded form holds no range for it. An index of an earlier version can hold such
/// an entry as `position:<n>`: the read leaves that range out, and does not give it as a hit.
private struct CodedChunk: Codable {
  /// The start of the text form of an entry with no wire id, which an earlier version wrote.
  static let earlierUnidentifiedPrefix = "position:"

  /// The coded form of one entry of a chunk with its range.
  struct CodedEntryRange: Codable {
    /// The text form of the entry id.
    let entry: String
    /// The lower bound of the range, in characters.
    let lower: Int
    /// The upper bound of the range, in characters.
    let upper: Int
  }

  /// The text form of the entry id of the message of the chunk
  /// (`SessionEntry.ID.searchHitID`), or `nil` for an entry with no text form.
  let id: String?
  /// The position of an entry with no text form (`SessionEntry.ID.unidentified(position:)`),
  /// or `nil` for each other entry.
  let unidentifiedPosition: Int?
  /// The message number of the chunk in the session.
  let number: Int
  /// The turn of the chunk.
  let turn: Int
  /// The raw value of the kind of the chunk.
  let kind: String
  /// The sender of a message from another session, or `nil`.
  let author: String?
  /// The date of the chunk, or `nil`.
  let date: Date?
  /// The title of a tool call.
  let title: String
  /// The text of the chunk.
  let text: String
  /// The entries of the chunk with their ranges.
  let entries: [CodedEntryRange]

  /// Makes the coded form of a chunk.
  ///
  /// - Parameter chunk: The chunk.
  init(_ chunk: SessionSearchChunk) {
    switch chunk.id {
    case .unidentified(let position):
      id = nil
      unidentifiedPosition = position
    default:
      id = chunk.id.searchHitID
      unidentifiedPosition = nil
    }
    number = chunk.number
    turn = chunk.turn
    kind = chunk.kind.rawValue
    author = chunk.author
    date = chunk.date
    title = chunk.title
    text = chunk.text
    entries = chunk.entries.compactMap { range in
      range.id.searchHitID.map { entry in
        CodedEntryRange(entry: entry, lower: range.range.lowerBound, upper: range.range.upperBound)
      }
    }
  }

  /// The chunk of this coded form.
  ///
  /// - Parameter codingPath: The coding path of the form, for the error.
  /// - Returns: The chunk.
  /// - Throws: `DecodingError` when the kind, an entry id or a range does not read.
  func chunk(codingPath: [any CodingKey]) throws -> SessionSearchChunk {
    guard let kind = SessionSearchChunk.Kind(rawValue: kind) else {
      throw Self.corrupted("The kind \(kind) of a chunk is not known.", codingPath: codingPath)
    }
    return SessionSearchChunk(
      id: try messageID(codingPath: codingPath), number: number, turn: turn, kind: kind,
      author: author, date: date, title: title, text: text,
      entries: try entries.filter { !$0.entry.hasPrefix(Self.earlierUnidentifiedPrefix) }
        .map { try Self.entryRange(of: $0, codingPath: codingPath) })
  }

  /// The entry id of the message of the chunk.
  ///
  /// - Parameter codingPath: The coding path of the form, for the error.
  /// - Returns: The id.
  /// - Throws: `DecodingError` when the id does not read.
  private func messageID(codingPath: [any CodingKey]) throws -> SessionEntry.ID {
    if let id {
      guard let entry = SessionEntry.ID(searchHitID: id) else {
        throw Self.corrupted("The entry id \(id) of a chunk is not known.", codingPath: codingPath)
      }
      return entry
    }
    guard let unidentifiedPosition else {
      throw Self.corrupted("A chunk has no entry id.", codingPath: codingPath)
    }
    return .unidentified(position: unidentifiedPosition)
  }

  /// The entry range of a coded entry.
  ///
  /// - Parameters:
  ///   - coded: The coded entry.
  ///   - codingPath: The coding path of the form, for the error.
  /// - Returns: The entry range.
  /// - Throws: `DecodingError` when the entry id or the range does not read.
  private static func entryRange(of coded: CodedEntryRange, codingPath: [any CodingKey]) throws
    -> SessionSearchChunk.EntryRange
  {
    guard let id = SessionEntry.ID(searchHitID: coded.entry) else {
      throw corrupted(
        "The entry id \(coded.entry) of a chunk is not known.", codingPath: codingPath)
    }
    guard coded.lower <= coded.upper else {
      throw corrupted(
        "The range of the entry \(coded.entry) ends before it starts.", codingPath: codingPath)
    }
    return SessionSearchChunk.EntryRange(id: id, range: coded.lower..<coded.upper)
  }

  /// The error of a coded chunk that does not read.
  ///
  /// - Parameters:
  ///   - description: What does not read.
  ///   - codingPath: The coding path of the form.
  /// - Returns: The error.
  private static func corrupted(_ description: String, codingPath: [any CodingKey]) -> DecodingError
  {
    .dataCorrupted(DecodingError.Context(codingPath: codingPath, debugDescription: description))
  }
}
