import Foundation
import FoundationModelsExtras
import FoundationModelsRouter

/// The read side of the transcripts: the browse records `session/list`
/// serves, their pages, the cross-project project read, and one
/// session's ordered event stream.
///
/// **The pages**: the store cuts a page with the shared
/// `ListPaging.page(of:id:order:request:)` of FoundationModelsExtras, in
/// ``listingOrder``. A `PageRequest` with no size gives
/// `ListPaging.defaultSize` records, and there is no largest size.
///
/// The listing reads the session folders of a recording root through
/// Router's `RouterSessionDirectory.recordedSessions(in:)`, which decodes
/// the `index.md` of each folder. The store never writes a session record
/// and never reimplements the Router's recording format: one folder per
/// session, so no file is shared by two sessions.
///
/// **The listability predicate**: a session lists when it had a prompt —
/// Router sets `firstActivityAt` at its first submission — and it is a
/// root: no fork parent, and no `agentSpawn`, which Router records for a
/// session that the `agents` tool started.
///
/// **The ownership boundary**: this store never records and never
/// restores. The Router owns event writes, entry reconstruction, and
/// live-session rebuild.
public struct TranscriptStore: Sendable {
  /// Milliseconds per second — the scale of the order value of
  /// `updatedAt`, which keeps the millisecond dates of the records
  /// lossless.
  private static let millisecondsPerSecond: Double = 1_000

  /// The listing order: `updatedAt` newest first, then the session id
  /// descending — newest first on both keys, because a ULID sorts by its
  /// creation instant. The order value is `updatedAt` in milliseconds, so
  /// a cursor holds it with no loss.
  private static let listingOrder = PageOrder<SessionRecord>(descending: true) { record in
    .integer(milliseconds(of: record.updatedAt))
  }

  /// The validated dotfolder name; the project layer is `.<name>`.
  public let name: DotfolderName

  /// The folder of the project store, one file for each project
  /// (``AgentHome/projectsDirectory``).
  public let projectsDirectory: URL

  /// Makes a store over the dotfolder name and the projects folder. The
  /// recording root of each project is in the project
  /// (``TranscriptRoot/recordingRoot(workingDirectory:name:)``).
  ///
  /// - Parameters:
  ///   - name: The validated dotfolder name.
  ///   - projectsDirectory: The folder of the project store.
  public init(name: DotfolderName, projectsDirectory: URL) {
    self.name = name
    self.projectsDirectory = projectsDirectory
  }

  // MARK: - Sessions

  /// The listable sessions of one project: the record in the `index.md`
  /// of each session folder under the project's recording root.
  ///
  /// - Parameter workingDirectory: The project's absolute working
  ///   directory. An unknown directory gives an empty list, not an error.
  /// - Returns: The records, sorted `updatedAt`-descending with a
  ///   descending `sessionId` tiebreak.
  /// - Throws: Whatever ``listableRecords(in:)`` throws.
  public func sessions(inProject workingDirectory: URL) throws -> [SessionRecord] {
    try Self.listableRecords(in: recordingRoot(inProject: workingDirectory)).sorted(
      by: Self.sortsBefore)
  }

  /// One page of ``sessions(inProject:)``.
  ///
  /// The cursor holds the sort key of the last record of the page —
  /// never an offset — so a session added between two fetches makes no
  /// duplicate and skips no existing entry.
  ///
  /// - Parameters:
  ///   - workingDirectory: The project's absolute working directory.
  ///   - request: The size and the cursor of the page. A request with no
  ///     size gives `ListPaging.defaultSize` records.
  /// - Returns: The page, with `nextCursor` while more sessions remain.
  /// - Throws: `PageError.invalidCursor` for a cursor of another list,
  ///   and whatever ``sessions(inProject:)`` throws.
  public func sessions(
    inProject workingDirectory: URL, request: PageRequest
  ) throws -> Page<SessionRecord> {
    try Self.page(
      of: sessions(inProject: workingDirectory), request: request, list: PageList(Self.listName))
  }

  /// The name of the list of the sessions in a page cursor.
  public static let listName = "sessions"

  /// The listable records of one recording root: Router's record of each
  /// session folder, kept when the session had a prompt and is a root.
  /// `session/list` and the snapshot inventory both read a root through
  /// it, so both agree on which sessions are recorded.
  ///
  /// - Parameter root: The recording root.
  /// - Returns: The listable records, in Router's order (newest first).
  ///   A root that does not exist gives none.
  /// - Throws: The error of `RouterSessionDirectory.recordedSessions(in:)`:
  ///   the listing of a root that exists, or the read of an `index.md`
  ///   that does not decode.
  public static func listableRecords(in root: URL) throws -> [SessionRecord] {
    try RouterSessionDirectory.recordedSessions(in: root).filter(isListable)
  }

  /// One page of an already-gathered record list, in ``listingOrder``,
  /// with the same cursors as ``sessions(inProject:request:)``.
  ///
  /// `session/list` uses this for the unfiltered cross-project
  /// listing: it merges the records of every registered project and
  /// pages the merged list with the one shared page function, so a
  /// cursor from the filtered read and a cursor from the cross-project
  /// read never diverge.
  ///
  /// - Parameters:
  ///   - records: The records to page, in any order; the page sorts
  ///     them into listing order first.
  ///   - request: The size and the cursor of the page.
  ///   - list: The identity of the list, for its cursors: ``listName`` and
  ///     the parts of a filter of the caller.
  /// - Returns: The page, with `nextCursor` while more records remain.
  /// - Throws: `PageError.invalidCursor` for a cursor of another list.
  public static func page(
    of records: [SessionRecord], request: PageRequest, list: PageList
  ) throws(PageError) -> Page<SessionRecord> {
    try ListPaging.page(
      of: records.sorted(by: sortsBefore), id: \.sessionId.description, order: listingOrder,
      request: request, list: list)
  }

  // MARK: - Projects

  /// The live projects of the project store, the earliest `firstSeen`
  /// first. A stale project — one that was moved or deleted — is
  /// skipped, not an error.
  ///
  /// - Returns: The live records.
  /// - Throws: A file-system error when an existing projects folder
  ///   cannot be read.
  public func allProjects() throws -> [ProjectRecord] {
    try ProjectStore(directory: projectsDirectory).projects()
  }

  // MARK: - Transcripts

  /// One session's ordered recorded events. This store never records and
  /// never restores; live restore belongs to the Router. A reimplementation of
  /// restore over `transcript.jsonl` would fork the Router format, and it
  /// would break with no error at the next format change.
  ///
  /// - Parameters:
  ///   - sessionID: The session whose events to return.
  ///   - workingDirectory: The project the session recorded in.
  /// - Returns: The session's events in the order that the recorder wrote
  ///   them, or an empty array for an unknown session or project.
  /// - Throws: Whatever the Router event read throws.
  public func transcript(
    for sessionID: ULID, inProject workingDirectory: URL
  ) throws -> [TranscriptEvent] {
    let root = recordingRoot(inProject: workingDirectory)
    guard FileManager.default.fileExists(atPath: root.path) else {
      return []
    }
    return try TranscriptEvent.recorded(by: sessionID, under: root)
  }

  // MARK: - The listing internals

  /// The project's resolved recording root.
  private func recordingRoot(inProject workingDirectory: URL) -> URL {
    TranscriptRoot.recordingRoot(workingDirectory: workingDirectory, name: name)
  }

  /// Whether a record lists: the session had a prompt, and it is a root —
  /// neither a fork nor a session that the `agents` tool started.
  ///
  /// - Parameter record: The record of one session folder.
  /// - Returns: `true` for a listable record.
  private static func isListable(_ record: SessionRecord) -> Bool {
    record.firstActivityAt != nil && record.forkParentId == nil && record.agentSpawn == nil
  }

  /// Whether `lhs` comes before `rhs` in ``listingOrder``: the larger
  /// pair of the `updatedAt` milliseconds and the session id first.
  ///
  /// - Parameters:
  ///   - lhs: A record.
  ///   - rhs: Another record.
  /// - Returns: `true` when `lhs` comes first.
  private static func sortsBefore(_ lhs: SessionRecord, _ rhs: SessionRecord) -> Bool {
    (milliseconds(of: lhs.updatedAt), lhs.sessionId.description)
      > (milliseconds(of: rhs.updatedAt), rhs.sessionId.description)
  }

  /// `date` in milliseconds since the epoch, the order value of
  /// ``listingOrder`` and of the pages of the external sessions
  /// (``LocatedExternalSession/pageOrder``).
  ///
  /// - Parameter date: The date.
  /// - Returns: The milliseconds.
  static func milliseconds(of date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * millisecondsPerSecond).rounded())
  }
}
