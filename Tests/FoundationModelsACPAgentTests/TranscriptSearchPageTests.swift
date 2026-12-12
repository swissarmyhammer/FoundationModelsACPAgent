import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The pages of the search of the transcripts with the query of the registry (^zjbkcwk; steps B1,
/// B5, B8 and C1 of the Multitool card ^3szpszn): the terms apply inside the search, so a page is
/// full; the groups of the preferred folder over the pages; the cursor; the access rule; and the
/// keys that a chunk takes from its session.
@Suite struct TranscriptSearchPageTests {
  // MARK: - Constants

  /// The first 24 characters of the ULID of each session. The last two characters are the
  /// place of the session.
  private static let ulidPrefix = "01KAXN6R4M8ZJ0C2W3Q5T7V9"

  /// The characters of a ULID, in their order.
  private static let ulidAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

  /// The word of each chunk of the catalog.
  private static let lanternWord = "lantern"

  /// The preferred folder of the tests.
  private static let preferredFolder = URL(fileURLWithPath: "/projects/near", isDirectory: true)

  /// The folder of the other sessions.
  private static let otherFolder = URL(fileURLWithPath: "/projects/far", isDirectory: true)

  /// The time zone of the dates of the tests.
  private static let timeZone = TimeZone(identifier: "UTC") ?? .current

  /// An old date: 2026-01-10 at noon.
  private static let oldDate = Date(timeIntervalSince1970: 1_768_046_400)

  /// A new date: 2026-03-10 at noon.
  private static let newDate = Date(timeIntervalSince1970: 1_773_144_000)

  /// A day between ``oldDate`` and ``newDate``.
  private static let middleDay = "2026-02-01"

  /// The number of sessions with ``oldDate`` in the catalog of the date test.
  private static let oldSessionCount = 12

  /// The number of sessions with ``newDate`` in the catalog of the date test.
  private static let newSessionCount = 4

  /// The most sessions of a page of the date test: fewer than the new sessions.
  private static let datePageLimit = 3

  /// The number of chunks of each session of the hits test, which hold ``lanternWord``: more than
  /// the one hit of a page.
  private static let hitsPerSession = 3

  /// The number of sessions of each folder in the catalog of the group tests.
  private static let sessionsOfAFolder = 3

  // MARK: - Fixtures

  /// The id of the session at a place.
  ///
  /// - Parameter place: The place of the session.
  /// - Returns: The id.
  private static func session(_ place: Int) -> SessionId {
    let high = ulidAlphabet[place / ulidAlphabet.count]
    let low = ulidAlphabet[place % ulidAlphabet.count]
    return SessionId(rawValue: "\(ulidPrefix)\(high)\(low)")
  }

  /// The content of a session with one agent message.
  ///
  /// - Parameters:
  ///   - place: The place of the session.
  ///   - folder: The folder of the session.
  ///   - date: The date of the message, or `nil` for none.
  ///   - text: The text of the message.
  /// - Returns: The content.
  private static func content(place: Int, folder: URL, date: Date?, text: String)
    -> TranscriptSearchIndex.SessionContent
  {
    let entry = SessionEntry.ID.agentMessage(MessageId(rawValue: "s\(place)"))
    return TranscriptSearchIndex.SessionContent(
      chunks: [
        SessionSearchChunk(
          id: entry, number: 1, turn: 0, kind: .agent, author: nil, date: date, title: "",
          text: text, entries: [SessionSearchChunk.EntryRange(id: entry, range: 0..<text.count)])
      ],
      metadata: TranscriptSessionMetadata(
        name: "", slug: "s\(place)", tags: [], folder: folder, agentName: nil, recap: nil,
        lastSummary: nil))
  }

  /// An index with some sessions.
  ///
  /// - Parameters:
  ///   - label: The label of the folder of the index.
  ///   - embedder: The embedder of the index.
  ///   - contents: The content of each session.
  /// - Returns: The index.
  private static func makeIndex(
    label: String, embedder: TranscriptSearchTests.Embedder,
    contents: [SessionId: TranscriptSearchIndex.SessionContent]
  ) async -> TranscriptSearchIndex {
    let index = TranscriptSearchIndex(
      folder: makeResolvedDirectory(label: "TranscriptSearchPageTests-\(label)-\(embedder.rawValue)"),
      embedder: embedder.embedder, modelID: nil, readableFolder: { _ in true })
    await index.load()
    await index.index(contents)
    await index.waitForEmbeddings()
    return index
  }

  /// An index with ``sessionsOfAFolder`` sessions in the preferred folder and `otherCount`
  /// sessions in the other folder, each with the word ``lanternWord``.
  ///
  /// - Parameters:
  ///   - label: The label of the folder of the index.
  ///   - embedder: The embedder of the index.
  ///   - otherCount: The number of sessions of the other folder.
  /// - Returns: The index and the sessions of the preferred folder.
  private static func groupIndex(
    label: String, embedder: TranscriptSearchTests.Embedder, otherCount: Int
  ) async -> (index: TranscriptSearchIndex, preferred: Set<SessionId>) {
    var contents: [SessionId: TranscriptSearchIndex.SessionContent] = [:]
    var preferred: Set<SessionId> = []
    for place in 0..<(sessionsOfAFolder + otherCount) {
      let isPreferred = place < sessionsOfAFolder
      contents[session(place)] = content(
        place: place, folder: isPreferred ? preferredFolder : otherFolder, date: oldDate,
        text: "Light the \(lanternWord) number \(place).")
      if isPreferred {
        preferred.insert(session(place))
      }
    }
    return (await makeIndex(label: label, embedder: embedder, contents: contents), preferred)
  }

  /// An index with two sessions, each with ``hitsPerSession`` chunks that hold ``lanternWord``,
  /// so a request for the hits of one session has more than one page.
  ///
  /// - Parameter label: The label of the folder of the index.
  /// - Returns: The index.
  private static func hitsIndex(label: String) async -> TranscriptSearchIndex {
    var contents: [SessionId: TranscriptSearchIndex.SessionContent] = [:]
    for place in 0..<2 {
      let chunks = (0..<hitsPerSession).map { number -> SessionSearchChunk in
        let entry = SessionEntry.ID.agentMessage(MessageId(rawValue: "s\(place)-\(number)"))
        let text = "Light the \(lanternWord) number \(number)."
        return SessionSearchChunk(
          id: entry, number: number, turn: number, kind: .agent, author: nil, date: oldDate,
          title: "", text: text,
          entries: [SessionSearchChunk.EntryRange(id: entry, range: 0..<text.count)])
      }
      contents[session(place)] = TranscriptSearchIndex.SessionContent(
        chunks: chunks,
        metadata: TranscriptSessionMetadata(
          name: "", slug: "s\(place)", tags: [], folder: otherFolder, agentName: nil, recap: nil,
          lastSummary: nil))
    }
    return await makeIndex(label: label, embedder: .none, contents: contents)
  }

  /// An index with ``oldSessionCount`` sessions with ``oldDate`` and then ``newSessionCount``
  /// sessions with ``newDate``, each with the word ``lanternWord``.
  ///
  /// - Parameters:
  ///   - label: The label of the folder of the index.
  ///   - embedder: The embedder of the index.
  /// - Returns: The index.
  private static func dateIndex(label: String, embedder: TranscriptSearchTests.Embedder) async
    -> TranscriptSearchIndex
  {
    var contents: [SessionId: TranscriptSearchIndex.SessionContent] = [:]
    for place in 0..<(oldSessionCount + newSessionCount) {
      contents[session(place)] = content(
        place: place, folder: otherFolder, date: place < oldSessionCount ? oldDate : newDate,
        text: "Light the \(lanternWord) number \(place).")
    }
    return await makeIndex(label: label, embedder: embedder, contents: contents)
  }

  /// An index with one session with the tag `night` and one agent message with no word of the
  /// tests.
  ///
  /// - Parameter label: The label of the folder of the index.
  /// - Returns: The index.
  private static func taggedIndex(label: String) async -> TranscriptSearchIndex {
    await makeIndex(
      label: label, embedder: .none,
      contents: [
        session(0): TranscriptSearchIndex.SessionContent(
          chunks: content(place: 0, folder: otherFolder, date: oldDate, text: "The lamp.").chunks,
          metadata: TranscriptSessionMetadata(
            name: "", slug: "s0", tags: ["night"], folder: otherFolder, agentName: nil,
            recap: nil, lastSummary: nil))
      ])
  }

  /// The sessions of ``dateIndex(label:embedder:)`` with ``newDate``.
  private static let newSessions = Set(
    (oldSessionCount..<(oldSessionCount + newSessionCount)).map(session))

  /// A request of the tests over each session of the index.
  ///
  /// - Parameters:
  ///   - text: The text of the query.
  ///   - visible: The sessions that the caller can see, or `nil` for each one.
  ///   - preferredFolder: The preferred folder, or `nil`.
  ///   - limit: The most sessions of a page.
  ///   - cursor: The cursor of the page.
  ///   - filter: The text of the filter, or `nil` for no filter.
  ///   - session: The one session whose hits the request gives, or `nil` for the sessions.
  /// - Returns: The request.
  /// - Throws: The refusal of a query or a filter that does not parse.
  private static func request(
    _ text: String, visible: Set<SessionId>? = nil, preferredFolder: URL? = nil, limit: Int,
    cursor: String? = nil, filter: String? = nil, session: SessionId? = nil
  ) throws -> TranscriptIndexSearchRequest {
    TranscriptIndexSearchRequest(
      query: try SearchQuery(parsing: text, timeZone: timeZone), sessions: visible,
      preferredFolder: preferredFolder, session: session, limit: limit, cursor: cursor,
      includesExternalSessions: false,
      filter: try filter.map { try SearchQuery(parsing: $0, timeZone: timeZone) })
  }

  /// The pages of a request through each cursor, and the sessions of each page.
  ///
  /// - Parameters:
  ///   - index: The index.
  ///   - request: The request of the first page.
  /// - Returns: The sessions of each page, in order.
  /// - Throws: The error of the search.
  private static func pages(
    of index: TranscriptSearchIndex, _ request: TranscriptIndexSearchRequest
  ) async throws -> [[SessionId]] {
    var pages: [[SessionId]] = []
    var request = request
    repeat {
      let page = try await index.search(request)
      pages.append(page.sessions.map(\.session))
      request.cursor = page.nextCursor
    } while request.cursor != nil
    return pages
  }

  // MARK: - A full page

  /// A catalog where most matches do not pass a date term still gives a full page: the date
  /// term applies inside the search, before the limit.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func aDateTermThatMostMatchesFailStillGivesAFullPage(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let index = await Self.dateIndex(label: "full", embedder: embedder)

    let page = try await index.search(
      Self.request("\(Self.lanternWord) after:\(Self.middleDay)", limit: Self.datePageLimit))

    #expect(page.sessions.count == Self.datePageLimit)
  }

  // MARK: - The filter

  /// A filter leaves out a session that matches the query and does not pass the filter.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func aFilterLeavesOutAMatchingSessionThatDoesNotPassIt(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let index = await Self.dateIndex(label: "filter", embedder: embedder)

    let page = try await index.search(
      Self.request(
        Self.lanternWord, limit: Self.oldSessionCount + Self.newSessionCount,
        filter: "after:\(Self.middleDay)"))

    #expect(Set(page.sessions.map(\.session)) == Self.newSessions)
  }

  /// The total of a page with a filter counts only the sessions that pass the filter, also the
  /// sessions after the page.
  @Test func theTotalCountsOnlyTheSessionsThatPassTheFilter() async throws {
    let index = await Self.dateIndex(label: "filter-total", embedder: .none)

    let page = try await index.search(
      Self.request(
        Self.lanternWord, limit: Self.datePageLimit, filter: "after:\(Self.middleDay)"))

    #expect(page.total == Self.newSessionCount)
  }

  // MARK: - The groups of the preferred folder

  /// A page border inside the first group, then a page with the end of the first group and the
  /// start of the second, then a page inside the second group: the sessions of the preferred
  /// folder come first over all the pages.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func thePreferredFolderComesFirstOverThePages(embedder: TranscriptSearchTests.Embedder)
    async throws
  {
    let (index, preferred) = await Self.groupIndex(
      label: "borders", embedder: embedder, otherCount: Self.sessionsOfAFolder)

    let pages = try await Self.pages(
      of: index,
      Self.request(Self.lanternWord, preferredFolder: Self.preferredFolder, limit: 2))

    let order = pages.flatMap(\.self).map(preferred.contains)
    #expect(pages.map(\.count) == [2, 2, 2])
    #expect(order == [true, true, true, false, false, false])
  }

  /// A page that ends exactly at the end of the first group has a cursor, and the next page is
  /// the second group.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func aPageThatEndsAtTheEndOfTheFirstGroupHasANextPage(embedder: TranscriptSearchTests.Embedder)
    async throws
  {
    let (index, preferred) = await Self.groupIndex(
      label: "group-end", embedder: embedder, otherCount: Self.sessionsOfAFolder)

    let pages = try await Self.pages(
      of: index,
      Self.request(
        Self.lanternWord, preferredFolder: Self.preferredFolder, limit: Self.sessionsOfAFolder))

    #expect(
      pages.map { $0.map(preferred.contains) } == [[true, true, true], [false, false, false]])
  }

  /// A page that ends exactly at the end of the first group, with no match in the second group,
  /// is the last page.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func aFullFirstGroupWithAnEmptySecondGroupIsTheLastPage(
    embedder: TranscriptSearchTests.Embedder
  ) async throws {
    let (index, _) = await Self.groupIndex(label: "no-second", embedder: embedder, otherCount: 0)

    let page = try await index.search(
      Self.request(
        Self.lanternWord, preferredFolder: Self.preferredFolder, limit: Self.sessionsOfAFolder))

    #expect(page.nextCursor == nil)
  }

  /// No session comes two times over the pages.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func noSessionComesTwoTimes(embedder: TranscriptSearchTests.Embedder) async throws {
    let (index, _) = await Self.groupIndex(
      label: "once", embedder: embedder, otherCount: Self.sessionsOfAFolder)

    let sessions = try await Self.pages(
      of: index, Self.request(Self.lanternWord, preferredFolder: Self.preferredFolder, limit: 1)
    ).flatMap(\.self)

    #expect(Set(sessions).count == sessions.count)
  }

  // MARK: - The cursor

  /// A cursor of another query is not valid.
  @Test func aCursorOfAnotherQueryIsInvalid() async throws {
    let (index, _) = await Self.groupIndex(
      label: "other-query", embedder: .none, otherCount: Self.sessionsOfAFolder)
    let first = try await index.search(Self.request(Self.lanternWord, limit: 1))
    let cursor = try #require(first.nextCursor)

    await #expect(throws: SessionSearchError.invalidCursor(cursor)) {
      try await index.search(Self.request("light", limit: 1, cursor: cursor))
    }
  }

  /// A cursor of another preferred folder is not valid.
  @Test func aCursorOfAnotherPreferredFolderIsInvalid() async throws {
    let (index, _) = await Self.groupIndex(
      label: "other-folder", embedder: .none, otherCount: Self.sessionsOfAFolder)
    let first = try await index.search(Self.request(Self.lanternWord, limit: 1))
    let cursor = try #require(first.nextCursor)

    await #expect(throws: SessionSearchError.invalidCursor(cursor)) {
      try await index.search(
        Self.request(
          Self.lanternWord, preferredFolder: Self.preferredFolder, limit: 1, cursor: cursor))
    }
  }

  /// A cursor of another filter is not valid, also a cursor at the start of the second group,
  /// which holds no cursor of the registry.
  @Test func aCursorOfAnotherFilterIsInvalid() async throws {
    let (index, _) = await Self.groupIndex(
      label: "other-filter", embedder: .none, otherCount: Self.sessionsOfAFolder)
    let first = try await index.search(
      Self.request(
        Self.lanternWord, preferredFolder: Self.preferredFolder, limit: Self.sessionsOfAFolder))
    let cursor = try #require(first.nextCursor)

    await #expect(throws: SessionSearchError.invalidCursor(cursor)) {
      try await index.search(
        Self.request(
          Self.lanternWord, preferredFolder: Self.preferredFolder, limit: Self.sessionsOfAFolder,
          cursor: cursor, filter: "from:agent"))
    }
  }

  /// A cursor of another query is not valid at the start of the second group either: that cursor
  /// holds no cursor of the registry, which would tie it to the query, so the cursor itself holds
  /// the identity of the query.
  @Test func aCursorOfAnotherQueryAtAGroupStartIsInvalid() async throws {
    let (index, _) = await Self.groupIndex(
      label: "other-query-start", embedder: .none, otherCount: Self.sessionsOfAFolder)
    let first = try await index.search(
      Self.request(
        Self.lanternWord, preferredFolder: Self.preferredFolder, limit: Self.sessionsOfAFolder))
    let cursor = try #require(first.nextCursor)

    await #expect(throws: SessionSearchError.invalidCursor(cursor)) {
      try await index.search(
        Self.request(
          "light", preferredFolder: Self.preferredFolder, limit: Self.sessionsOfAFolder,
          cursor: cursor))
    }
  }

  /// A cursor of the hits of one session is not valid for the hits of another session.
  @Test func aCursorOfTheHitsOfAnotherSessionIsInvalid() async throws {
    let index = await Self.hitsIndex(label: "other-session")
    let first = try await index.search(
      Self.request(Self.lanternWord, limit: 1, session: Self.session(0)))
    let cursor = try #require(first.nextCursor)

    await #expect(throws: SessionSearchError.invalidCursor(cursor)) {
      try await index.search(
        Self.request(Self.lanternWord, limit: 1, cursor: cursor, session: Self.session(1)))
    }
  }

  /// The cursor of the hits of a session gives the next hits of the same request.
  @Test func aCursorOfTheHitsOfASessionGivesTheNextHitsOfTheSameRequest() async throws {
    let index = await Self.hitsIndex(label: "same-session")
    let first = try await index.search(
      Self.request(Self.lanternWord, limit: 1, session: Self.session(0)))
    let cursor = try #require(first.nextCursor)

    let second = try await index.search(
      Self.request(Self.lanternWord, limit: 1, cursor: cursor, session: Self.session(0)))

    #expect(second.sessions.map(\.session) == [Self.session(0)])
  }

  // MARK: - The access rule and the parent

  /// A term with the id of a session that the caller cannot see finds nothing.
  @Test(arguments: TranscriptSearchTests.Embedder.allCases)
  func aReferenceToAHiddenSessionFindsNothing(embedder: TranscriptSearchTests.Embedder)
    async throws
  {
    let (index, _) = await Self.groupIndex(
      label: "hidden", embedder: embedder, otherCount: Self.sessionsOfAFolder)

    let page = try await index.search(
      Self.request("@\(Self.session(1).rawValue)", visible: [Self.session(0)], limit: 1))

    #expect(page.sessions.isEmpty)
  }

  /// A message with no date of its own has no `updated`: it does not take the date of its
  /// session, so `after:` does not match it.
  @Test func aMessageWithNoDateDoesNotMatchAfter() async throws {
    let undated = Self.session(0)
    let index = await Self.makeIndex(
      label: "no-date", embedder: .none,
      contents: [
        undated: TranscriptSearchIndex.SessionContent(
          chunks: Self.content(
            place: 0, folder: Self.otherFolder, date: nil, text: "The \(Self.lanternWord).")
            .chunks,
          metadata: TranscriptSessionMetadata(
            name: "", slug: "s0", tags: [], folder: Self.otherFolder, agentName: nil,
            recap: nil, lastSummary: nil, updated: Self.newDate))
      ])

    let page = try await index.search(
      Self.request("from:agent after:\(Self.middleDay)", limit: 1))

    #expect(page.sessions.isEmpty)
  }

  /// A chunk takes the tags of its session: a tag term finds the messages of a tagged session.
  @Test func aChunkTakesTheTagsOfItsSession() async throws {
    let index = await Self.taggedIndex(label: "tags")

    let page = try await index.search(Self.request("from:agent #night", limit: 1))

    #expect(page.sessions.first?.hits.first?.kind == .agent)
  }

  /// A hit gives the metadata keys that it matched: a tag term matches the key `tags`.
  @Test func aHitGivesTheKeysThatItMatched() async throws {
    let index = await Self.taggedIndex(label: "matched-keys")

    let page = try await index.search(Self.request("#night", limit: 1))

    #expect(page.sessions.first?.hits.first?.matchedKeys == [SearchMetadata.Key.tags])
  }

  /// The session item and the messages of a session that match are one result.
  @Test func aSessionAndItsMessagesAreOneResult() async throws {
    let session = Self.session(0)
    let index = await Self.makeIndex(
      label: "one-group", embedder: .none,
      contents: [
        session: TranscriptSearchIndex.SessionContent(
          chunks: Self.content(
            place: 0, folder: Self.otherFolder, date: Self.oldDate,
            text: "The \(Self.lanternWord).").chunks,
          metadata: TranscriptSessionMetadata(
            name: "\(Self.lanternWord) notes", slug: "s0", tags: [], folder: Self.otherFolder,
            agentName: nil, recap: nil, lastSummary: nil))
      ])

    let page = try await index.search(Self.request(Self.lanternWord, limit: 2))

    #expect(page.sessions.map(\.hitCount) == [2])
  }
}
