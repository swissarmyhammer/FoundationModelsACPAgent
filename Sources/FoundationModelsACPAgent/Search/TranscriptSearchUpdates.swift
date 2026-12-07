import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization

/// Keeps the transcript search index of the agent current (D207, ^en1kt61).
///
/// The agent gives each change to this object with no wait, and the object applies the changes
/// to the index (``TranscriptSearchIndex``) in a task of its own, one after the other:
///
/// - **A history write.** After each write of a history file (the end of a prompt, of a mail
///   turn and of `session/close`, the copy of a fork, and a resume that completed the history
///   from the Router journal), the agent gives the history. The
///   object makes its chunks and gives the chunk items and the session item of that session.
/// - **A change of the session directory.** A rename, the tags and the recap (`factsChanged`),
///   an archive and an unarchive give the new session item only. The `started` event of a
///   session that has a history in the session table gives its history, so a fork that the
///   directory registers after the write of its copy is indexed with its live facts.
/// - **A delete.** The agent gives each session of the deleted folder, and the object removes
///   their items.
/// - **The reconcile at launch** (``startReconcile(folders:recordingRoot:liveHistory:)``).
/// - **The external sessions** (D212, design section 5.2). The object follows the changes of the
///   index of the external sessions (``followExternalSessions(_:rows:onApplied:)``) and keeps
///   one external item for each typed session that the index has read.
///
/// One task applies the changes in the order that they came. Thus a later turn of a session
/// never comes before an earlier one, and a reconcile, which reads the files when its turn
/// comes, never overwrites a newer turn. A failure is logged with ``ACPAgentTelemetry``, and
/// the next change goes on. The turn never waits for the index.
final class TranscriptSearchUpdates: Sendable {
  /// Reads the summary of a session in the session directory, or `nil` when the directory does
  /// not know the session.
  typealias SummaryReader = @Sendable (ULID) async throws -> SessionSummary?

  /// Gives the retained history of a session that the session table holds, or `nil` when the
  /// table does not hold it or holds no transcript entry for it.
  typealias LiveHistory = @Sendable (SessionId) async -> SessionMergeEngine?

  /// Makes a new event stream of the session directory. The stream gets each event that the
  /// directory sends after the call.
  typealias DirectoryEvents = @Sendable () -> AsyncStream<SessionDirectoryEvent>

  /// Gives the recording root of the sessions of a working folder.
  typealias RecordingRootReader = @Sendable (URL) async throws -> URL

  /// Gives the working folders of the project store.
  typealias FolderReader = @Sendable () throws -> [URL]

  /// Gives the typed sessions in the state `read` that the index of the external sessions holds
  /// now. It reads only the memory of that index.
  typealias ExternalSessionReader = @Sendable () async -> [ExternalSessionSummary]

  /// One change of the index, in the queue of the task that applies the changes.
  enum Change: Sendable {
    /// The history of a session after a write. The summary is the summary of the event that
    /// gave it, or `nil` to read it from the session directory.
    case history(SessionId, SessionMergeEngine, summary: SessionSummary?)

    /// The new facts of a session of the session directory.
    case facts(SessionSummary)

    /// The facts of a session changed: read them from the session directory.
    case factsOfSession(ULID)

    /// The sessions of a deleted session folder.
    case removal(Set<SessionId>)

    /// The reconcile of one working folder that the process can read. A session of the session
    /// table gives its live history.
    case reconcile(TranscriptSearchFolder, liveHistory: LiveHistory)

    /// A mark in the queue: the applier resumes the wait when it comes to the mark, so each
    /// change before the mark is applied (``waitUntilApplied()``).
    case mark(CheckedContinuation<Void, Never>)
  }

  /// The index that the object keeps current.
  let index: TranscriptSearchIndex

  /// Applies each change to the index.
  private let applier: TranscriptSearchApplier

  /// The input of the queue of changes.
  private let changes: AsyncStream<Change>.Continuation

  /// The task that applies the changes. It has a low priority, so that it does not take time
  /// from a turn. ``waitUntilApplied()`` raises it to the priority of the waiter.
  private let worker: Task<Void, Never>

  /// The read of the events of the session directory.
  private struct DirectoryRead: Sendable {
    /// Makes a new event stream of the directory.
    let makeEvents: DirectoryEvents

    /// Gives the retained history of a session of the session table.
    let liveHistory: LiveHistory

    /// The task that reads the newest stream. It has a low priority.
    var reader: Task<Void, Never>
  }

  /// The read of the events of the session directory, or `nil` before
  /// ``start(reading:liveHistory:)``.
  private let directoryRead = Mutex<DirectoryRead?>(nil)

  /// The task that applies the changes, the task that follows the external sessions, and the
  /// task of the reconcile at launch.
  private let tasks = Mutex<[Task<Void, Never>]>([])

  /// The task of the reconcile at launch, or `nil` before
  /// ``startReconcile(folders:recordingRoot:liveHistory:)``. ``waitUntilApplied()`` waits until the task put
  /// each folder in the queue.
  private let launchReconcile = Mutex<Task<Void, Never>?>(nil)

  /// The task that follows the changes of the index of the external sessions, or `nil` before
  /// ``followExternalSessions(_:rows:onApplied:)`` and after
  /// ``stopFollowingExternalSessions()``.
  private let externalFollow = Mutex<Task<Void, Never>?>(nil)

  /// The changes of the external sessions that the follow applied (``externalChangesApplied()``).
  private let appliedExternalChanges = AppliedExternalChanges()

  /// Makes the object. It starts the task that applies the changes.
  ///
  /// - Parameters:
  ///   - index: The index to keep current.
  ///   - summaryReader: Reads the summary of a session in the session directory.
  init(index: TranscriptSearchIndex, summaryReader: @escaping SummaryReader) {
    self.index = index
    let applier = TranscriptSearchApplier(index: index, summaryReader: summaryReader)
    let (stream, changes) = AsyncStream.makeStream(of: Change.self)
    self.applier = applier
    self.changes = changes
    let worker = Task(priority: .utility) {
      for await change in stream {
        await applier.apply(change)
      }
    }
    self.worker = worker
    tasks.withLock { $0.append(worker) }
  }

  /// Ends the queue of changes and cancels the reads of the object.
  deinit {
    changes.finish()
    for task in tasks.withLock({ $0 }) {
      task.cancel()
    }
    directoryRead.withLock { $0?.reader.cancel() }
  }

  /// Replaces the reader of the summary of a session. A test gives a reader that fails.
  ///
  /// - Parameter reader: The new reader.
  func useSummaryReader(_ reader: @escaping SummaryReader) async {
    await applier.useSummaryReader(reader)
  }

  /// Gives the history of a session that the agent wrote to its file. The call does not wait.
  ///
  /// - Parameters:
  ///   - history: The retained history that the agent wrote.
  ///   - session: The session.
  func indexHistory(_ history: SessionMergeEngine, of session: SessionId) {
    changes.yield(.history(session, history, summary: nil))
  }

  /// Returns when the index applied each change that the object got before this call. The
  /// reconcile at launch is such a change from the time that it starts: the call first waits
  /// until its task put each folder in the queue. An event that the session directory sent before
  /// this call is such a change too (``waitUntilDirectoryEventsAreRead()``). The shutdown of the
  /// agent waits here, and then for the saves of the index, so a quit keeps the last change.
  ///
  /// The call first raises the task that applies the changes to the priority of the caller
  /// (^6yqbvx6). That task has a low priority, and a loaded process keeps it back for many
  /// seconds. The wait on the mark does not raise it, so without the raise a caller of a higher
  /// priority waits for work of a lower priority. The raise stays after the call.
  func waitUntilApplied() async {
    worker.escalatePriority(to: Task.currentPriority)
    await waitUntilDirectoryEventsAreRead()
    await launchReconcile.withLock { $0 }?.value
    await withCheckedContinuation { mark in
      changes.yield(.mark(mark))
    }
  }

  /// Returns when each event that the session directory sent before this call is in the queue of
  /// changes (^wxd62e0).
  ///
  /// The stream of the directory takes no mark and tells no count, so this object cannot ask if
  /// it holds an event that is not read. The call ends the stream: it makes a new stream for a new
  /// reader, cancels the old reader, and waits for its end. A cancelled `AsyncStream` first gives
  /// the events that it holds, and then ends. The new stream is open before the old one ends, so
  /// no event is lost. An event that comes between the two is in both streams. The new reader
  /// starts after the end of the old one, so the last event stays the last change.
  ///
  /// The call raises the old reader to the priority of the caller, for the same reason as the raise
  /// of the task that applies the changes. The new reader has the low priority again.
  ///
  /// The directory keeps a limited number of events for a slow reader and drops the oldest. An
  /// event that it dropped before this call does not come back.
  private func waitUntilDirectoryEventsAreRead() async {
    let old = directoryRead.withLock { read -> Task<Void, Never>? in
      guard let current = read else {
        return nil
      }
      let old = current.reader
      old.escalatePriority(to: Task.currentPriority)
      read?.reader = makeDirectoryReader(
        of: current.makeEvents(), liveHistory: current.liveHistory, after: old)
      old.cancel()
      return old
    }
    await old?.value
  }

  /// Removes the items of each session of a deleted session folder. The call does not wait.
  ///
  /// - Parameter sessions: The sessions.
  func remove(_ sessions: Set<SessionId>) {
    changes.yield(.removal(sessions))
  }

  /// Starts to read the events of the session directory. Each event goes to
  /// ``directoryEventArrived(_:liveHistory:)``. The read holds this object weakly, and it ends
  /// when the object goes away.
  ///
  /// - Parameters:
  ///   - makeEvents: Makes a new event stream of the session directory. This call makes the first
  ///     stream before it returns, so no event after the call is lost.
  ///   - liveHistory: Gives the retained history of a session of the session table.
  func start(
    reading makeEvents: @escaping DirectoryEvents, liveHistory: @escaping LiveHistory
  ) {
    let reader = makeDirectoryReader(of: makeEvents(), liveHistory: liveHistory, after: nil)
    directoryRead.withLock {
      $0 = DirectoryRead(makeEvents: makeEvents, liveHistory: liveHistory, reader: reader)
    }
  }

  /// Makes the task that reads one event stream of the session directory. The task holds this
  /// object weakly.
  ///
  /// - Parameters:
  ///   - events: The event stream.
  ///   - liveHistory: Gives the retained history of a session of the session table.
  ///   - previous: The reader of the stream before this one, or `nil` for the first stream. The
  ///     new task reads its first event after the end of this reader.
  /// - Returns: The task.
  private func makeDirectoryReader(
    of events: AsyncStream<SessionDirectoryEvent>, liveHistory: @escaping LiveHistory,
    after previous: Task<Void, Never>?
  ) -> Task<Void, Never> {
    Task(priority: .utility) { [weak self] in
      await previous?.value
      for await event in events {
        guard let self else {
          return
        }
        await self.directoryEventArrived(event, liveHistory: liveHistory)
      }
    }
  }

  /// Gives one event of the session directory to the index.
  ///
  /// A `started` session with a history in the session table gives its history with the facts
  /// of the event. A `factsChanged` gives the new session item. An `archived` and an
  /// `unarchived` give the session item that the directory reads. The other events, also the
  /// events of the elicitation list, do not change the facts of a session.
  ///
  /// - Parameters:
  ///   - event: The event.
  ///   - liveHistory: Gives the retained history of a session of the session table.
  func directoryEventArrived(_ event: SessionDirectoryEvent, liveHistory: LiveHistory) async {
    switch event {
    case .started(let summary, _):
      let session = SessionId(rawValue: summary.id.description)
      guard let history = await liveHistory(session) else {
        return
      }
      changes.yield(.history(session, history, summary: summary))
    case .factsChanged(let summary):
      changes.yield(.facts(summary))
    case .trashed(let id), .putBack(let id):
      changes.yield(.factsOfSession(id))
    case .stateChanged, .messageQueued, .messageDelivered, .deleted:
      // Empty Trash removes the items of a deleted session through the deletion host of the
      // agent (`SessionDeletionHost`), so `deleted` changes no item here.
      return
    case .elicitationOpened, .elicitationStateChanged, .elicitationClosed:
      // An item of the elicitation list (Needs Input) names no fact of the items of its
      // session, so it changes no item here.
      return
    }
  }

  /// Starts to follow the changes of the index of the external sessions: the external items of
  /// the index of the transcript search follow the typed sessions that the index has read.
  ///
  /// An element with changed or removed sessions changes only those items: a changed session
  /// gets a new item, and a removed session (also each session of a removed root) loses its
  /// item. An element with no session, as the first element of the stream and the progress
  /// after a load of an index file, makes the items again from `rows`, the sessions that the
  /// index holds now. The first element comes after the subscription, so a change after the
  /// read of `rows` comes after it in the stream, and no change is lost. No item reads a
  /// session file.
  ///
  /// - Parameters:
  ///   - changes: The changes of the index of the external sessions for each folder
  ///     (`externalSessionChanges(folder: nil)`).
  ///   - rows: Gives the typed sessions that the index holds now.
  ///   - onApplied: Called after the index applied each element, or `nil`. A test waits on it.
  func followExternalSessions(
    _ changes: AsyncStream<ExternalSessionChange>, rows: @escaping ExternalSessionReader,
    onApplied: (@Sendable () -> Void)? = nil
  ) {
    let index = index
    let applied = appliedExternalChanges
    applied.followStarted()
    let follow = Task(priority: .utility) {
      for await change in changes {
        if change.changed.isEmpty && change.removed.isEmpty {
          await index.replaceExternalSessions(with: await rows())
        } else {
          await index.updateExternalSessions(changed: change.changed, removed: change.removed)
        }
        onApplied?()
        applied.applied(change)
      }
      applied.followEnded()
    }
    tasks.withLock { $0.append(follow) }
    externalFollow.withLock { $0 = follow }
  }

  /// Makes a new stream of the changes of the index of the external sessions that the follow
  /// applied (``AppliedExternalChanges``). The stream first gives the last applied change, then
  /// each later one, and it ends when the follow ends. Each change carries the progress of the
  /// index of the external sessions (`indexState`), so a reader knows when the follow applied the
  /// read of each file that the index found.
  ///
  /// - Returns: The stream.
  func externalChangesApplied() -> AsyncStream<ExternalSessionChange> {
    appliedExternalChanges.stream()
  }

  /// Stops to follow the changes of the index of the external sessions, and returns when the
  /// task that follows them ended. The cancellation ends the stream of the changes. The shutdown
  /// of the agent calls it before it waits for the saves of the index.
  func stopFollowingExternalSessions() async {
    let follow = externalFollow.withLock { held in
      defer { held = nil }
      return held
    }
    follow?.cancel()
    await follow?.value
  }

  /// Starts the reconcile at launch in a task with a low priority
  /// (``reconcile(folders:recordingRoot:liveHistory:)``).
  ///
  /// - Parameters:
  ///   - folders: Gives the working folders of the project store.
  ///   - recordingRoot: Gives the recording root of a working folder.
  ///   - liveHistory: Gives the retained history of a session of the session table. The default
  ///     holds no session.
  func startReconcile(
    folders: @escaping FolderReader, recordingRoot: @escaping RecordingRootReader,
    liveHistory: @escaping LiveHistory = { _ in nil }
  ) {
    let reconcile = Task(priority: .background) { [weak self] in
      let projectFolders: [URL]
      do {
        projectFolders = try folders()
      } catch {
        ACPAgentTelemetry.logger(.transcriptSearch).warning(
          "The project store cannot be read. The transcript search reconciles no folder.",
          metadata: ACPAgentTelemetry.errorMetadata(error))
        return
      }
      await self?.reconcile(
        folders: projectFolders, recordingRoot: recordingRoot, liveHistory: liveHistory)
    }
    tasks.withLock { $0.append(reconcile) }
    launchReconcile.withLock { $0 = reconcile }
  }

  /// Reconciles the index with the recorded sessions of a set of working folders.
  ///
  /// The reconcile skips each folder that the rule of the index (``TranscriptSearchIndex/
  /// readableFolder``) tells it cannot read: it reads nothing in that folder, also not its
  /// settings, and the items of its sessions stay. For each other folder it reads the recording
  /// root, and puts the reconcile of the folder in the queue of changes. The reconcile of a
  /// folder reads the history of each session of the root when its turn comes
  /// (``RecordedHistory``), gives the chunk items of each session, and removes the items of each
  /// session of the folder that has no history.
  ///
  /// - Parameters:
  ///   - folders: The working folders of the project store.
  ///   - recordingRoot: Gives the recording root of a working folder.
  ///   - liveHistory: Gives the retained history of a session of the session table. The default
  ///     holds no session.
  func reconcile(
    folders: [URL], recordingRoot: RecordingRootReader,
    liveHistory: @escaping LiveHistory = { _ in nil }
  ) async {
    for folder in folders where index.readableFolder(folder) {
      do {
        let root = try await recordingRoot(folder)
        changes.yield(
          .reconcile(
            TranscriptSearchFolder(folder: folder, recordingRoot: root), liveHistory: liveHistory))
      } catch {
        ACPAgentTelemetry.logger(.transcriptSearch).warning(
          "The settings of a project cannot be read. The transcript search does not reconcile it.",
          metadata: ACPAgentTelemetry.errorMetadata(error))
      }
    }
  }
}

/// One working folder that the reconcile reads, with the recording root of its sessions.
struct TranscriptSearchFolder: Sendable {
  /// The working folder.
  let folder: URL

  /// The recording root of the sessions of the folder.
  let recordingRoot: URL
}

/// Applies the changes of ``TranscriptSearchUpdates`` to the index, one at a time.
actor TranscriptSearchApplier {
  /// The index.
  let index: TranscriptSearchIndex

  /// Reads the summary of a session in the session directory.
  private var summaryReader: TranscriptSearchUpdates.SummaryReader

  /// Makes the applier.
  ///
  /// - Parameters:
  ///   - index: The index.
  ///   - summaryReader: Reads the summary of a session in the session directory.
  init(index: TranscriptSearchIndex, summaryReader: @escaping TranscriptSearchUpdates.SummaryReader)
  {
    self.index = index
    self.summaryReader = summaryReader
  }

  /// Replaces the reader of the summary of a session.
  ///
  /// - Parameter reader: The new reader.
  func useSummaryReader(_ reader: @escaping TranscriptSearchUpdates.SummaryReader) {
    summaryReader = reader
  }

  /// Applies one change.
  ///
  /// - Parameter change: The change.
  func apply(_ change: TranscriptSearchUpdates.Change) async {
    switch change {
    case .history(let session, let history, let summary):
      await indexHistory(history, of: session, summary: summary)
    case .facts(let summary):
      await index.update(
        session: SessionId(rawValue: summary.id.description),
        metadata: TranscriptSessionMetadata(summary: summary))
    case .factsOfSession(let id):
      let session = SessionId(rawValue: id.description)
      guard let summary = await readSummary(of: session) else {
        return
      }
      await index.update(session: session, metadata: TranscriptSessionMetadata(summary: summary))
    case .removal(let sessions):
      await index.index([:], removing: sessions)
    case .reconcile(let folder, let liveHistory):
      await reconcile(folder, liveHistory: liveHistory)
    case .mark(let mark):
      mark.resume()
    }
  }

  /// Indexes the history of a session with its facts. A session whose facts the directory does
  /// not give is not indexed: the `started` event of the session gives its facts later.
  ///
  /// - Parameters:
  ///   - history: The retained history of the session.
  ///   - session: The session.
  ///   - summary: The summary of the session, or `nil` to read it from the directory.
  private func indexHistory(
    _ history: SessionMergeEngine, of session: SessionId, summary: SessionSummary?
  ) async {
    let known = if let summary { summary } else { await readSummary(of: session) }
    guard let known else {
      return
    }
    await index.index(
      session: session, chunks: history.searchChunks,
      metadata: TranscriptSessionMetadata(summary: known))
  }

  /// Reads the summary of a session from the session directory. A failed read is logged.
  ///
  /// - Parameter session: The session.
  /// - Returns: The summary, or `nil` when the directory does not know the session or the read
  ///   failed.
  private func readSummary(of session: SessionId) async -> SessionSummary? {
    guard let id = ULID(ulidString: session.rawValue) else {
      return nil
    }
    do {
      return try await summaryReader(id)
    } catch {
      ACPAgentTelemetry.logger(.transcriptSearch).warning(
        "The facts of a session did not read. The transcript search keeps its old items.",
        metadata: ACPAgentTelemetry.errorMetadata(error, sessionId: session))
      return nil
    }
  }
}
