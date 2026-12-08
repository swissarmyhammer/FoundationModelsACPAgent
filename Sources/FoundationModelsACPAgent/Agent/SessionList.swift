import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

extension RoutedACPAgent {
  /// Lists the persisted sessions: the wire surface over
  /// `TranscriptStore`'s listable-record read and its pages.
  ///
  /// ACP gives `session/list` a cursor and no page size, so each page
  /// has `ListPaging.defaultSize` sessions, the default of the shared
  /// page request.
  ///
  /// A `cwd` filter reads one project; an unknown directory gives an
  /// empty array, not an error. An unfiltered request goes
  /// cross-project through the project store of the home
  /// (``AgentHome/projectsDirectory``). The method is baseline in
  /// ACP v2, so it is never capability-gated — only the order rule
  /// applies.
  ///
  /// The filter of the Trash in `_meta.sah.trash` (`SAH.TrashFilter`)
  /// chooses the sessions: with no filter, or `exclude`, a session in the
  /// Trash is not listed; `only` lists only the sessions in the Trash;
  /// `include` lists both. Each listed session in the Trash has its trash
  /// time in `_meta.sah.trashed.at` (`SAH.Trashed`).
  ///
  /// - Parameter params: The request: the optional `cwd` filter and
  ///   the optional opaque `cursor` from a previous response.
  /// - Returns: One page of `SessionInfo` records, sorted `updatedAt`
  ///   descending with a descending `sessionId` tiebreak, and the next
  ///   page's cursor when more sessions remain.
  /// - Throws: The order rule's invalid-request error, an
  ///   invalid-params error for a relative `cwd`, for a cursor this
  ///   agent did not mint or for a Trash filter that is not known, or
  ///   whatever the store read throws.
  public func listSessions(_ params: ListSessionsRequest) async throws -> ListSessionsResponse {
    try listSessions(params, from: .direct)
  }

  /// Lists the persisted sessions for one connection: the work of
  /// ``listSessions(_:)``.
  ///
  /// - Parameters:
  ///   - params: The request: the optional `cwd` filter and the optional
  ///     opaque `cursor` from a previous response.
  ///   - caller: The connection of the request.
  /// - Returns: One page of `SessionInfo` records.
  /// - Throws: The errors that ``listSessions(_:)`` names.
  func listSessions(_ params: ListSessionsRequest, from caller: ConnectionId) throws
    -> ListSessionsResponse
  {
    try requireInitialized(before: ACPMethod.sessionList, from: caller)
    let trashFilter = try SAH.TrashFilter.extract(from: params.meta)
    let records: [SessionRecord]
    if let cwd = params.cwd {
      records = try listableRecords(
        inProject: SessionSetup.validatedWorkingDirectory(
          path: cwd.rawValue, field: .cwd))
    } else {
      records = try allListableRecords()
    }
    let cursor = params.cursor?.rawValue
    let page: Page<SessionRecord>
    do {
      page = try TranscriptStore.page(
        of: records.filter { Self.passes($0, trashFilter) },
        request: PageRequest(size: nil, cursor: cursor),
        // The Trash filter is a part of the identity of the list: a cursor of
        // another filter gives the invalid-cursor refusal.
        list: PageList(TranscriptStore.listName, parts: [trashFilter.rawValue]))
    } catch PageError.invalidCursor {
      // Only a request with a cursor can have an invalid cursor.
      throw RequestError.invalidSessionListCursor(cursor ?? "")
    }
    return ListSessionsResponse(
      sessions: page.items.compactMap { SessionInfo(record: $0) },
      nextCursor: page.nextCursor.map(SessionListCursor.init(rawValue:)))
  }

  /// Whether a record passes the filter of the Trash of `session/list`.
  ///
  /// - Parameters:
  ///   - record: The record of one session.
  ///   - filter: The filter of the request.
  /// - Returns: `true` when the list gives the session.
  private static func passes(_ record: SessionRecord, _ filter: SAH.TrashFilter) -> Bool {
    switch filter {
    case .exclude:
      record.facts.trashedAt == nil
    case .only:
      record.facts.trashedAt != nil
    case .include:
      true
    }
  }

  /// The listable records of one project, read from the recording root
  /// in the project, where `session/new` records (D187).
  ///
  /// - Parameter workingDirectory: The project's absolute working
  ///   directory.
  /// - Returns: The records, in listing order.
  /// - Throws: Whatever the configuration load or the store read
  ///   throws.
  private func listableRecords(inProject workingDirectory: URL) throws -> [SessionRecord] {
    let store = TranscriptStore(name: name, projectsDirectory: home.projectsDirectory)
    return try store.sessions(inProject: workingDirectory)
  }

  /// The merged listable records of every project in the project store
  /// of the home, one record for each session.
  ///
  /// Two projects whose configurations name one shared absolute
  /// recording root each list that root's sessions, so the merge keeps
  /// the first record of each `sessionId` and a page walk sees every
  /// session once.
  ///
  /// - Returns: The merged records; ``listSessions(_:)`` sorts and
  ///   pages them.
  /// - Throws: Whatever the project store read or a project's record read
  ///   throws.
  private func allListableRecords() throws -> [SessionRecord] {
    let merged = try ProjectStore(directory: home.projectsDirectory)
      .projects()
      .flatMap { project in
        try listableRecords(
          inProject: URL(fileURLWithPath: project.path, isDirectory: true))
      }
    var listedSessionIds: Set<ULID> = []
    return merged.filter { listedSessionIds.insert($0.sessionId).inserted }
  }
}

extension SessionInfo {
  /// The wire projection of one session record: `title`, `updatedAt`
  /// (RFC 3339), and the complete ordered `additionalDirectories` are
  /// always filled.
  ///
  /// The schema requires an absolute `cwd`, and Router records the
  /// absolute working folder of each session; a damaged record whose
  /// `cwd` is not absolute cannot go on the wire, so the projection gives
  /// `nil` and the listing drops that record. A directory entry that is
  /// not absolute is dropped from the list for the same reason. A stored
  /// record is not a request, so there is no client to answer: dropping
  /// is the whole remedy.
  ///
  /// A session in the Trash has its trash time in `_meta.sah.trashed.at`
  /// (`SAH.Trashed`).
  ///
  /// - Parameter record: The record of one session folder.
  init?(record: SessionRecord) {
    guard let cwd = AbsolutePath(absolute: record.workingDirectory.standardizedFileURL.path) else {
      return nil
    }
    self.init(
      cwd: cwd,
      sessionId: SessionId(rawValue: record.sessionId.description),
      additionalDirectories: record.additionalDirectories.compactMap { directory in
        AbsolutePath(absolute: directory.path)
      },
      title: record.facts.title,
      updatedAt: PromptExecution.rfc3339(record.updatedAt),
      // The inject encodes one date into a new object, which does not fail.
      meta: record.facts.trashedAt.flatMap { try? SAH.Trashed(at: $0).inject(into: nil) })
  }
}

extension RequestError {
  /// The invalid-cursor refusal: JSON-RPC invalid params
  /// with the refused token in `data`, so a client that persisted or
  /// built a token — which the spec forbids — sees which one was
  /// refused.
  ///
  /// - Parameter token: The refused cursor token.
  /// - Returns: The typed invalid-params error.
  static func invalidSessionListCursor(_ token: String) -> RequestError {
    RequestError(
      code: .invalidParams,
      message: RequestError.invalidParams.message,
      data: .object(["cursor": .string(token)]))
  }
}
