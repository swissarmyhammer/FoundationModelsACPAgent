import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

/// The folder of one recorded session: the summary of its record (`index.md`) and the folder
/// that holds it.
struct RecordedSessionFolder: Sendable {
  /// The summary of the session that the Router makes from its record
  /// (`SessionSummary.init(record:)`): the one rule that turns a record into a name, a slug and
  /// the facts of the session.
  let summary: SessionSummary

  /// The folder of the session: `<root>/<id>/`, or `<root>/<source>/<id>/` for a fork.
  let directory: URL

  /// The session id.
  var sessionId: SessionId {
    SessionId(rawValue: summary.id.description)
  }

  /// The folder of each session recorded under `directory`, at any depth: each session folder
  /// that holds a record, and then the session folders inside it. A fork records in the folder
  /// of its source, so the walk finds it in the folder of its source.
  ///
  /// - Parameter directory: A recording root, or the folder of a session.
  /// - Returns: The folders, each folder before the folders inside it.
  /// A record that does not read is not in the list: `recordedSessions(in:)` passes over it
  /// and logs it (FoundationModelsRouter a6830069). ``unlistedRecordIds(under:listed:)`` gives
  /// those sessions.
  ///
  /// - Throws: The error of `RouterSessionDirectory.recordedSessions(in:)`: the listing of a
  ///   folder that exists.
  static func all(under directory: URL) throws -> [RecordedSessionFolder] {
    try RouterSessionDirectory.recordedSessions(in: directory).flatMap { record in
      let folder = RecordedSessionFolder(
        summary: SessionSummary(record: record),
        directory: directory.appendingPathComponent(
          record.sessionId.ulidString, isDirectory: true))
      return [folder] + (try all(under: folder.directory))
    }
  }

  /// The name of the record file of a session folder, as Router writes it.
  private static let recordFileName = "index.md"

  /// The id of each session folder under `directory`, at any depth, that holds a record
  /// (`index.md`) and that `listed` does not hold: a session whose record does not read.
  ///
  /// The walk skips each dotfile and each dot folder by name, as Router does. It calls
  /// `skipDescendants()` only for a dot folder: for a file, that call skips the rest of the last
  /// folder that the walk went into, so a dotfile hid a session folder (FoundationModelsRouter
  /// cf177a48).
  ///
  /// - Parameters:
  ///   - directory: A recording root.
  ///   - listed: The sessions that ``all(under:)`` gave.
  /// - Returns: The ids of the sessions whose record does not read.
  static func unlistedRecordIds(under directory: URL, listed: Set<SessionId>) -> Set<SessionId> {
    guard
      let enumerator = FileManager.default.enumerator(
        at: directory, includingPropertiesForKeys: [.isDirectoryKey])
    else { return [] }
    var ids: Set<SessionId> = []
    for case let url as URL in enumerator {
      if url.lastPathComponent.hasPrefix(".") {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
          enumerator.skipDescendants()
        }
        continue
      }
      guard url.lastPathComponent == recordFileName,
        let id = ULID(ulidString: url.deletingLastPathComponent().lastPathComponent)
      else { continue }
      let session = SessionId(rawValue: id.description)
      if !listed.contains(session) { ids.insert(session) }
    }
    return ids
  }
}

/// What the reconcile read for one recorded session.
enum ReconciledSession: Sendable {
  /// The session has a history: the content of the session.
  case content(TranscriptSearchIndex.SessionContent)

  /// The session has no history.
  case noHistory

  /// The history of the session did not read.
  case unreadable

  /// Reads the history of one recorded session. It is the history in the session table when the
  /// agent holds the session. Else it is the recorded history
  /// (``RecordedHistory/read(in:sessionId:)``), so the index holds each message at the position and
  /// with the id that a resume and an export give it. The read writes no file. A history that does
  /// not read is logged.
  ///
  /// - Parameters:
  ///   - session: The folder of the session.
  ///   - liveHistory: Gives the retained history of a session of the session table.
  /// - Returns: The content of the session, or why it has none.
  static func read(
    _ session: RecordedSessionFolder, liveHistory: TranscriptSearchUpdates.LiveHistory
  ) async -> ReconciledSession {
    if let live = await liveHistory(session.sessionId) {
      return content(of: live, session: session)
    }
    let recorded = await RecordedHistory.read(
      in: session.directory, sessionId: session.sessionId)
    if let failure = recorded.failure {
      ACPAgentTelemetry.logger(.transcriptSearch).warning(
        "The history of a session did not read. The transcript search keeps its items.",
        metadata: ACPAgentTelemetry.errorMetadata(failure, sessionId: session.sessionId))
      return .unreadable
    }
    return recorded.history.entries.isEmpty
      ? .noHistory : content(of: recorded.history, session: session)
  }

  /// The content of a session with a history.
  ///
  /// - Parameters:
  ///   - history: The history.
  ///   - session: The folder of the session, which gives its facts.
  /// - Returns: The content.
  private static func content(of history: SessionMergeEngine, session: RecordedSessionFolder)
    -> ReconciledSession
  {
    .content(
      TranscriptSearchIndex.SessionContent(
        chunks: history.searchChunks,
        metadata: TranscriptSessionMetadata(summary: session.summary)))
  }
}

extension TranscriptSearchApplier {
  /// Reconciles the index with the recorded sessions of one working folder.
  ///
  /// The reconcile reads the record and the history (``ReconciledSession``) of each session folder
  /// of the recording root, and gives the chunk items and the session item of each session that
  /// has a history, in one change of the catalog. The index starts from its stored catalog,
  /// so it gives the searcher only the items that changed after the last run. It then removes
  /// the items of each session of the folder that the index holds and that has no history:
  /// also a session that the stored catalog holds and whose folder was deleted while the agent
  /// was off. A history that does not read is logged,
  /// and the items of its session stay. A root that does not read is logged, and each item of
  /// the folder stays.
  ///
  /// - Parameters:
  ///   - folder: The working folder and its recording root.
  ///   - liveHistory: Gives the retained history of a session of the session table.
  func reconcile(
    _ folder: TranscriptSearchFolder, liveHistory: TranscriptSearchUpdates.LiveHistory
  ) async {
    let recorded: [RecordedSessionFolder]
    do {
      recorded = try RecordedSessionFolder.all(under: folder.recordingRoot)
    } catch {
      ACPAgentTelemetry.logger(.transcriptSearch).warning(
        "The sessions of a recording root cannot be read. The transcript search keeps their items.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return
    }
    var reads: [(session: SessionId, read: ReconciledSession)] = []
    for session in recorded {
      reads.append(
        (session.sessionId, await ReconciledSession.read(session, liveHistory: liveHistory)))
    }
    let contents = Dictionary(
      reads.compactMap { entry -> (SessionId, TranscriptSearchIndex.SessionContent)? in
        guard case .content(let content) = entry.read else {
          return nil
        }
        return (entry.session, content)
      }, uniquingKeysWith: { first, _ in first })
    // A session whose history does not read, or whose record does not read, keeps its
    // items (D207).
    let unreadable = Set(
      reads.compactMap { entry -> SessionId? in
        guard case .unreadable = entry.read else {
          return nil
        }
        return entry.session
      }
    ).union(
      RecordedSessionFolder.unlistedRecordIds(
        under: folder.recordingRoot, listed: Set(recorded.map(\.sessionId))))
    let folderKey = AgentHome.projectKey(of: folder.folder)
    let removed = await index.indexedSessions().filter { session, metadata in
      AgentHome.projectKey(of: metadata.folder) == folderKey && contents[session] == nil
        && !unreadable.contains(session)
    }
    await index.index(contents, removing: Set(removed.keys))
  }
}
