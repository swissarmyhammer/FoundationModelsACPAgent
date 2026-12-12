import Foundation
import FoundationModelsACP
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool
import ULID

extension TranscriptSearchIndex {
  /// The most hits of one session in a page, with no `session` request (D207 (c)).
  static let hitsOfASession = 3

  /// The most characters of the snippet of a hit: "about 200 characters" of D207 (c) (3).
  static let snippetLength = 200

  /// One page of the sessions that match a request (D207 (c), (d), (e); steps B7 and B8 of the
  /// Multitool card ^3szpszn).
  ///
  /// The registry does the search: it applies each term of the query, the filter, the default
  /// query of the catalog and the access rule, ranks, pages and groups the chunk items by their
  /// session. This method writes no filter and no order of its own. Its parts:
  ///
  /// - The access rule goes to the registry as `visible:`, through the session of each item: the
  ///   sessions of ``TranscriptIndexSearchRequest/sessions`` that the index holds. The same
  ///   sessions go to `canSeeTarget:`, so a reference to another session is not there for any
  ///   term.
  /// - Each list (the sessions, and the sessions of other agents) is one group, or two groups
  ///   with a preferred folder: first the sessions of that folder, then the others. Each group is
  ///   one search, in the order of the registry, over all the pages, with one cursor
  ///   (``TranscriptSearchCursor``).
  /// - A session gives at most ``hitsOfASession`` hits. A `session` request gives the hits of
  ///   that session, paged by the limit, and their count.
  /// - The folder of a session of the page that the process cannot read goes into the
  ///   unavailable folders.
  ///
  /// A session id can be any string (^bm6spcd): the client index of an app holds the sessions
  /// of other ACP agents, whose session ids are UUIDs or other strings.
  ///
  /// - Parameter request: The request.
  /// - Returns: The page.
  /// - Throws: `SessionSearchError.invalidCursor` with the cursor of the request for a cursor
  ///   that a search of this query, this filter and this preferred folder did not give, or an
  ///   error of the searcher.
  public func search(_ request: TranscriptIndexSearchRequest) async throws
    -> TranscriptIndexSearchPage
  {
    let searcher = await loadedSearcher()
    let preferredPath = request.preferredFolder.map(Self.standardPath(of:))
    let cursor = try TranscriptSearchCursor.cursor(
      of: request.cursor, preferredFolder: preferredPath, filter: request.filter,
      query: request.query, session: request.session?.rawValue)
    let scope = scope(of: request, preferredPath: preferredPath)
    let search = TranscriptGroupSearch(
      searcher: searcher, query: request.query, filter: request.filter,
      canSeeTarget: scope.canSeeTarget, cursorText: request.cursor ?? "")
    do {
      if let session = request.session {
        return try await hitPage(
          of: session, request: request, cursor: cursor, scope: scope, search: search)
      }
      return try await sessionPage(of: request, cursor: cursor, scope: scope, search: search)
    } catch is SearchCursorMismatch {
      throw SessionSearchError.invalidCursor(request.cursor ?? "")
    }
  }

  /// One page of the sessions that match a request of the search of Multitool, whose sessions
  /// are ULIDs (step B1 of the Multitool card ^3szpszn).
  ///
  /// The search is the search by session id (``search(_:)-(TranscriptIndexSearchRequest)``)
  /// over the sessions that the host shows now and that the caller can see, whose ids are
  /// ULIDs. The session directory gives the id of each session as the text of its ULID.
  ///
  /// - Parameters:
  ///   - request: The request of Multitool.
  ///   - shownSessions: The sessions that the session directory shows now. An item of another
  ///     session is not visible.
  /// - Returns: The page, with the ULID of each session.
  /// - Throws: `SessionSearchError.invalidCursor` for a cursor that a search of this query and
  ///   this filter did not give, or an error of the searcher.
  public func search(_ request: SessionQueryRequest, shownSessions: Set<SessionId>)
    async throws -> SessionQueryPage
  {
    let shown = shownSessions.filter { ULID(ulidString: $0.rawValue) != nil }
    let visible = request.visible.map { Set($0.map(Self.sessionId(of:))) }
    let page = try await search(
      TranscriptIndexSearchRequest(
        query: request.query, sessions: visible.map(shown.intersection) ?? shown,
        preferredFolder: request.preferredFolder, session: request.session.map(Self.sessionId(of:)),
        limit: request.limit, cursor: request.cursor,
        includesExternalSessions: request.includesExternalSessions, filter: request.filter))
    return SessionQueryPage(
      sessions: page.sessions.compactMap(Self.multitoolResult(of:)),
      externalSessions: page.externalSessions, nextCursor: page.nextCursor,
      unavailableFolders: page.unavailableFolders, unknownKeys: page.unknownKeys,
      total: page.total)
  }

  /// The ACP session id of a ULID: its text.
  ///
  /// - Parameter ulid: The ULID.
  /// - Returns: The session id.
  private static func sessionId(of ulid: ULID) -> SessionId {
    SessionId(rawValue: ulid.description)
  }

  /// The result of Multitool of a session whose id is a ULID.
  ///
  /// The search of Multitool searches only the sessions whose ids are ULIDs, so each of its
  /// results has a ULID. A miss is a programmer error.
  ///
  /// - Parameter result: The result by session id.
  /// - Returns: The result with the ULID of the session, or `nil` when the id is not a ULID.
  private static func multitoolResult(of result: TranscriptIndexSearchResult)
    -> SessionQueryResult?
  {
    guard let ulid = ULID(ulidString: result.session.rawValue) else {
      assertionFailure("the search of Multitool gave a session whose id is not a ULID")
      ACPAgentTelemetry.logger(.transcriptSearch).error(
        "The transcript search of Multitool gave a session whose id is not a ULID.",
        metadata: ACPAgentTelemetry.sessionMetadata(result.session))
      return nil
    }
    return SessionQueryResult(session: ulid, hitCount: result.hitCount, hits: result.hits)
  }

  /// The path of a folder to compare two folders: the standard file path, as the `folder`
  /// metadata of a session has it.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The path.
  static func standardPath(of folder: URL) -> String {
    folder.standardizedFileURL.path
  }

  /// The sessions and the sessions of other agents that a request can see now, in their groups.
  ///
  /// - Parameters:
  ///   - request: The request.
  ///   - preferredPath: The standard path of the preferred folder, or `nil`.
  /// - Returns: The scope.
  private func scope(of request: TranscriptIndexSearchRequest, preferredPath: String?)
    -> TranscriptSearchScope
  {
    let shown = sessions.filter { request.sessions?.contains($0.key) ?? true }
    var folders: [String: URL] = [:]
    for (session, held) in shown {
      folders[TranscriptSearchItem.sessionKey(of: session)] = held.metadata.folder
    }
    let externalFolders = externalItems.mapValues { $0.externalSummary?.cwd }
    return TranscriptSearchScope(
      sessionFolders: folders, externalFolders: externalFolders, preferredPath: preferredPath,
      limitsTargets: request.sessions != nil)
  }

  /// The page of a request with no `session`: the two lists, each in its groups, and the number
  /// of the sessions that match the query and pass the filter
  /// (``TranscriptGroupSearch/matchCount(of:)``).
  ///
  /// - Parameters:
  ///   - request: The request.
  ///   - cursor: The cursor of the page.
  ///   - scope: The sessions that the request can see.
  ///   - search: The search of the registry.
  /// - Returns: The page.
  /// - Throws: The errors of the searcher and of the cursor.
  private func sessionPage(
    of request: TranscriptIndexSearchRequest, cursor: TranscriptSearchCursor,
    scope: TranscriptSearchScope, search: TranscriptGroupSearch
  ) async throws -> TranscriptIndexSearchPage {
    let limit = max(1, request.limit)
    let sessions = try await search.page(
      of: scope.sessionList, from: cursor.sessions, limit: limit,
      hitsPerGroup: Self.hitsOfASession, snippet: .characters(Self.snippetLength))
    let externalPlace = request.includesExternalSessions ? cursor.externalSessions : nil
    let external = try await search.page(
      of: scope.externalList, from: externalPlace, limit: limit, hitsPerGroup: 1, snippet: nil)
    let results = sessions.groups.compactMap(Self.result(of:))
    let queryTerms = Set(Tokenizer.tokenize(text: request.query.rankingText))
    let next =
      sessions.next == nil && external.next == nil
      ? nil
      : cursor.next(sessions: sessions.next, externalSessions: external.next)
    return TranscriptIndexSearchPage(
      sessions: results,
      externalSessions: external.groups.compactMap { group in
        group.hits.first?.item.externalSummary.map {
          Self.externalResult(of: $0, queryTerms: queryTerms)
        }
      },
      nextCursor: next?.text,
      unavailableFolders: unavailableFolders(of: results.map(\.session)),
      unknownKeys: try await search.unknownKeys(
        visible: externalPlace == nil
          ? scope.sessionList.everyItem : scope.sessionList.or(scope.externalList)),
      total: try await search.matchCount(of: scope.sessionList))
  }

  /// The page of a `session` request (Find Next Hit): the hits of the one session, paged by the
  /// limit, with their count. A session that the request cannot see gives no result. The total
  /// is 1 when the session matches, else 0.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - request: The request.
  ///   - cursor: The cursor of the page.
  ///   - scope: The sessions that the request can see.
  ///   - search: The search of the registry.
  /// - Returns: The page.
  /// - Throws: The errors of the searcher and of the cursor.
  private func hitPage(
    of session: SessionId, request: TranscriptIndexSearchRequest,
    cursor: TranscriptSearchCursor, scope: TranscriptSearchScope, search: TranscriptGroupSearch
  ) async throws -> TranscriptIndexSearchPage {
    let list = scope.sessionList.only(TranscriptSearchItem.sessionKey(of: session))
    let hits = try await search.hits(
      of: list, from: cursor.sessions, limit: max(1, request.limit),
      snippet: .characters(Self.snippetLength))
    let hitCount = try await search.hitCount(of: list)
    let results =
      hits.hits.isEmpty
      ? []
      : [
        TranscriptIndexSearchResult(
          session: session, hitCount: hitCount, hits: hits.hits.map(\.sessionSearchHit))
      ]
    return TranscriptIndexSearchPage(
      sessions: results, externalSessions: [],
      nextCursor: hits.next.map { cursor.next(sessions: $0, externalSessions: nil).text },
      unavailableFolders: unavailableFolders(of: results.map(\.session)),
      unknownKeys: hits.unknownKeys, total: hitCount > 0 ? 1 : 0)
  }

  /// The result of one group of the list of the sessions.
  ///
  /// - Parameter group: The group: the matches of one session.
  /// - Returns: The result, or `nil` for a group with no hit.
  private static func result(of group: SearchGroup<TranscriptSearchItem>)
    -> TranscriptIndexSearchResult?
  {
    guard let session = group.hits.first?.item.sessionId else {
      return nil
    }
    return TranscriptIndexSearchResult(
      session: session, hitCount: group.hitCount, hits: group.hits.map(\.sessionSearchHit))
  }

  /// The folders of some sessions that the process cannot read now, each one time, in order.
  ///
  /// - Parameter sessions: The sessions of a page.
  /// - Returns: The folders.
  private func unavailableFolders(of sessions: [SessionId]) -> [URL] {
    var unavailable: [URL] = []
    for folder in sessions.compactMap({ self.sessions[$0]?.metadata.folder })
    where !readableFolder(folder) && !unavailable.contains(folder) {
      unavailable.append(folder)
    }
    return unavailable
  }
}

/// The items of one list of a page of the transcript search, in its groups: the sessions, or the
/// sessions of other agents.
struct TranscriptSearchList: Sendable {
  /// The members of each group, in the order of the groups: session keys, or the ids of external
  /// items.
  let groups: [Set<String>]

  /// The member of the item with an id, or `nil` for an item that is in no group of the list.
  let member: @Sendable (String) -> String?

  /// The access rule of one group, for `visible:` of the registry.
  ///
  /// - Parameter group: The place of the group.
  /// - Returns: The rule.
  func visible(group: Int) -> @Sendable (String) -> Bool {
    let members = groups[group]
    let member = member
    return { id in member(id).map(members.contains) ?? false }
  }

  /// The number of the members of each group together.
  var memberCount: Int {
    groups.reduce(0) { $0 + $1.count }
  }

  /// The access rule of each group together.
  var everyItem: @Sendable (String) -> Bool {
    let members = groups.reduce(into: Set<String>()) { $0.formUnion($1) }
    let member = member
    return { id in member(id).map(members.contains) ?? false }
  }

  /// The access rule of the items of this list and of another list.
  ///
  /// - Parameter other: The other list.
  /// - Returns: The rule.
  func or(_ other: TranscriptSearchList) -> @Sendable (String) -> Bool {
    let mine = everyItem
    let theirs = other.everyItem
    return { id in mine(id) || theirs(id) }
  }

  /// This list with one group: the one member, when the list has it, or no member.
  ///
  /// - Parameter key: The member.
  /// - Returns: The list.
  func only(_ key: String) -> TranscriptSearchList {
    let has = groups.contains { $0.contains(key) }
    return TranscriptSearchList(groups: [has ? [key] : []], member: member)
  }
}

/// The sessions and the sessions of other agents that one request can see now.
struct TranscriptSearchScope: Sendable {
  /// The list of the sessions: their session keys, in the groups of the preferred folder.
  let sessionList: TranscriptSearchList

  /// The list of the sessions of other agents: the ids of their items, in the groups of the
  /// preferred folder.
  let externalList: TranscriptSearchList

  /// The rule of the registry for the target of a reference (`canSeeTarget:`), or `nil` when
  /// the request can see each session.
  let canSeeTarget: TargetVisibility?

  /// Makes the scope.
  ///
  /// - Parameters:
  ///   - sessionFolders: The folder of each session that the request can see, by session key.
  ///   - externalFolders: The folder of each session of another agent, by item id, or `nil`
  ///     for a session with no folder.
  ///   - preferredPath: The standard path of the preferred folder, or `nil`.
  ///   - limitsTargets: True when the request can see only some sessions.
  init(
    sessionFolders: [String: URL], externalFolders: [String: URL?], preferredPath: String?,
    limitsTargets: Bool
  ) {
    sessionList = TranscriptSearchList(
      groups: Self.groups(
        of: sessionFolders.mapValues { Optional($0) }, preferredPath: preferredPath),
      member: TranscriptSearchItem.sessionKey(ofItemID:))
    externalList = TranscriptSearchList(
      groups: Self.groups(of: externalFolders, preferredPath: preferredPath),
      member: { id in id.hasPrefix(TranscriptSearchItem.externalIDPrefix) ? id : nil })
    let keys = Set(sessionFolders.keys)
    let rule: TargetVisibility = { reference in
      reference.noun != SessionQueryRequest.sessionNoun || keys.contains(reference.id)
    }
    canSeeTarget = limitsTargets ? rule : nil
  }

  /// The groups of the members of a list: one group with no preferred folder, else first the
  /// members of that folder and then the others.
  ///
  /// - Parameters:
  ///   - folders: The folder of each member, or `nil` for a member with no folder.
  ///   - preferredPath: The standard path of the preferred folder, or `nil`.
  /// - Returns: The groups.
  private static func groups(of folders: [String: URL?], preferredPath: String?)
    -> [Set<String>]
  {
    guard let preferredPath else {
      return [Set(folders.keys)]
    }
    let preferred = Set(
      folders.filter { $0.value.map(TranscriptSearchIndex.standardPath(of:)) == preferredPath }
        .keys)
    return [preferred, Set(folders.keys).subtracting(preferred)]
  }
}

/// The searches of the registry for one request: the query, the filter, the rule for the target
/// of a reference, and the text of the cursor of the request for an error. Each search gives the
/// filter to the registry, so a session that does not pass it is in no page, no count and no
/// test for a match.
struct TranscriptGroupSearch: Sendable {
  /// The searcher of the index.
  let searcher: TranscriptSearchIndex.Searcher

  /// The query of the request.
  let query: SearchQuery

  /// The filter of the request, or `nil` for none.
  let filter: SearchQuery?

  /// The rule of the registry for the target of a reference, or `nil`.
  let canSeeTarget: TargetVisibility?

  /// The text of the cursor of the request, for the error of a cursor that does not read.
  let cursorText: String

  /// One page of a list: the groups of the registry from a place, group after group, until the
  /// page has `limit` groups or the list has no more.
  ///
  /// When the page is full at the end of a group, the next groups are searched for one match,
  /// so the place of the next page is `nil` exactly when the list has no more.
  ///
  /// - Parameters:
  ///   - list: The list.
  ///   - start: The place of the page, or `nil` for a list with no more.
  ///   - limit: The most groups of the page. At least one.
  ///   - hitsPerGroup: The most hits of a group.
  ///   - snippet: The form of the snippets, or `nil` for none.
  /// - Returns: The groups of the page, and the place of the next page, or `nil`.
  /// - Throws: The errors of the searcher and of the cursor.
  func page(
    of list: TranscriptSearchList, from start: TranscriptSearchCursor.Place?, limit: Int,
    hitsPerGroup: Int, snippet: SearchSnippet.Form?
  ) async throws -> (
    groups: [SearchGroup<TranscriptSearchItem>], next: TranscriptSearchCursor.Place?
  ) {
    guard var place = start else {
      return ([], nil)
    }
    var found: [SearchGroup<TranscriptSearchItem>] = []
    while place.group < list.groups.count {
      let visible = list.visible(group: place.group)
      let wanted = limit - found.count
      guard wanted > 0 else {
        if try await hasMatch(visible: visible) {
          return (found, place)
        }
        place = TranscriptSearchCursor.Place(group: place.group + 1, registryCursor: nil)
        continue
      }
      let page = try await searcher.searchGroups(
        query: query, filter: filter, limit: wanted, hitsPerGroup: hitsPerGroup,
        snippet: snippet,
        cursor: try place.searchCursor(of: cursorText), visible: visible,
        canSeeTarget: canSeeTarget)
      found += page.groups
      if let next = page.next {
        return (
          found,
          TranscriptSearchCursor.Place(group: place.group, registryCursor: next.description)
        )
      }
      place = TranscriptSearchCursor.Place(group: place.group + 1, registryCursor: nil)
    }
    return (found, nil)
  }

  /// One page of the hits of the first group of a list, with no group of the registry.
  ///
  /// - Parameters:
  ///   - list: The list, with one group.
  ///   - start: The place of the page, or `nil` for a list with no more.
  ///   - limit: The most hits of the page.
  ///   - snippet: The form of the snippets.
  /// - Returns: The hits, the place of the next page, and the unknown keys of the query.
  /// - Throws: The errors of the searcher and of the cursor.
  func hits(
    of list: TranscriptSearchList, from start: TranscriptSearchCursor.Place?, limit: Int,
    snippet: SearchSnippet.Form
  ) async throws -> (
    hits: [SearchHit<TranscriptSearchItem>], next: TranscriptSearchCursor.Place?,
    unknownKeys: [String]
  ) {
    guard let start else {
      return ([], nil, [])
    }
    let page = try await searcher.search(
      query: query, filter: filter, limit: limit, snippet: snippet,
      cursor: try start.searchCursor(of: cursorText), visible: list.visible(group: 0),
      canSeeTarget: canSeeTarget)
    return (
      page.hits,
      page.next.map { TranscriptSearchCursor.Place(group: 0, registryCursor: $0.description) },
      page.unknownKeys
    )
  }

  /// The number of the matches of the first group of a list: one session, with its session item
  /// in the group of its chunks.
  ///
  /// - Parameter list: The list, with one group.
  /// - Returns: The number of the matches.
  /// - Throws: The errors of the searcher.
  func hitCount(of list: TranscriptSearchList) async throws -> Int {
    let page = try await searcher.searchGroups(
      query: query, filter: filter, limit: 1, hitsPerGroup: 0, snippet: nil,
      visible: list.visible(group: 0), canSeeTarget: canSeeTarget)
    return page.groups.first?.hitCount ?? 0
  }

  /// The number of the sessions of a list that match the query and pass the filter: the groups of
  /// one search of the registry
  /// over each group of the list, with no hit and no snippet. A list cannot give more groups
  /// than it has members, so the number of its members is the limit of the search, and the
  /// search gives each group on one page.
  ///
  /// - Parameter list: The list.
  /// - Returns: The number of the sessions that match.
  /// - Throws: The errors of the searcher.
  func matchCount(of list: TranscriptSearchList) async throws -> Int {
    let members = list.memberCount
    guard members > 0 else {
      return 0
    }
    return try await searcher.searchGroups(
      query: query, filter: filter, limit: members, hitsPerGroup: 0, snippet: nil,
      visible: list.everyItem, canSeeTarget: canSeeTarget
    ).groups.count
  }

  /// The keys of the query and of the filter that no item has which the caller can see. A search
  /// with the limit 0 ranks nothing and gives only these keys.
  ///
  /// - Parameter visible: The items that the caller can see.
  /// - Returns: The keys.
  /// - Throws: The errors of the searcher.
  func unknownKeys(visible: @escaping @Sendable (String) -> Bool) async throws -> [String] {
    try await searcher.search(
      query: query, filter: filter, limit: 0, snippet: nil, visible: visible,
      canSeeTarget: canSeeTarget
    ).unknownKeys
  }

  /// True when a group has one match or more.
  ///
  /// - Parameter visible: The access rule of the group.
  /// - Returns: True for a match.
  /// - Throws: The errors of the searcher.
  private func hasMatch(visible: @escaping @Sendable (String) -> Bool) async throws -> Bool {
    try await !searcher.searchGroups(
      query: query, filter: filter, limit: 1, hitsPerGroup: 0, snippet: nil, visible: visible,
      canSeeTarget: canSeeTarget
    ).groups.isEmpty
  }
}
