import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

/// The recorded history of one session, as the transcript directory of the session gives it.
///
/// ``read(in:sessionId:)`` is the one read of a history from the disk. A cold `session/resume`, an
/// export, a snapshot for a share and the reconcile of the transcript search use it, so a message
/// has the same position and the same id in each of them.
///
/// The read uses two sources: the history file (``SessionHistoryFile``) and the Router journal.
///
/// - **A file that reads** gives the history. The journal completes it (``RecordedHistoryMerge``):
///   the turns that the file lacks, and the order of the model for a file of an earlier build.
/// - **A file that is missing or does not read** gives nothing. The journal gives the history
///   (``RecordedHistoryRebuild``).
/// - **The plans** of the journal go into each history. Router writes each plan event to disk at
///   once, and the agent writes the file later. So a process that stopped during a prompt can
///   leave a plan only in the journal. The history merges each recorded plan in post order, as the
///   live projection did. A plan that the history holds already keeps its place.
///
/// The read decodes the whole journal only when it rebuilds or merges: the file is missing, does
/// not read, is of an earlier build, or lacks a turn of a user mail. Else it decodes only the
/// journal lines that can hold a user mail or a plan (``markedEvents(in:sessionId:)``), so a
/// launch with many sessions does not decode each journal.
///
/// The read writes no file, and the same files always give the same history. The journal does not
/// hold the live ids of the agent messages and of the thoughts, so a rebuilt message has another id
/// than the client saw live. That id derives from the id of its journal entry. Thus an export or
/// a reconcile before the first resume gives the ids that the resume writes to the file.
struct RecordedHistory: Sendable {
  /// The history. It is empty when no source gives an entry.
  let history: SessionMergeEngine

  /// Whether the history file of the session does not hold ``history``. A resume then writes the
  /// file and changes the search index.
  let differsFromFile: Bool

  /// Whether the directory holds a history file that did not read. A resume moves that file aside.
  let hasUnreadableFile: Bool

  /// Why the history is empty, when a source did not read. It is `nil` for a history with an
  /// entry, and for a session that has no history.
  let failure: (any Error)?

  /// Reads the recorded history of a session.
  ///
  /// - Parameters:
  ///   - directory: The transcript directory of the session.
  ///   - sessionId: The session. Its raw value is the recorded id of the session.
  /// - Returns: The history, with the facts of the read.
  static func read(in directory: URL, sessionId: SessionId) async -> RecordedHistory {
    // The journal reads first. A process that runs the session writes a turn to the journal and
    // then to the file. A journal that reads last could hold a new turn that the file lacks.
    let marked = markedEvents(in: directory, sessionId: sessionId)
    do {
      if let file = try SessionHistoryFile.readFile(from: directory) {
        return await completed(
          file, marked: try? marked.get(), directory: directory, sessionId: sessionId)
      }
      return await rebuilt(
        from: journal(in: directory, sessionId: sessionId), in: directory, sessionId: sessionId,
        fileError: nil)
    } catch {
      ACPAgentTelemetry.logger(.session).error(
        "The history file of a session did not read. The history comes from its Router journal.",
        metadata: ACPAgentTelemetry.errorMetadata(error, sessionId: sessionId))
      return await rebuilt(
        from: journal(in: directory, sessionId: sessionId), in: directory, sessionId: sessionId,
        fileError: error)
    }
  }
}

extension RecordedHistory {
  /// The history in the session table, with each plan of the Router journal that it lacks. The
  /// resume of a session that this process ran uses it.
  ///
  /// - Parameters:
  ///   - kept: The history in the table.
  ///   - directory: The transcript directory of the session.
  ///   - sessionId: The session. Its raw value is the recorded id of the session.
  /// - Returns: The history. It differs from the file when the journal gave a plan.
  static func keeping(_ kept: SessionMergeEngine, in directory: URL, sessionId: SessionId)
    -> RecordedHistory
  {
    let events = (try? markedEvents(in: directory, sessionId: sessionId).get()) ?? []
    let history = kept.withPlans(of: events)
    return RecordedHistory(
      history: history, differsFromFile: history != kept, hasUnreadableFile: false, failure: nil)
  }

  /// The events of the session in the journal of its transcript directory, in journal order. The
  /// read does not enter the folder of a fork or of a child. A journal that does not read is
  /// logged.
  ///
  /// - Parameters:
  ///   - directory: The transcript directory of the session.
  ///   - sessionId: The session. An id that is no recorded id has no event.
  /// - Returns: The events, or the error of the read.
  private static func journal(in directory: URL, sessionId: SessionId)
    -> Result<[TranscriptEvent], any Error>
  {
    guard let id = ULID(ulidString: sessionId.rawValue) else {
      return .success([])
    }
    let journal = Result {
      try TranscriptEvent.read(sessionDirectory: directory).filter { $0.sessionId == id }
    }
    if case .failure(let error) = journal {
      ACPAgentTelemetry.logger(.session).error(
        "The Router journal of a session did not read. The history gets nothing from it.",
        metadata: ACPAgentTelemetry.errorMetadata(error, sessionId: sessionId))
    }
    return journal
  }

  /// The texts that a journal line holds when its event can deliver a user mail or hold a plan: the
  /// schema name of a mail record segment, and the name of the plan member of a run event. A line
  /// with neither text holds no mail record and no plan, because the JSON of a member name and of a
  /// schema name is the text itself.
  private static let markers = [
    Data(RecordedHistoryRebuild.mailRecordSchemaName.utf8), Data("plan".utf8),
  ]

  /// The name of the journal file of a session folder, as Router writes it.
  private static let journalFileName = "transcript.jsonl"

  /// The events of the session in its journal that can deliver a user mail or hold a plan, in
  /// journal order: the events of the lines with a ``markers`` text. Only those lines decode. A
  /// line that does not decode, and a torn last line, are passed over, as Router reads them. A
  /// folder with no journal gives no event. A journal that does not read is logged.
  ///
  /// - Parameters:
  ///   - directory: The transcript directory of the session.
  ///   - sessionId: The session. An id that is no recorded id has no event.
  /// - Returns: The events, or the error of the read.
  static func markedEvents(in directory: URL, sessionId: SessionId)
    -> Result<[TranscriptEvent], any Error>
  {
    guard let id = ULID(ulidString: sessionId.rawValue) else {
      return .success([])
    }
    let file = directory.appendingPathComponent(journalFileName, isDirectory: false)
    guard FileManager.default.fileExists(atPath: file.path) else {
      return .success([])
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
      let time = try DateTime(from: decoder)
      return Date(timeIntervalSince1970: Double(time.millisecondsSince1970) / millisecondsPerSecond)
    }
    let read = Result {
      try Data(contentsOf: file).split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        .dropLast()
        .filter { line in markers.contains { line.range(of: $0) != nil } }
        .compactMap { try? decoder.decode(TranscriptEvent.self, from: $0) }
        .filter { $0.sessionId == id }
    }
    if case .failure(let error) = read {
      ACPAgentTelemetry.logger(.session).error(
        "The Router journal of a session did not read. The history gets nothing from it.",
        metadata: ACPAgentTelemetry.errorMetadata(error, sessionId: sessionId))
    }
    return read
  }

  /// The milliseconds in one second, for the dates of a journal line.
  private static let millisecondsPerSecond = 1_000.0

  /// The history of a file that reads, completed with the journal. The whole journal decodes only
  /// when the merge can change the file (``RecordedHistoryMerge/needsJournal(_:mailMessageIds:)``).
  /// When the journal did not read, it is the history of the file, and it goes to no file: a later
  /// read can complete it.
  ///
  /// - Parameters:
  ///   - file: The history in the file, with the facts of its build.
  ///   - marked: The events of the journal that can deliver a user mail or hold a plan, or `nil`
  ///     when the journal did not read.
  ///   - directory: The transcript directory of the session.
  ///   - sessionId: The session.
  /// - Returns: The history.
  private static func completed(
    _ file: SessionHistoryFile.Read, marked: [TranscriptEvent]?, directory: URL,
    sessionId: SessionId
  ) async -> RecordedHistory {
    guard let marked else {
      return RecordedHistory(
        history: file.history, differsFromFile: false, hasUnreadableFile: false, failure: nil)
    }
    var history = file.history
    // A file of an earlier build that the merge did not put in order must keep its old facts, so
    // a later read puts it in order.
    var isInModelOrder = file.recordsModelOrder
    let mailMessageIds = RecordedHistoryRebuild.mailMessageIds(in: marked)
    if RecordedHistoryMerge.needsJournal(file, mailMessageIds: mailMessageIds),
      let events = try? journal(in: directory, sessionId: sessionId).get()
    {
      history = RecordedHistoryMerge.merged(
        file, with: await RecordedHistoryRebuild.rebuilt(from: events, sessionId: sessionId))
      isInModelOrder = true
    }
    history = history.withPlans(of: marked)
    return RecordedHistory(
      history: history,
      differsFromFile: isInModelOrder && (history != file.history || !file.recordsModelOrder),
      hasUnreadableFile: false, failure: nil)
  }

  /// The history that the journal gives, for a file that is missing or did not read.
  ///
  /// - Parameters:
  ///   - journal: The events of the journal, or the error of their read.
  ///   - directory: The transcript directory of the session.
  ///   - sessionId: The session.
  ///   - fileError: The error of the read of the file, or `nil` when there is no file.
  /// - Returns: The history.
  private static func rebuilt(
    from journal: Result<[TranscriptEvent], any Error>, in directory: URL, sessionId: SessionId,
    fileError: (any Error)?
  ) async -> RecordedHistory {
    var history = TerminalOutputFiles.engine()
    var failure = fileError
    switch journal {
    case .success(let events):
      history = await RecordedHistoryRebuild.rebuilt(
        from: events, sessionId: sessionId,
        readsUnmailedPrompts: isCopiedExternalSession(in: directory)
      ).history.withPlans(of: events)
    case .failure(let error):
      failure = fileError ?? error
    }
    let isEmpty = history.entries.isEmpty
    return RecordedHistory(
      history: history, differsFromFile: !isEmpty, hasUnreadableFile: fileError != nil,
      failure: isEmpty ? failure : nil)
  }

  /// Whether the session of a transcript directory is a copy of an external session: the origin in
  /// its record is `import`. A session with no record that reads is no copy.
  ///
  /// - Parameter directory: The transcript directory of the session.
  /// - Returns: True for a copy.
  private static func isCopiedExternalSession(in directory: URL) -> Bool {
    (try? RouterSessionDirectory.recordedSummary(inSessionFolder: directory))?.origin == .import
  }
}

extension SessionMergeEngine {
  /// This history with each plan of the Router journal, in post order
  /// (``ACPEventTranslator/planUpdate(for:)``). Thus it holds the last plan of each plan id. A new
  /// plan goes at the end, and a plan that this history holds keeps its place.
  ///
  /// - Parameter events: The events of the session in the journal, in order.
  /// - Returns: The history with the plans.
  fileprivate func withPlans(of events: [TranscriptEvent]) -> SessionMergeEngine {
    var history = self
    for plan in events.flatMap(\.operationEvents).compactMap(\.plan) {
      history.apply(.planUpdate(ACPEventTranslator.planUpdate(for: plan)))
    }
    return history
  }
}
