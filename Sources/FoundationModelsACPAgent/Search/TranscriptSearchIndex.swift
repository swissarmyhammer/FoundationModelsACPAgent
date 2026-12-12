import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool

/// The reusable index of the transcript search (D207 (b), Q66): the chunk items and the session
/// items of a set of sessions in one `MetadataSearcher` of the registry.
///
/// The searcher is the engine, as it is: the `.retrieval` mode. It parses nothing of a query: the
/// caller gives a `SearchQuery` of the registry, and the registry applies each term, the default
/// query of the catalog (``defaultQuery``) and the access rule inside the search, ranks, pages
/// and groups the chunk items by their session. This type makes no store, no filter, no order
/// and no score of its own. With no embedder, the searcher ranks with the keyword signals only.
///
/// One code serves two folders. The agent owns one index over
/// ``AgentHome/serverSessionSearchDirectory`` for the sessions that its server records. The Mac
/// app makes a second index over ``AgentHome/clientSessionSearchDirectory`` for the transcripts
/// of other agents that it showed. The two indexes share nothing.
///
/// The searcher keeps its catalog and its vectors in the folder of the index, with the
/// persistence option of the registry (`CatalogPersistence`, D207 step 5). The index keeps no
/// other file. The init only keeps its arguments, and reads nothing. The host then calls
/// ``load()`` one time: the load reads the stored catalog with no embed, and makes the list of
/// sessions from the stored items, so a new process searches at once. `RoutedACPAgent` loads
/// the index of the agent. The Mac app loads the index of its client folder. Each other method
/// waits for the load, and starts it when no call started it, so a call before ``load()`` is
/// safe. An index with no folder (`folder: nil`) keeps its catalog in memory only: it reads no
/// stored catalog and writes no file, and its search is the same (^3t28k95). A stored catalog of an old format, of an old form of the item ids, of another embedding
/// model or that is damaged is dropped by the registry: the index then starts empty, and the next change of each session
/// builds it again. Only one index may use a folder at a time.
///
/// The host gives the chunks of each session (`SessionSearchChunker.chunks(of:dates:)` of
/// FoundationModelsACP) and the facts of the session. Each change gives the searcher only the
/// items that changed (`update(upserting:removing:)`): the new and changed items of the
/// session, and the ids of its items that are gone. The registry embeds only the new texts.
///
/// The index of the agent also holds one external item for each typed session of another agent
/// that the index of the external sessions has read (D212, design section 5.2): see
/// `TranscriptSearchIndex+External.swift`. An external item is not in the sessions of the index.
public actor TranscriptSearchIndex {
  /// The content of one session that the host gives to the index: the chunks of its transcript
  /// and its facts.
  public struct SessionContent: Sendable {
    /// The chunks of the transcript of the session, with readable text
    /// (``TranscriptReadableChunks``): the index and the snippets read only this text.
    public let chunks: [SessionSearchChunk]

    /// The facts of the session.
    public let metadata: TranscriptSessionMetadata

    /// Makes the content of a session.
    ///
    /// - Parameters:
    ///   - chunks: The chunks of the transcript of the session, from
    ///     `SessionSearchChunker.chunks(of:dates:)`. The content keeps their readable text.
    ///   - metadata: The facts of the session.
    public init(chunks: [SessionSearchChunk], metadata: TranscriptSessionMetadata) {
      self.chunks = TranscriptReadableChunks.readable(chunks)
      self.metadata = metadata
    }
  }

  /// The items of one indexed session.
  struct IndexedSession: Sendable {
    /// The metadata of the session as the parent of its chunk items: the metadata of its session
    /// item. The chunk items take the keys of `TranscriptSearchItem.keysFromParent` from it.
    var parent: MetadataParent {
      MetadataParent(
        noun: TranscriptSearchItem.sessionNoun,
        id: TranscriptSearchItem.sessionKey(of: sessionItem.sessionId),
        metadata: sessionItem.searchMetadata)
    }

    /// The session item.
    let sessionItem: TranscriptSearchItem

    /// The facts of the session that ``sessionItem`` holds.
    let metadata: TranscriptSessionMetadata

    /// The chunk items, in the order of the chunks.
    let chunkItems: [TranscriptSearchItem]

    /// The session item, then the chunk items.
    var items: [TranscriptSearchItem] {
      [sessionItem] + chunkItems
    }

    /// The turns of the session, from its chunk items.
    var turns: [TranscriptSearchTurn] {
      let chunks = chunkItems.compactMap { item -> SessionSearchChunk? in
        guard case .chunk(let chunk) = item.content else {
          return nil
        }
        return chunk
      }
      return TranscriptSearchTurn.turns(of: sessionItem.sessionId, chunks: chunks)
    }

    /// Makes the items of one session from its content.
    ///
    /// - Parameters:
    ///   - session: The session.
    ///   - content: The chunks and the facts of the session.
    init(session: SessionId, content: SessionContent) {
      self.init(
        session: session, metadata: content.metadata,
        chunkItems: content.chunks.map { TranscriptSearchItem(chunk: $0, session: session) })
    }

    /// Makes the items of one session from its facts and its chunk items.
    ///
    /// - Parameters:
    ///   - session: The session.
    ///   - metadata: The facts of the session.
    ///   - chunkItems: The chunk items of the session.
    init(
      session: SessionId, metadata: TranscriptSessionMetadata, chunkItems: [TranscriptSearchItem]
    ) {
      sessionItem = TranscriptSearchItem(session: session, metadata: metadata)
      self.metadata = metadata
      self.chunkItems = chunkItems
    }

    /// The same chunk items with a new session item.
    ///
    /// - Parameter metadata: The new facts of the session.
    /// - Returns: The items with the new session item.
    func replacingMetadata(with metadata: TranscriptSessionMetadata) -> IndexedSession {
      IndexedSession(session: sessionItem.sessionId, metadata: metadata, chunkItems: chunkItems)
    }
  }

  /// The folder of the index: the server folder or the client folder of the session search.
  /// `nil` gives an index in memory only, with no file.
  public nonisolated let folder: URL?

  /// The id of the embedding model of the stored catalog of an index with no embedder. Such a
  /// catalog has no vector, and an index with an embedder drops it.
  public static let keywordOnlyModelID = "keyword-only"

  /// The form of the item ids of the stored catalog, at the end of its key: the session key with
  /// "%" and "/" in the percent form, and a session item id with no "/" (^8qsp7hb, ^zjbkcwk). A
  /// stored catalog of another form has another key, so the registry drops it at the load
  /// (`.storedCatalogDropped(reason: .embeddingModel)`), and the next changes build it again.
  /// Change the form here when the form of the ids changes.
  static let itemIDForm = "+item-ids-3"

  /// The form of the text of the chunk items of the stored catalog, at the end of its key: the
  /// readable text of ``TranscriptReadableChunks``. A stored catalog of another form holds the
  /// raw text of the chunks, so the registry drops it at the load, and the next changes build it
  /// again. Change the form here when the rules of the readable text change.
  static let itemTextForm = "+readable-text-1"

  /// The form of the metadata of the items of the stored catalog, at the end of its key: the
  /// Trash state of a session under the key `trashed` of the registry, and the agent of a session
  /// under the keys `agent`, `agent.id` and `agent.name` (^h2zm01t). A stored catalog of another
  /// form holds the old key `archived`, or only the agent id under `agent`, so the registry drops
  /// it at the load, and the reconcile at launch builds it again from the transcripts. Change the
  /// form here when a key of the metadata changes.
  static let itemMetadataForm = "+agent-keys-1"

  /// The id of the embedding model of the embedder, or `nil` with no embedder. A change of the
  /// model makes the stored vectors of a catalog of no use, so the registry drops the stored
  /// catalog.
  public nonisolated let modelID: String?

  /// Tells whether the process can read a folder now with no prompt. The host gives the rule,
  /// so this package keeps no app path.
  public nonisolated let readableFolder: @Sendable (URL) -> Bool

  /// The subscribers of the changes of the index.
  private nonisolated let feed = TranscriptSearchChangeFeed()

  /// The searcher of the transcript search items.
  typealias Searcher = MetadataSearcher<TranscriptSearchItem>

  /// The default query of the catalog, as data (`QUERY.md` of the registry, "The default query
  /// of a catalog"): `-from:thought`. A thought shows only when a query names the key. The
  /// registry adds `not:trashed` to the default of each catalog, so a session in the Trash shows
  /// only when a query names the key `trashed`.
  static let defaultQuery = SearchQuery(
    expression: .not(
      .term(
        SearchQuery.Term(
          text: "\(TranscriptSearchKey.from):\(SessionSearchChunk.Kind.thought.rawValue)",
          test: .field(
            key: TranscriptSearchKey.from, value: SessionSearchChunk.Kind.thought.rawValue)))),
    timeZone: .gmt)

  /// The state of the load of the stored catalog.
  private enum LoadState {
    /// No call started the load. The index holds no searcher and no session.
    case notLoaded

    /// The load started. The task gives the one searcher over the catalog (the `.retrieval`
    /// mode with the default weights) after the index made its sessions from the stored items.
    case loading(Task<Searcher, Never>)
  }

  /// The embedder of the items and the queries, or `nil` for the keyword signals only. The load
  /// gives it to the searcher.
  private nonisolated let embedder: (any PooledEmbedding)?

  /// Gets each diagnostic of the registry after the log. The load gives it to the searcher.
  private nonisolated let onDiagnostic: (@Sendable (MetadataDiagnostic) -> Void)?

  /// The state of the load of the stored catalog.
  private var loadState = LoadState.notLoaded

  /// The items of each indexed session, by session id.
  private(set) var sessions: [SessionId: IndexedSession] = [:]

  /// The external item of each typed session of another agent, by item id
  /// (`external:<source>/<id>`).
  var externalItems: [String: TranscriptSearchItem] = [:]

  /// The last write of a change to the searcher. Each write waits for the write before it, so
  /// the changes reach the searcher in the order of the changes of ``sessions``.
  private var lastWrite: Task<Void, Never>?

  /// Makes an index over the stored catalog of its folder. The init only keeps its arguments:
  /// it reads nothing from the folder. Call ``load()`` to read the stored catalog.
  ///
  /// Each diagnostic of the registry is logged with ``ACPAgentTelemetry`` (a dropped stored
  /// catalog, a failed save), and then goes to `onDiagnostic`.
  ///
  /// - Parameters:
  ///   - folder: The folder of the index. The searcher keeps its catalog in it. `nil` keeps
  ///     the catalog in memory only: the index reads no file and writes no file.
  ///   - embedder: The embedder of the items and the queries: the `embedding` slot of the
  ///     profile, or `nil` for the keyword signals only.
  ///   - modelID: The id of the embedding model of `embedder`, or `nil` with no embedder.
  ///   - readableFolder: Tells whether the process can read a folder now with no prompt.
  ///   - onDiagnostic: Gets each diagnostic of the registry after the log, or `nil` for none.
  public init(
    folder: URL?,
    embedder: (any PooledEmbedding)?,
    modelID: String?,
    readableFolder: @escaping @Sendable (URL) -> Bool,
    onDiagnostic: (@Sendable (MetadataDiagnostic) -> Void)? = nil
  ) {
    self.folder = folder
    self.embedder = embedder
    self.modelID = modelID
    self.readableFolder = readableFolder
    self.onDiagnostic = onDiagnostic
  }

  /// Reads the stored catalog of the folder. The call embeds nothing: the searcher reads the
  /// stored items and vectors, and the index makes its list of sessions from the stored items.
  /// It removes from the searcher each stored chunk item of a session with no session item. A
  /// folder with no stored catalog gives an empty index.
  ///
  /// The host calls it one time, after the init. A second call, also at the same time, waits
  /// for the first load and reads nothing again. Each other method of the index waits for the
  /// load, and starts it when no call started it.
  public func load() async {
    _ = await loadedSearcher()
  }

  /// Returns when each change that the index got before this call is written to its folder, or
  /// the write failed. The shutdown of the agent calls it, so a quit keeps the last change. An
  /// index that did not start its load has no change to write, so the call reads nothing. An
  /// index with no folder writes no file, so the call returns at once.
  public func waitForSaves() async {
    guard persistence != nil, case .loading(let load) = loadState else {
      return
    }
    let searcher = await load.value
    await lastWrite?.value
    await searcher.waitForSaves()
  }

  /// Returns when the searcher holds a vector for each item that the index got before this
  /// call. The searcher embeds the items in the background, and a search before that ranks with
  /// the keyword signals only. A test that needs the vectors calls it; an index with no embedder
  /// returns at once.
  public func waitForEmbeddings() async {
    await loadedSearcher().waitForEmbeddings()
  }

  /// Indexes one session: its session item and the chunk items of its chunks. The items replace
  /// the items that the index held for the session.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - chunks: The chunks of the transcript of the session, from
  ///     `SessionSearchChunker.chunks(of:dates:)`.
  ///   - metadata: The facts of the session.
  public func index(
    session: SessionId, chunks: [SessionSearchChunk], metadata: TranscriptSessionMetadata
  ) async {
    await index([session: SessionContent(chunks: chunks, metadata: metadata)])
  }

  /// Indexes a set of sessions and removes the items of other sessions, with one change of the
  /// catalog. The items of each session in `contents` replace the items that the index held for
  /// it. The searcher gets only the items that changed: each new item and each item whose
  /// content is not the held content, and the id of each held item that is gone. A session whose
  /// items did not change gives the searcher nothing. A reconcile gives each session of a folder
  /// in one call, so the searcher gets one update and not one update for each session.
  ///
  /// - Parameters:
  ///   - contents: The content of each session to index, by session id.
  ///   - removed: The sessions whose items to remove. A session that the index does not hold
  ///     changes nothing.
  public func index(_ contents: [SessionId: SessionContent], removing removed: Set<SessionId> = [])
    async
  {
    let searcher = await loadedSearcher()
    let removedHeld = removed.filter { sessions[$0] != nil && contents[$0] == nil }
    guard !contents.isEmpty || !removedHeld.isEmpty else {
      return
    }
    let indexed = Dictionary(
      uniqueKeysWithValues: contents.map {
        ($0.key, IndexedSession(session: $0.key, content: $0.value))
      })
    let changedTurns = Set(
      indexed.filter { session, new in sessions[session]?.chunkItems != new.chunkItems }.keys)
    let change = Self.catalogChange(
      from: sessions, indexing: indexed, removing: removedHeld)
    let changedParents = indexed.values.filter { new in
      sessions[new.sessionItem.sessionId]?.metadata != new.metadata
    }.map(\.parent)
    sessions.merge(indexed) { _, new in new }
    for session in removedHeld {
      sessions.removeValue(forKey: session)
    }
    await write(
      to: searcher,
      change: SearcherChange(
        upserting: change.upserting, removing: change.removing, parents: changedParents,
        removingParents: removedHeld.map(Self.parentID(of:))))
    publishChanges(of: changedTurns.union(removedHeld))
  }

  /// Replaces only the session item of a session that the index holds: its chunk items stay as
  /// they are. A change of the session directory (a rename, the tags, the recap, an archive or
  /// an unarchive) gives the new facts here. A session that the index does not hold changes
  /// nothing, because a session with no indexed transcript gets its items from its history.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - metadata: The new facts of the session.
  public func update(session: SessionId, metadata: TranscriptSessionMetadata) async {
    let searcher = await loadedSearcher()
    guard let held = sessions[session], held.metadata != metadata else {
      return
    }
    let replaced = held.replacingMetadata(with: metadata)
    sessions[session] = replaced
    await write(
      to: searcher,
      change: SearcherChange(upserting: [replaced.sessionItem], parents: [replaced.parent]))
  }

  /// Removes each item of one session. A session that the index does not hold changes nothing.
  ///
  /// - Parameter session: The session.
  public func remove(session: SessionId) async {
    await index([:], removing: [session])
  }

  /// The items that the index holds for one session: the session item, then the chunk items in
  /// the order of the chunks. A session that the index does not hold has none.
  ///
  /// - Parameter session: The session.
  /// - Returns: The items of the session.
  public func items(of session: SessionId) async -> [TranscriptSearchItem] {
    await load()
    return sessions[session]?.items ?? []
  }

  /// The facts of each session that the index holds, by session id. A reconcile reads the
  /// working folder of each session here, to find the sessions of a folder that it read.
  ///
  /// - Returns: The facts of each held session.
  public func indexedSessions() async -> [SessionId: TranscriptSessionMetadata] {
    await load()
    return sessions.mapValues(\.metadata)
  }

  /// Makes a new stream of the changes of the index (D207 (i)). Each call gives a new stream of
  /// its own: the turns of each session whose chunks the index changed, and each session that
  /// the index removed, after the index applied the change. New facts of a session (a rename,
  /// the tags, the recap, an archive) change no turn, so they give no change. The stream ends
  /// when the index goes away.
  ///
  /// The index never waits for a subscriber. The changes that the subscriber did not read wait
  /// in the stream. A newer change replaces a waiting change of the same kind of the same
  /// session, so the subscriber always gets the newest turns of each session.
  ///
  /// - Returns: The stream of the changes after this call.
  public nonisolated func changes() -> AsyncStream<TranscriptSearchChange> {
    feed.subscribe()
  }

  /// The turns of one session, from its chunk items: the same turns that a change of the
  /// session gives. A session that the index does not hold has none.
  ///
  /// - Parameter session: The session.
  /// - Returns: The turns of the session, in the order of the turns.
  public func turns(of session: SessionId) async -> [TranscriptSearchTurn] {
    await load()
    return sessions[session]?.turns ?? []
  }

  /// The stamp of the turns of each session that the index holds (D214): a hash of the turn, the
  /// place, the kind, the date and the size in bytes of each chunk. The stamp does not read the
  /// text of a chunk, only its size, thus a host can compare the stamps of all sessions at a low
  /// cost. The facts of a session (its name, its tags, its recap) are not in the stamp.
  ///
  /// - Returns: The stamp of each session.
  public func turnStamps() async -> [SessionId: ContentStamp] {
    await load()
    return sessions.mapValues { held in
      ContentStamp.hashing(
        held.chunkItems.compactMap { item -> String? in
          guard case .chunk(let chunk) = item.content else { return nil }
          let date = chunk.date.map { "\(Int64(($0.timeIntervalSince1970 * 1000).rounded()))" } ?? "-"
          return "\(chunk.turn):\(chunk.number):\(chunk.kind.rawValue):\(date):\(chunk.text.utf8.count)"
        })
    }
  }

  /// The turns of each session that the index holds, for a new index of the host (for
  /// example a new Spotlight index): the sessions in the order of their ids, and the turns of
  /// each session in their order.
  ///
  /// - Returns: The turns.
  public func allTurns() async -> [TranscriptSearchTurn] {
    await load()
    return sortedSessionIDs.flatMap { sessions[$0]?.turns ?? [] }
  }

  /// The items of the catalog: the items of each session, in the order of the session ids. The
  /// read waits for the load.
  var catalog: [TranscriptSearchItem] {
    get async {
      await load()
      return heldCatalog
    }
  }

  /// The items of the catalog that the index holds now, in the order of the session ids, then
  /// the external items in the order of their ids. Read it only after the load.
  private var heldCatalog: [TranscriptSearchItem] {
    sortedSessionIDs.flatMap { sessions[$0]?.items ?? [] }
      + externalItems.keys.sorted().compactMap { externalItems[$0] }
  }

  /// The ids of the indexed sessions, in their order.
  private var sortedSessionIDs: [SessionId] {
    Self.sorted(sessions.keys)
  }

  /// The id of the parent of the chunk items of a session.
  ///
  /// - Parameter session: The session.
  /// - Returns: The id.
  static func parentID(of session: SessionId) -> MetadataParent.ID {
    MetadataParent.ID(
      noun: TranscriptSearchItem.sessionNoun, id: TranscriptSearchItem.sessionKey(of: session))
  }

  /// Session ids in their order.
  ///
  /// - Parameter ids: The session ids.
  /// - Returns: The ids, in the order of their raw values.
  private static func sorted(_ ids: some Sequence<SessionId>) -> [SessionId] {
    ids.sorted { $0.rawValue < $1.rawValue }
  }

  /// Gives the subscribers the change of each session that a change of the catalog touched, in
  /// the order of the session ids. The change gives the state of the session now: a later change
  /// can have come while the catalog went to the searcher, so an older state never comes after
  /// a newer one. A session that the index holds gives its turns, and another session gives
  /// its removal.
  ///
  /// - Parameter touched: The sessions whose chunk items the change of the catalog changed.
  private func publishChanges(of touched: Set<SessionId>) {
    feed.publish(
      Self.sorted(touched).map { session in
        guard let held = sessions[session] else {
          return .removed(session: session)
        }
        return .indexed(session: session, turns: held.turns)
      })
  }

  /// The searcher after the load. The first call starts the load, and each later call waits
  /// for the same load.
  ///
  /// - Returns: The searcher.
  func loadedSearcher() async -> Searcher {
    if case .loading(let load) = loadState {
      return await load.value
    }
    let load = Task { await openStoredCatalog() }
    loadState = .loading(load)
    return await load.value
  }

  /// The persistence of the searcher: the folder of the index and the key of its stored
  /// catalog, or `nil` for an index with no folder.
  nonisolated var persistence: CatalogPersistence? {
    folder.map {
      CatalogPersistence(
        folder: $0,
        embeddingModelID: (modelID ?? Self.keywordOnlyModelID) + Self.itemIDForm + Self.itemTextForm
          + Self.itemMetadataForm)
    }
  }

  /// Makes the searcher over the stored catalog of the folder, or over no item with no folder,
  /// makes the list of sessions and the external items from the stored items, gives the parent
  /// of each session to the searcher (the registry stores no parent), and removes the stray ids
  /// from the searcher.
  /// Only ``loadedSearcher()`` calls it, one time.
  ///
  /// - Returns: The searcher.
  private func openStoredCatalog() async -> Searcher {
    let onDiagnostic = onDiagnostic
    let logged: @Sendable (MetadataDiagnostic) -> Void = { diagnostic in
      TranscriptSearchDiagnostics.log(diagnostic)
      onDiagnostic?(diagnostic)
    }
    let searcher: Searcher
    if let persistence {
      searcher = await Searcher(
        persistence: persistence, mode: .retrieval, embedder: embedder,
        defaultQuery: Self.defaultQuery, onDiagnostic: logged)
    } else {
      searcher = Searcher(
        items: [], mode: .retrieval, embedder: embedder, defaultQuery: Self.defaultQuery,
        onDiagnostic: logged)
    }
    let storedItems = await searcher.items()
    let restored = Self.restoredSessions(from: storedItems.filter { !$0.isExternal })
    externalItems = Dictionary(
      storedItems.filter(\.isExternal).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    sessions = restored.sessions
    await write(
      to: searcher,
      change: SearcherChange(
        removing: restored.strayIDs, parents: restored.sessions.values.map(\.parent)))
    return searcher
  }

  /// One change that the index gives to the searcher: the changed items, and the changed
  /// parents of the chunk items.
  struct SearcherChange: Sendable {
    /// The new and the changed items.
    var upserting: [TranscriptSearchItem] = []

    /// The ids of the items that are gone.
    var removing: [String] = []

    /// The new and the changed parents.
    var parents: [MetadataParent] = []

    /// The ids of the parents that are gone.
    var removingParents: [MetadataParent.ID] = []

    /// True when the change has no item and no parent.
    var isEmpty: Bool {
      upserting.isEmpty && removing.isEmpty && parents.isEmpty && removingParents.isEmpty
    }
  }

  /// Gives one change to the searcher: the parents (`update(parents:removing:)`), then the items
  /// (`update(upserting:removing:)`), and returns when the searcher applied them. A change with
  /// no item and no parent does nothing.
  ///
  /// An actor runs another call while this one waits for the searcher. Thus each write waits
  /// for the write before it, and the searcher gets the changes in the order that the index
  /// made them: a later change of an item never comes before an earlier one.
  ///
  /// - Parameters:
  ///   - searcher: The searcher after the load.
  ///   - change: The change.
  func write(to searcher: Searcher, change: SearcherChange) async {
    guard !change.isEmpty else {
      return
    }
    let previous = lastWrite
    let write = Task {
      await previous?.value
      if !change.parents.isEmpty || !change.removingParents.isEmpty {
        await searcher.update(parents: change.parents, removing: change.removingParents)
      }
      if !change.upserting.isEmpty || !change.removing.isEmpty {
        await searcher.update(upserting: change.upserting, removing: change.removing)
      }
    }
    lastWrite = write
    await write.value
  }
}
