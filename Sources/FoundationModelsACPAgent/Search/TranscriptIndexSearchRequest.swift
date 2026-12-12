import Foundation
import FoundationModelsACP
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool

/// One search of a ``TranscriptSearchIndex`` by ACP session id (^bm6spcd, ^zjbkcwk).
///
/// The fields are the fields of the `SessionQueryRequest` of Multitool, but the sessions are ACP
/// ``SessionId`` values, not ULIDs. A session id can be any string. The client index of an app
/// holds the sessions of other ACP agents, whose session ids are UUIDs or other strings, and it
/// uses this request.
///
/// The query and the filter are `SearchQuery` values of the registry, as they are: this package
/// parses nothing and applies no filter of its own. The registry applies each term, the filter,
/// the default query of the catalog and the access rule (``sessions``) inside the search.
public struct TranscriptIndexSearchRequest: Sendable, Equatable {
  /// The query, with each value that depends on the caller resolved.
  public var query: SearchQuery

  /// The filter, with each value that depends on the caller resolved, or `nil` for no filter.
  ///
  /// The filter only tests: a session that does not pass it is not on the page and is not in
  /// the total, and its plain words do not rank. A cursor of another filter is not valid.
  public var filter: SearchQuery?

  /// The sessions that the caller can see, or `nil` for each session of the index. This is the
  /// access rule: no term of ``query`` can make it wider. It does not apply to the sessions of
  /// other agents.
  public var sessions: Set<SessionId>?

  /// The folder whose sessions come first in each list of the page, or `nil` (D207 (d)).
  public var preferredFolder: URL?

  /// The one session whose hits the search gives, for Find Next Hit, or `nil` to search each
  /// session of ``sessions``.
  public var session: SessionId?

  /// The most sessions of each list of one page. With ``session``, the most hits.
  public var limit: Int

  /// The cursor of the page, as the last page gave it, or `nil` for the first page.
  public var cursor: String?

  /// True when the page also gives the sessions of other agents that match.
  public var includesExternalSessions: Bool

  /// Makes a request.
  ///
  /// - Parameters:
  ///   - query: The query.
  ///   - sessions: The sessions that the caller can see, or `nil` for each session.
  ///   - preferredFolder: The folder whose sessions come first, or `nil`.
  ///   - session: The one session whose hits the search gives, or `nil`.
  ///   - limit: The most sessions of each list of the page.
  ///   - cursor: The cursor of the page, or `nil` for the first page.
  ///   - includesExternalSessions: True when the page also gives the sessions of other agents.
  ///   - filter: The filter, or `nil` (the default) for no filter.
  public init(
    query: SearchQuery, sessions: Set<SessionId>?, preferredFolder: URL?, session: SessionId?,
    limit: Int, cursor: String?, includesExternalSessions: Bool, filter: SearchQuery? = nil
  ) {
    self.query = query
    self.filter = filter
    self.sessions = sessions
    self.preferredFolder = preferredFolder
    self.session = session
    self.limit = limit
    self.cursor = cursor
    self.includesExternalSessions = includesExternalSessions
  }
}

/// One session that matches a search of a ``TranscriptSearchIndex`` by ACP session id, with its
/// hits (^bm6spcd). The fields are the fields of the `SessionQueryResult` of Multitool, but the
/// session is an ACP ``SessionId``, which can be any string. It has no score: the order of the
/// page is the result.
public struct TranscriptIndexSearchResult: Sendable, Equatable {
  /// The id of the session.
  public var session: SessionId

  /// The number of hits of the session. It can be larger than the number of ``hits``.
  public var hitCount: Int

  /// The hits of the session, in the order of the search.
  public var hits: [SessionSearchHit]

  /// Makes a result.
  ///
  /// - Parameters:
  ///   - session: The id of the session.
  ///   - hitCount: The number of hits of the session.
  ///   - hits: The hits of the session, in the order of the search.
  public init(session: SessionId, hitCount: Int, hits: [SessionSearchHit]) {
    self.session = session
    self.hitCount = hitCount
    self.hits = hits
  }
}

/// One page of a search of a ``TranscriptSearchIndex`` by ACP session id (^bm6spcd). The fields
/// are the fields of the `SessionQueryPage` of Multitool, with ``TranscriptIndexSearchResult``
/// sessions.
public struct TranscriptIndexSearchPage: Sendable, Equatable {
  /// The sessions that match, in the order of the search: first the sessions of the preferred
  /// folder, then the others.
  public var sessions: [TranscriptIndexSearchResult]

  /// The sessions of other agents that match, in the order of the search: first the sessions of
  /// the preferred folder, then the others.
  public var externalSessions: [ExternalSessionQueryResult]

  /// The cursor of the next page, or `nil` when the two lists have no more.
  public var nextCursor: String?

  /// The folders of the sessions of the page that the process cannot read now.
  public var unavailableFolders: [URL]

  /// The metadata keys that the query names and that no item has which the caller can see.
  public var unknownKeys: [String]

  /// The count of the sessions that match the query (not of the sessions of other agents), or
  /// `nil` when the search does not count them.
  public var total: Int?

  /// Makes a page.
  ///
  /// - Parameters:
  ///   - sessions: The sessions that match.
  ///   - externalSessions: The sessions of other agents that match.
  ///   - nextCursor: The cursor of the next page, or `nil`.
  ///   - unavailableFolders: The folders that the process cannot read now.
  ///   - unknownKeys: The keys of the query that no visible item has.
  ///   - total: The count of the sessions that match, or `nil` (the default) when the search
  ///     does not count them.
  public init(
    sessions: [TranscriptIndexSearchResult], externalSessions: [ExternalSessionQueryResult],
    nextCursor: String?, unavailableFolders: [URL], unknownKeys: [String], total: Int? = nil
  ) {
    self.sessions = sessions
    self.externalSessions = externalSessions
    self.nextCursor = nextCursor
    self.unavailableFolders = unavailableFolders
    self.unknownKeys = unknownKeys
    self.total = total
  }
}
