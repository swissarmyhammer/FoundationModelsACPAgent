import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The search of the transcripts for the `sessions` tool and endpoint (D207 (c), (e); ^zjbkcwk):
/// the query of the registry over the items and their metadata, the access rule, the sessions
/// and their order, the hits with their snippets, and the pages. Each search test runs with a
/// fake embedder and with none.
@Suite struct TranscriptSearchTests {
  // MARK: - Types

  /// The embedder of an index of a test.
  enum Embedder: String, CaseIterable, Sendable {
    /// No embedder: the keyword signals only.
    case none

    /// The fake embedder of the transcript search tests.
    case wordBuckets

    /// The embedder, or `nil` for the keyword signals only.
    var embedder: (any PooledEmbedding)? {
      switch self {
      case .none:
        nil
      case .wordBuckets:
        WordBucketEmbedding()
      }
    }
  }

  // MARK: - Constants

  /// The session about a quokka, dated in January.
  private static let zooSession = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YB")

  /// The session about tiles, dated in March.
  private static let houseSession = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YC")

  /// The session with four chunks that hold the word ``kiwiWord``.
  private static let orchardSession = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YD")

  /// The folder of ``zooSession``.
  private static let zooFolder = URL(fileURLWithPath: "/projects/zoo", isDirectory: true)

  /// The folder of ``houseSession``.
  private static let houseFolder = URL(fileURLWithPath: "/projects/house", isDirectory: true)

  /// The folder of ``orchardSession``.
  private static let orchardFolder = URL(fileURLWithPath: "/projects/orchard", isDirectory: true)

  /// The time zone of the dates of the tests and of the parse of their queries.
  private static let timeZone = TimeZone(identifier: "UTC") ?? .current

  /// The date of the chunks of ``zooSession``: 2026-01-10 at noon.
  private static let zooDate = Date(timeIntervalSince1970: 1_768_046_400)

  /// The date of the chunks of ``houseSession``: 2026-03-10 at noon.
  private static let houseDate = Date(timeIntervalSince1970: 1_773_144_000)

  /// The date of the chunks of ``orchardSession``: 2026-02-10 at noon.
  private static let orchardDate = Date(timeIntervalSince1970: 1_770_724_800)

  /// A day between the dates of ``zooSession`` and ``houseSession``.
  private static let middleDay = "2026-02-01"

  /// The word of the agent message of ``zooSession``.
  private static let quokkaWord = "quokka"

  /// The word of the name of ``zooSession``.
  private static let zebraWord = "zebra"

  /// The word of the thought of ``zooSession``.
  private static let wombatWord = "wombat"

  /// A word with the same meaning as "island" for ``WordBucketEmbedding``: the two words go
  /// into the same bucket. No chunk and no session of the tests holds the word or one of its
  /// trigrams, and no other word of the tests goes into its bucket.
  private static let abodeWord = "abode"

  /// The word of the four agent messages of ``orchardSession``.
  private static let kiwiWord = "kiwi"

  /// The number of chunks of ``orchardSession`` that hold ``kiwiWord``.
  private static let kiwiChunkCount = 4

  /// The most hits of one session with no `session:` request.
  private static let hitsOfASession = 3

  /// The most sessions of a page of the tests.
  private static let pageLimit = 10

  /// The display name of the agent of ``zooSession``.
  private static let curatorName = "Curator"

  /// The id of the agent of ``zooSession``.
  private static let curatorID = "zoo-curator"

  /// The wire id of the agent message of ``zooSession``.
  private static let zooAgentEntry = "agent:zoo-agent"

  /// The wire id of the thought of ``zooSession``.
  private static let zooThoughtEntry = "thought:zoo-thought"

  // MARK: - Fixtures

  /// One chunk with one entry.
  ///
  /// - Parameters:
  ///   - ordinal: The place of the chunk in its session.
  ///   - kind: The kind of the chunk.
  ///   - entry: The id of the one entry of the chunk.
  ///   - date: The date of the chunk.
  ///   - text: The text of the chunk.
  /// - Returns: The chunk.
  private static func chunk(
    _ ordinal: Int, _ kind: SessionSearchChunk.Kind, entry: SessionEntry.ID, date: Date,
    text: String
  ) -> SessionSearchChunk {
    // The message number counts from 1, the place of the test from 0.
    SessionSearchChunk(
      id: entry, number: ordinal + 1, turn: 0, kind: kind, author: nil, date: date, title: "",
      text: text, entries: [SessionSearchChunk.EntryRange(id: entry, range: 0..<text.count)])
  }

  /// The facts of a session of the tests.
  ///
  /// - Parameters:
  ///   - name: The name of the session.
  ///   - folder: The folder of the session.
  ///   - isArchived: True when the session is archived.
  ///   - agentID: The id of the agent of the session, or `nil`.
  ///   - agentName: The display name of the agent of the session, or `nil`.
  /// - Returns: The facts.
  private static func metadata(
    name: String, folder: URL, isArchived: Bool = false, agentID: String? = nil,
    agentName: String? = nil
  ) -> TranscriptSessionMetadata {
    TranscriptSessionMetadata(
      name: name, slug: name.lowercased().replacingOccurrences(of: " ", with: "-"), tags: [],
      folder: folder, agentName: agentName, recap: "Notes of \(name).", lastSummary: nil,
      agentID: agentID, isArchived: isArchived)
  }

  /// An index with the three sessions of the tests.
  ///
  /// - Parameters:
  ///   - label: The label of the folder of the index.
  ///   - embedder: The embedder of the index.
  ///   - readableFolder: The rule "this folder is readable now".
  ///   - archived: The archived sessions.
  /// - Returns: The index.
  private static func makeIndex(
    label: String, embedder: Embedder,
    readableFolder: @escaping @Sendable (URL) -> Bool = { _ in true },
    archived: Set<SessionId> = []
  ) async -> TranscriptSearchIndex {
    let index = TranscriptSearchIndex(
      folder: makeResolvedDirectory(label: "TranscriptSearchTests-\(label)-\(embedder.rawValue)"),
      embedder: embedder.embedder, modelID: nil, readableFolder: readableFolder)
    await index.load()
    await index.index(
      session: zooSession,
      chunks: [
        chunk(
          0, .user, entry: .userMessage(MessageId(rawValue: "zoo-user")), date: zooDate,
          text: "Where do they live?"),
        chunk(
          1, .agent, entry: .agentMessage(MessageId(rawValue: "zoo-agent")), date: zooDate,
          text: "The \(quokkaWord) lives on an island."),
        chunk(
          2, .thought, entry: .agentThought(MessageId(rawValue: "zoo-thought")), date: zooDate,
          text: "I recall the \(wombatWord) diet."),
      ],
      metadata: metadata(
        name: "\(zebraWord) research", folder: zooFolder, agentID: curatorID,
        agentName: curatorName))
    await index.index(
      session: houseSession,
      chunks: [
        chunk(
          0, .user, entry: .userMessage(MessageId(rawValue: "house-user")), date: houseDate,
          text: "Which colour?"),
        chunk(
          1, .agent, entry: .agentMessage(MessageId(rawValue: "house-agent")), date: houseDate,
          text: "The blue tiles fit the wall."),
      ],
      metadata: metadata(
        name: "Kitchen plans", folder: houseFolder, isArchived: archived.contains(houseSession)))
    await index.index(
      session: orchardSession,
      chunks: (0..<kiwiChunkCount).map { ordinal in
        chunk(
          ordinal, .agent, entry: .agentMessage(MessageId(rawValue: "orchard-\(ordinal)")),
          date: orchardDate, text: "Pick the \(kiwiWord) number \(ordinal).")
      },
      metadata: metadata(name: "Fruit harvest", folder: orchardFolder))
    // The searcher embeds in the background: each page ranks with each vector.
    await index.waitForEmbeddings()
    return index
  }

  /// The sessions that the directory shows.
  private static let shownSessions: Set<SessionId> = [zooSession, houseSession, orchardSession]

  /// A request of the tests, in the form of the second port of Multitool.
  ///
  /// - Parameters:
  ///   - text: The text of the query.
  ///   - visible: The sessions that the caller can see, or `nil` for each session.
  ///   - preferredFolder: The folder whose sessions come first.
  ///   - session: The one session of the search, or `nil`.
  ///   - limit: The most sessions of the page.
  ///   - cursor: The cursor of the page.
  /// - Returns: The request.
  /// - Throws: The refusal of a query that does not parse.
  static func request(
    _ text: String, visible: Set<SessionId>? = nil, preferredFolder: URL? = nil,
    session: SessionId? = nil, limit: Int = pageLimit, cursor: String? = nil
  ) throws -> SessionQueryRequest {
    SessionQueryRequest(
      query: try SearchQuery(parsing: text, timeZone: timeZone),
      visible: try visible.map { Set(try $0.map { try $0.ulid() }) },
      preferredFolder: preferredFolder, session: try session?.ulid(), limit: limit,
      cursor: cursor, includesExternalSessions: false)
  }

  /// One page of a search of the index, over the sessions that the directory shows.
  ///
  /// - Parameters:
  ///   - index: The index.
  ///   - request: The request.
  ///   - shown: The sessions that the directory shows.
  /// - Returns: The page.
  /// - Throws: The error of the search.
  private static func search(
    _ index: TranscriptSearchIndex, _ request: SessionQueryRequest,
    shown: Set<SessionId> = shownSessions
  ) async throws -> SessionQueryPage {
    try await index.search(request, shownSessions: shown)
  }

  /// The ULIDs of sessions.
  ///
  /// - Parameter sessions: The sessions.
  /// - Returns: The ULIDs, in order.
  /// - Throws: The failure of an id that is not a ULID.
  private static func ulids(_ sessions: [SessionId]) throws -> [ULID] {
    try sessions.map { try $0.ulid() }
  }

  /// The hits of each session of a page, in order.
  ///
  /// - Parameter page: The page.
  /// - Returns: The hits.
  private static func allHits(of page: SessionQueryPage) -> [SessionSearchHit] {
    page.sessions.flatMap(\.hits)
  }

  // MARK: - Words and the session item

  /// A word finds the session of the chunk that holds it, with that chunk as the best hit.
  @Test(arguments: Embedder.allCases) func aWordFindsTheChunkThatHoldsIt(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "word", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.quokkaWord))

    #expect(page.sessions.first?.hits.first?.entryID == Self.zooAgentEntry)
  }

  /// A word of the name of a session finds the session item: a hit of the kind `session`.
  @Test(arguments: Embedder.allCases) func aWordOfASessionNameFindsTheSessionItem(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "name", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.zebraWord))

    #expect(page.sessions.first?.hits.first?.kind == .session)
  }

  /// The hit of a session item gives the recap of the session as its snippet.
  @Test(arguments: Embedder.allCases) func theHitOfASessionItemGivesTheRecap(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "recap", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.zebraWord))

    #expect(page.sessions.first?.hits.first?.snippet == "Notes of \(Self.zebraWord) research.")
  }

  // MARK: - Phrases and exclusions

  /// A phrase keeps only the texts that hold its words one after the other.
  @Test(arguments: Embedder.allCases) func aPhraseKeepsOnlyTheTextsWithThePhrase(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "phrase", embedder: embedder)

    let page = try await Self.search(index, Self.request("\"lives on\""))

    #expect(Self.allHits(of: page).map(\.entryID) == [Self.zooAgentEntry])
  }

  /// A phrase whose words are in a different order in the text finds nothing.
  @Test(arguments: Embedder.allCases) func aPhraseInAnotherOrderFindsNothing(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "phrase-order", embedder: embedder)

    let page = try await Self.search(index, Self.request("\"on lives\""))

    #expect(page.sessions.isEmpty)
  }

  /// An excluded word removes each text that holds it.
  @Test(arguments: Embedder.allCases) func anExcludedWordRemovesTheTextsWithIt(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "exclude", embedder: embedder)

    let page = try await Self.search(index, Self.request("the island -\(Self.quokkaWord)"))

    #expect(!Self.allHits(of: page).map(\.entryID).contains(Self.zooAgentEntry))
  }

  // MARK: - Kinds

  /// A `from:` token keeps only the chunks of its kind.
  @Test(arguments: Embedder.allCases) func aFromTokenKeepsOnlyItsKind(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "from", embedder: embedder)

    let page = try await Self.search(index, Self.request("from:agent the"))

    #expect(Set(Self.allHits(of: page).map(\.kind)) == [.agent])
  }

  /// With no `from:thought` token, a search gives no thought.
  @Test(arguments: Embedder.allCases) func aSearchGivesNoThoughtWithNoFromThought(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "no-thought", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.wombatWord))

    #expect(!Self.allHits(of: page).map(\.kind).contains(.thought))
  }

  /// The `from:thought` token finds a thought.
  @Test(arguments: Embedder.allCases) func theFromThoughtTokenFindsAThought(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "thought", embedder: embedder)

    let page = try await Self.search(index, Self.request("from:thought \(Self.wombatWord)"))

    #expect(page.sessions.first?.hits.first?.entryID == Self.zooThoughtEntry)
  }

  // MARK: - Dates

  /// An `after:` token keeps the chunks on or after its day, and no session item.
  @Test(arguments: Embedder.allCases) func anAfterTokenKeepsTheLaterChunks(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "after", embedder: embedder)

    let page = try await Self.search(index, Self.request("after:2026-03-01 the"))

    #expect(page.sessions.map(\.session) == (try Self.ulids([Self.houseSession])))
  }

  /// A `before:` token keeps the chunks before its day, and no session item.
  @Test(arguments: Embedder.allCases) func aBeforeTokenKeepsTheEarlierChunks(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "before", embedder: embedder)

    let page = try await Self.search(index, Self.request("before:\(Self.middleDay) the"))

    #expect(page.sessions.map(\.session) == (try Self.ulids([Self.zooSession])))
  }

  // MARK: - Sessions

  /// An `@<session>` term keeps only the chunks of that session: their parent reference.
  @Test(arguments: Embedder.allCases) func aSessionReferenceKeepsOnlyItsSession(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "reference", embedder: embedder)

    let page = try await Self.search(index, Self.request("the @\(Self.houseSession.rawValue)"))

    #expect(page.sessions.map(\.session) == (try Self.ulids([Self.houseSession])))
  }

  /// An `agent.name:` term keeps the chunks whose session has an agent with that display name:
  /// a chunk takes the agent keys from its session.
  @Test(arguments: Embedder.allCases) func anAgentNameTermKeepsTheChunksOfItsAgent(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "agent-name", embedder: embedder)

    let page = try await Self.search(
      index, Self.request("agent.name:\(Self.curatorName) from:agent"))

    #expect(page.sessions.map(\.session) == (try Self.ulids([Self.zooSession])))
  }

  /// A session that the directory does not show gives no result.
  @Test(arguments: Embedder.allCases) func aSessionThatIsNotVisibleGivesNoResult(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "visible", embedder: embedder)

    let page = try await Self.search(
      index, Self.request(Self.quokkaWord),
      shown: Self.shownSessions.subtracting([Self.zooSession]))

    #expect(!page.sessions.map(\.session).contains(try Self.zooSession.ulid()))
  }

  /// A session in the Trash gives no result when the query does not name the key `trashed`: the
  /// registry adds `not:trashed` to the default of each catalog.
  @Test(arguments: Embedder.allCases) func aTrashedSessionIsLeftOut(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(
      label: "trashed", embedder: embedder, archived: [Self.houseSession])

    let page = try await Self.search(index, Self.request("tiles"))

    #expect(!page.sessions.map(\.session).contains(try Self.houseSession.ulid()))
  }

  /// The two forms of a query that asks for the sessions in the Trash.
  private static let trashedTerms = ["is:trashed", "trashed:true"]

  /// A query that names the key `trashed` of the registry gives the results of a session in the
  /// Trash.
  @Test(arguments: Embedder.allCases, trashedTerms)
  func aTrashedTermIncludesATrashedSession(embedder: Embedder, term: String) async throws {
    let index = await Self.makeIndex(
      label: "is-trashed", embedder: embedder, archived: [Self.houseSession])

    let page = try await Self.search(index, Self.request("tiles \(term)"))

    #expect(page.sessions.first?.session == (try Self.houseSession.ulid()))
  }

  /// The total of a page is the count of the sessions that match, also when the page holds
  /// fewer sessions than match.
  @Test(arguments: Embedder.allCases) func theTotalOfAPageIsTheCountOfTheMatchingSessions(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "total", embedder: embedder)

    let page = try await Self.search(index, Self.request("from:agent", limit: 1))

    #expect(page.total == Self.shownSessions.count)
  }

  /// The total of a page of one session (a `session` request) is one when the session matches.
  @Test(arguments: Embedder.allCases) func theTotalOfAPageOfOneMatchingSessionIsOne(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "total-session", embedder: embedder)

    let page = try await Self.search(
      index, Self.request(Self.kiwiWord, session: Self.orchardSession))

    #expect(page.total == 1)
  }

  // MARK: - A query with only tokens

  /// A query with only tokens lists the sessions of the chunks that pass the filters, newest
  /// first.
  @Test(arguments: Embedder.allCases) func aQueryWithOnlyTokensListsTheNewestFirst(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "tokens", embedder: embedder)

    let page = try await Self.search(index, Self.request("from:agent"))

    #expect(
      page.sessions.map(\.session)
        == (try Self.ulids([Self.houseSession, Self.orchardSession, Self.zooSession])))
  }

  /// A `from:` term gives no session item: a session item has no kind.
  @Test(arguments: Embedder.allCases) func aQueryWithOnlyTokensGivesNoSessionItem(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "tokens-session", embedder: embedder)

    let page = try await Self.search(index, Self.request("from:user"))

    #expect(!Self.allHits(of: page).map(\.kind).contains(.session))
  }

  // MARK: - Order

  /// The sessions of the preferred folder come first.
  @Test(arguments: Embedder.allCases) func theSessionsOfThePreferredFolderComeFirst(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "preferred", embedder: embedder)
    let plain = try await Self.search(index, Self.request("the"))
    let last = try #require(plain.sessions.last?.session)
    let folders = [
      Self.zooSession: Self.zooFolder, Self.houseSession: Self.houseFolder,
      Self.orchardSession: Self.orchardFolder,
    ]
    let lastFolder = try #require(folders.first { (try? $0.key.ulid()) == last }?.value)

    let preferred = try await Self.search(index, Self.request("the", preferredFolder: lastFolder))

    #expect(preferred.sessions.first?.session == last)
  }

  // MARK: - Snippets

  /// The snippet of a hit marks the query word, and its terms name it.
  @Test(arguments: Embedder.allCases) func theSnippetMarksTheQueryWord(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "snippet", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.quokkaWord))

    let hit = try #require(page.sessions.first?.hits.first)
    let characters = Array(hit.snippet)
    #expect(hit.ranges.map { String(characters[$0]) } == hit.terms)
  }

  /// The terms of the best hit of a word are the word.
  @Test(arguments: Embedder.allCases) func theTermsOfTheBestHitAreTheWord(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "terms", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.quokkaWord))

    #expect(page.sessions.first?.hits.first?.terms == [Self.quokkaWord])
  }

  /// A word with the same meaning as a word of a chunk, and none of the words of the chunk,
  /// puts the session of the chunk first through the cosine signal. Its hit is the start of the
  /// text with no range. With no embedder, the word finds no session. With an embedder, the
  /// registry ranks each item that has a vector and excludes none: the page is an order.
  @Test(arguments: Embedder.allCases) func aWordWithTheSameMeaningFindsTheSession(
    embedder: Embedder
  ) async throws {
    let index = await Self.makeIndex(label: "meaning", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.abodeWord))

    switch embedder {
    case .none:
      #expect(page.sessions.isEmpty)
    case .wordBuckets:
      #expect(page.sessions.first?.session == (try Self.zooSession.ulid()))
      #expect(
        page.sessions.first?.hits.first
          == SessionSearchHit(
            entryID: Self.zooAgentEntry, kind: .agent, author: nil, date: Self.zooDate,
            snippet: "The \(Self.quokkaWord) lives on an island.", ranges: [], terms: [],
            messageNumber: 2))
    }
  }

  // MARK: - Hits and pages

  /// A session gives at most three hits.
  @Test(arguments: Embedder.allCases) func aSessionGivesAtMostThreeHits(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "three", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.kiwiWord))

    #expect(page.sessions.first?.hits.count == Self.hitsOfASession)
  }

  /// The hit count of a session counts each hit, also the hits that the page does not give.
  @Test func theHitCountCountsEachHit() async throws {
    let index = await Self.makeIndex(label: "count", embedder: .none)

    let page = try await Self.search(index, Self.request("from:agent \(Self.kiwiWord)"))

    #expect(page.sessions.first?.hitCount == Self.kiwiChunkCount)
  }

  /// A search of one session gives each hit of the session.
  @Test(arguments: Embedder.allCases) func aSearchOfOneSessionGivesEachHit(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "one-session", embedder: embedder)

    let page = try await Self.search(index, Self.request(Self.kiwiWord, session: Self.orchardSession))

    let result = try #require(page.sessions.first)
    #expect(result.hits.count == result.hitCount)
  }

  /// The pages of a cursor give the sessions of one large page, in the same order.
  @Test(arguments: Embedder.allCases) func theCursorGivesTheNextPages(embedder: Embedder)
    async throws
  {
    let index = await Self.makeIndex(label: "cursor", embedder: embedder)
    let whole = try await Self.search(index, Self.request("the"))

    var paged: [ULID] = []
    var cursor: String?
    repeat {
      let page = try await Self.search(index, Self.request("the", limit: 1, cursor: cursor))
      paged += page.sessions.map(\.session)
      cursor = page.nextCursor
    } while cursor != nil && paged.count <= whole.sessions.count

    #expect(paged == whole.sessions.map(\.session))
  }

  /// A cursor that the search did not give is refused.
  @Test func aCursorThatTheSearchDidNotGiveIsRefused() async throws {
    let index = await Self.makeIndex(label: "bad-cursor", embedder: .none)

    await #expect(throws: SessionSearchError.invalidCursor("not a cursor")) {
      try await Self.search(index, Self.request("the", cursor: "not a cursor"))
    }
  }

  /// The folder of a session in the page that the process cannot read is unavailable.
  @Test(arguments: Embedder.allCases) func anUnreadableFolderIsUnavailable(embedder: Embedder)
    async throws
  {
    let house = Self.houseFolder
    let index = await Self.makeIndex(
      label: "unavailable", embedder: embedder, readableFolder: { $0 != house })

    let page = try await Self.search(index, Self.request("tiles", visible: [Self.houseSession]))

    #expect(page.unavailableFolders == [Self.houseFolder])
  }
}
