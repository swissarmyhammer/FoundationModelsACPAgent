import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Synchronization
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The updates of the transcript search index (D207, ^en1kt61): the history of each write, the
/// changes of the session directory, and the reconcile at launch. The updates run off the turn,
/// in the order that they came.
@Suite struct TranscriptSearchUpdatesTests {
  // MARK: - Constants

  /// The prefix that names the throwaway folders of each test.
  private static let label = "TranscriptSearchUpdatesTests"

  /// The session that the tests index.
  private static let sessionId = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YB")

  /// A second session.
  private static let otherSessionId = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YC")

  /// The working folder of the sessions that the tests index.
  private static let folder = URL(fileURLWithPath: "/projects/zoo", isDirectory: true)

  /// A working folder that the process cannot read.
  private static let closedFolder = URL(fileURLWithPath: "/projects/closed", isDirectory: true)

  /// A working folder whose recording root holds a record that does not read.
  private static let badRecordFolder = URL(fileURLWithPath: "/projects/bad", isDirectory: true)

  /// The date of each summary.
  private static let summaryDate = Date(timeIntervalSince1970: 1_800_000_000)

  /// The title of each session before a change.
  private static let firstTitle = "Zebra research"

  /// The title of a session after a change.
  private static let changedTitle = "Quokka research"

  /// The time that a slow read of a recording root takes. The reconcile at launch then puts its
  /// folder in the queue after a wait that does not wait for the reconcile.
  private static let slowRootRead = Duration.milliseconds(200)

  /// The priority of the task that waits for the applied changes. It is higher than the
  /// priority of the task that applies them.
  private static let waiterPriority = TaskPriority.high

  // MARK: - Fixtures

  /// A history of one user message and one agent message.
  ///
  /// - Parameter answer: The text of the agent message.
  /// - Returns: The history.
  private static func history(answer: String) -> SessionMergeEngine {
    SessionMergeEngine(replaying: [
      .userMessage(
        UserMessage(
          messageId: MessageId(rawValue: "user-1"),
          content: .value([.text(TextContent(text: "Where do they live?"))]))),
      .agentMessageChunk(
        ContentChunk(
          content: .text(TextContent(text: answer)), messageId: MessageId(rawValue: "agent-1"))),
    ])
  }

  /// The summary of a session in the session directory.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - title: The title of the session.
  ///   - folder: The working folder of the session.
  /// - Returns: The summary.
  private static func summary(
    of session: SessionId, title: String, folder: URL = folder
  ) throws -> SessionSummary {
    SessionSummary(
      id: try session.ulid(), agentID: "default", workingDirectory: folder, title: title,
      tags: [], kind: .root, state: .idle, parent: .root, origin: .client, createdAt: summaryDate,
      updatedAt: summaryDate, isLive: true)
  }

  /// The items that the index holds for a session after its history and its summary.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - history: The history of the session.
  ///   - summary: The summary of the session.
  /// - Returns: The session item, then the chunk items.
  private static func expectedItems(
    of session: SessionId, history: SessionMergeEngine, summary: SessionSummary
  ) -> [TranscriptSearchItem] {
    [TranscriptSearchItem(session: session, metadata: TranscriptSessionMetadata(summary: summary))]
      + history.searchChunks.map { TranscriptSearchItem(chunk: $0, session: session) }
  }

  /// An empty index in a new folder.
  ///
  /// - Parameters:
  ///   - label: The label of the folder.
  ///   - readableFolder: Tells whether the process can read a folder now.
  /// - Returns: The index.
  private static func makeIndex(
    label: String, readableFolder: @escaping @Sendable (URL) -> Bool = { _ in true }
  ) async -> TranscriptSearchIndex {
    let index = TranscriptSearchIndex(
      folder: makeResolvedDirectory(label: "\(Self.label)-\(label)"), embedder: nil,
      modelID: nil, readableFolder: readableFolder)
    await index.load()
    return index
  }

  /// A session directory that only sends events. Each stream gets each event after its start, as
  /// the streams of the directory of the Router do.
  private final class EventSource: Sendable {
    /// The input of each stream.
    private let inputs = Mutex<[AsyncStream<SessionDirectoryEvent>.Continuation]>([])

    /// Called with the number of the streams after each new stream.
    private let onStream: @Sendable (Int) -> Void

    /// Makes a source with no stream.
    ///
    /// - Parameter onStream: Called with the number of the streams after each new stream.
    init(onStream: @escaping @Sendable (Int) -> Void = { _ in }) {
      self.onStream = onStream
    }

    /// Makes a new stream.
    ///
    /// - Returns: The stream.
    func events() -> AsyncStream<SessionDirectoryEvent> {
      let (stream, input) = AsyncStream.makeStream(of: SessionDirectoryEvent.self)
      let count = inputs.withLock { inputs in
        inputs.append(input)
        return inputs.count
      }
      onStream(count)
      return stream
    }

    /// Sends an event to each stream.
    ///
    /// - Parameter event: The event.
    func send(_ event: SessionDirectoryEvent) {
      for input in inputs.withLock({ $0 }) {
        input.yield(event)
      }
    }
  }

  // MARK: - The history of a write

  /// The history of a write gives the session item and the chunk items of its session.
  @Test func aWrittenHistoryGivesTheItemsOfItsSession() async throws {
    let summary = try Self.summary(of: Self.sessionId, title: Self.firstTitle)
    let history = Self.history(answer: "The quokka lives on an island.")
    let index = await Self.makeIndex(label: "history")
    let updates = TranscriptSearchUpdates(index: index) { _ in summary }

    updates.indexHistory(history, of: Self.sessionId)
    // The wait raises the task that applies the queue to the priority of this test
    // (^6yqbvx6). That task has a low priority, and a full parallel run can hold it back past
    // the timeout of the read.
    await updates.waitUntilApplied()

    #expect(
      await index.items(of: Self.sessionId)
        == Self.expectedItems(of: Self.sessionId, history: history, summary: summary))
  }

  /// A summary that does not read is logged, and the next change goes on.
  @Test func aFailedSummaryReadLetsTheNextChangeGoOn() async throws {
    let summary = try Self.summary(of: Self.sessionId, title: Self.firstTitle)
    let failing = try Self.otherSessionId.ulid()
    let index = await Self.makeIndex(label: "failure")
    let updates = TranscriptSearchUpdates(index: index) { id in
      guard id != failing else {
        throw SessionDirectoryError.unknownSession(id)
      }
      return summary
    }

    updates.indexHistory(Self.history(answer: "No answer."), of: Self.otherSessionId)
    updates.indexHistory(Self.history(answer: "The quokka."), of: Self.sessionId)
    await updates.waitUntilApplied()

    #expect(await !index.items(of: Self.sessionId).isEmpty)
  }

  // MARK: - The changes of the session directory

  /// A `started` event of a session with a history in the session table gives its items with
  /// the facts of the event. A fork registers after the write of its copy.
  @Test func aStartedSessionWithAHistoryIsIndexed() async throws {
    let summary = try Self.summary(of: Self.sessionId, title: Self.firstTitle)
    let history = Self.history(answer: "The quokka lives on an island.")
    let index = await Self.makeIndex(label: "started")
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }

    await updates.directoryEventArrived(
      .started(summary, requestedByClient: nil), liveHistory: { _ in history })
    await updates.waitUntilApplied()

    #expect(
      await index.items(of: Self.sessionId)
        == Self.expectedItems(of: Self.sessionId, history: history, summary: summary))
  }

  /// A rename gives the new session item, and the chunk items stay.
  @Test func aRenameChangesOnlyTheSessionItem() async throws {
    let summary = try Self.summary(of: Self.sessionId, title: Self.firstTitle)
    let renamed = try Self.summary(of: Self.sessionId, title: Self.changedTitle)
    let history = Self.history(answer: "The quokka lives on an island.")
    let index = await Self.makeIndex(label: "rename")
    let updates = TranscriptSearchUpdates(index: index) { _ in summary }
    updates.indexHistory(history, of: Self.sessionId)
    await updates.waitUntilApplied()

    await updates.directoryEventArrived(.factsChanged(renamed), liveHistory: { _ in nil })
    let expected = Self.expectedItems(of: Self.sessionId, history: history, summary: renamed)
    await updates.waitUntilApplied()

    #expect(await index.items(of: Self.sessionId) == expected)
  }

  /// A move to the Trash gives the new session item that the directory reads, and the chunk
  /// items stay.
  @Test func aMoveToTheTrashChangesOnlyTheSessionItem() async throws {
    let summary = try Self.summary(of: Self.sessionId, title: Self.firstTitle)
    let archived = try Self.summary(of: Self.sessionId, title: Self.changedTitle)
    let current = Mutex(summary)
    let history = Self.history(answer: "The quokka lives on an island.")
    let index = await Self.makeIndex(label: "archive")
    let updates = TranscriptSearchUpdates(index: index) { _ in current.withLock { $0 } }
    updates.indexHistory(history, of: Self.sessionId)
    await updates.waitUntilApplied()

    current.withLock { $0 = archived }
    await updates.directoryEventArrived(
      .trashed(id: try Self.sessionId.ulid()), liveHistory: { _ in nil })
    let expected = Self.expectedItems(of: Self.sessionId, history: history, summary: archived)
    await updates.waitUntilApplied()

    #expect(await index.items(of: Self.sessionId) == expected)
  }

  /// An event of the elicitation list (Needs Input) changes no item: a question names no fact
  /// of the items of its session.
  @Test(arguments: [ElicitationState.waitsForCompletion, .answered])
  func anElicitationEventChangesNoItem(state: ElicitationState) async throws {
    let summary = try Self.summary(of: Self.sessionId, title: Self.firstTitle)
    let history = Self.history(answer: "The quokka lives on an island.")
    let index = await Self.makeIndex(label: "elicitation-\(state.rawValue)")
    let updates = TranscriptSearchUpdates(index: index) { _ in summary }
    updates.indexHistory(history, of: Self.sessionId)
    await updates.waitUntilApplied()
    let before = await index.items(of: Self.sessionId)
    let session = try Self.sessionId.ulid()
    let event: SessionDirectoryEvent =
      state == .waitsForCompletion
      ? .elicitationStateChanged(id: ULID(), sessionId: session, state: state)
      : .elicitationClosed(id: ULID(), sessionId: session, state: state, reason: .answered)

    await updates.directoryEventArrived(event, liveHistory: { _ in history })
    await updates.waitUntilApplied()

    #expect(await index.items(of: Self.sessionId) == before)
  }

  /// The wait for the applied changes includes each event that the directory sent before the
  /// call, also an event that the read of the events did not get yet (^wxd62e0).
  ///
  /// A gate holds the read at the first event, and the rename waits in the stream behind it. The
  /// wait opens the gate when it makes its new stream. Thus a wait that does not include the
  /// events returns while the gate is closed, and the index then holds the old title. The read
  /// that the gate holds also has the priority of the waiter after the gate opens.
  @Test func theWaitIncludesTheDirectoryEventsThatAreNotRead() async throws {
    let gate = LateAnswerGate()
    let source = EventSource { count in
      if count > 1 {
        Task { await gate.open() }
      }
    }
    let seen = Mutex<TaskPriority?>(nil)
    let index = await Self.makeIndex(label: "unread-events")
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }
    await Self.indexStale(Self.sessionId, folder: Self.folder, in: index)
    updates.start(
      reading: { source.events() },
      liveHistory: { _ in
        await gate.wait()
        seen.withLock { $0 = Task.currentPriority }
        return nil
      })
    source.send(
      .started(
        try Self.summary(of: Self.otherSessionId, title: Self.firstTitle), requestedByClient: nil))
    let renamed = try Self.summary(of: Self.sessionId, title: Self.changedTitle)
    source.send(.factsChanged(renamed))

    await Task(priority: Self.waiterPriority) { await updates.waitUntilApplied() }.value
    let item = await index.items(of: Self.sessionId).first
    let priority = seen.withLock { $0 }
    await gate.open()

    #expect(
      item
        == TranscriptSearchItem(
          session: Self.sessionId, metadata: TranscriptSessionMetadata(summary: renamed)))
    #expect(try #require(priority) >= Self.waiterPriority)
  }

  /// The updates also read each event that the directory sends after a wait.
  @Test func aWaitLeavesTheReadOfTheDirectoryEventsOpen() async throws {
    let source = EventSource()
    let index = await Self.makeIndex(label: "events-after-wait")
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }
    await Self.indexStale(Self.sessionId, folder: Self.folder, in: index)
    updates.start(reading: { source.events() }, liveHistory: { _ in nil })

    for title in [Self.changedTitle, Self.firstTitle, Self.changedTitle] {
      let summary = try Self.summary(of: Self.sessionId, title: title)
      source.send(.factsChanged(summary))
      await updates.waitUntilApplied()

      #expect(
        await index.items(of: Self.sessionId).first
          == TranscriptSearchItem(
            session: Self.sessionId, metadata: TranscriptSessionMetadata(summary: summary)))
    }
  }

  // MARK: - The reconcile

  /// The reconcile removes the items of a session of a read folder that has no history file.
  @Test func theReconcileRemovesASessionWithNoHistoryFile() async throws {
    let index = await Self.makeIndex(label: "reconcile-removed")
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }
    let emptyRoot = makeResolvedDirectory(label: "\(Self.label)-reconcile-removed-root")
    await Self.indexStale(Self.sessionId, folder: Self.folder, in: index)

    await updates.reconcile(folders: [Self.folder], recordingRoot: { _ in emptyRoot })
    await updates.waitUntilApplied()

    #expect(await index.items(of: Self.sessionId).isEmpty)
  }

  /// The wait for the applied changes waits for the reconcile at launch: the reconcile of a
  /// folder whose recording root reads slowly is applied when the wait returns.
  @Test func theWaitIncludesTheReconcileAtLaunch() async throws {
    let index = await Self.makeIndex(label: "launch-reconcile")
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }
    let emptyRoot = makeResolvedDirectory(label: "\(Self.label)-launch-reconcile-root")
    await Self.indexStale(Self.sessionId, folder: Self.folder, in: index)

    updates.startReconcile(
      folders: { [Self.folder] },
      recordingRoot: { _ in
        try await Task.sleep(for: Self.slowRootRead)
        return emptyRoot
      })
    await updates.waitUntilApplied()

    #expect(await index.items(of: Self.sessionId).isEmpty)
  }

  /// The wait for the applied changes raises the task that applies them to the priority of the
  /// waiter (^6yqbvx6). The task has a low priority, and a loaded process keeps it back. Without
  /// the raise, the shutdown of the agent waits many seconds behind it.
  ///
  /// The raise stays after the wait. So the test first waits once with the high priority, while
  /// the queue is empty, and then gives one history. The read of the summary of that history
  /// notes the priority that the task runs at, and the test waits for that note. The test makes
  /// no second wait for the applied changes, because that wait would raise the task to the
  /// priority of the test. No step holds the task, so the read always comes, also when the wait
  /// raises nothing.
  @Test func theWaitRaisesTheApplierToThePriorityOfTheWaiter()
    async throws
  {
    let index = await Self.makeIndex(label: "priority")
    let seen = WatchedValue<TaskPriority?>(nil)
    let updates = TranscriptSearchUpdates(index: index) { _ in
      seen.update { $0 = Task.currentPriority }
      return nil
    }

    await Task(priority: Self.waiterPriority) { await updates.waitUntilApplied() }.value
    updates.indexHistory(Self.history(answer: "Quokkas live on an island."), of: Self.sessionId)
    let priority = try await seen.wait(for: "the read of the summary") { $0 != nil }

    #expect(try #require(priority) >= Self.waiterPriority)
  }

  /// The reconcile keeps the items of a session of a folder that the process cannot read.
  @Test func theReconcileKeepsTheItemsOfAClosedFolder() async throws {
    let index = await Self.makeIndex(label: "reconcile-closed") { $0 != Self.closedFolder }
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }

    _ = await Self.reconcileClosedAndOpenFolders(with: updates)

    #expect(await !index.items(of: Self.otherSessionId).isEmpty)
  }

  /// The reconcile asks for no recording root of a folder that the process cannot read.
  @Test func theReconcileReadsNoRootOfAClosedFolder() async throws {
    let index = await Self.makeIndex(label: "reconcile-no-root") { $0 != Self.closedFolder }
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }

    let asked = await Self.reconcileClosedAndOpenFolders(with: updates)

    #expect(asked == [Self.folder])
  }

  /// The reconcile keeps the items of a session whose record (`index.md`) does not read
  /// (D207, ^pqweam5).
  @Test func theReconcileKeepsTheItemsOfAnUnreadableRecord() async throws {
    let index = await Self.makeIndex(label: "reconcile-bad-record")
    let updates = TranscriptSearchUpdates(index: index) { _ in nil }
    let badRoot = try Self.rootWithUnreadableRecord(of: Self.otherSessionId)
    let emptyRoot = makeResolvedDirectory(label: "\(Self.label)-reconcile-bad-record-empty")
    await Self.indexStale(Self.otherSessionId, folder: Self.badRecordFolder, in: index)
    await Self.indexStale(Self.sessionId, folder: Self.folder, in: index)
    let stale = await index.items(of: Self.otherSessionId)

    await updates.reconcile(folders: [Self.badRecordFolder, Self.folder]) { folder in
      folder == Self.badRecordFolder ? badRoot : emptyRoot
    }
    await updates.waitUntilApplied()

    #expect(await index.items(of: Self.otherSessionId) == stale)
  }

  /// A recording root with one session folder whose record (`index.md`) holds no frontmatter.
  ///
  /// - Parameter session: The session of the folder.
  /// - Returns: The recording root.
  /// - Throws: The error of the write.
  private static func rootWithUnreadableRecord(of session: SessionId) throws -> URL {
    let root = makeResolvedDirectory(label: "\(label)-reconcile-bad-record-root")
    let sessionFolder = root.appendingPathComponent(session.rawValue, isDirectory: true)
    try FileManager.default.createDirectory(at: sessionFolder, withIntermediateDirectories: true)
    try "This record holds no frontmatter.".write(
      to: sessionFolder.appendingPathComponent(RecordedSessionIndexFile.fileName),
      atomically: true, encoding: .utf8)
    return root
  }

  /// Indexes a session with stale content: one chunk that no history file holds.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - folder: The working folder of the session.
  ///   - index: The index.
  private static func indexStale(_ session: SessionId, folder: URL, in index: TranscriptSearchIndex)
    async
  {
    await index.index(
      session: session, chunks: history(answer: "A stale answer.").searchChunks,
      metadata: TranscriptSessionMetadata(
        name: firstTitle, slug: "zebra-research", tags: [], folder: folder, agentName: nil,
        recap: nil, lastSummary: nil))
  }

  /// Reconciles a folder that the process cannot read and a folder with an empty root. The
  /// index of `updates` holds ``otherSessionId`` in the closed folder and ``sessionId`` in the
  /// open folder. The call returns after the reconcile removed ``sessionId``, so the work of
  /// the closed folder is over too.
  ///
  /// - Parameter updates: The updates. Its index reads ``closedFolder`` as closed.
  /// - Returns: The folders whose recording root the reconcile asked for, in order.
  private static func reconcileClosedAndOpenFolders(with updates: TranscriptSearchUpdates)
    async -> [URL]
  {
    let index = updates.index
    let emptyRoot = makeResolvedDirectory(label: "\(label)-reconcile-open-root")
    let asked = Mutex<[URL]>([])
    await indexStale(otherSessionId, folder: closedFolder, in: index)
    await indexStale(sessionId, folder: folder, in: index)

    await updates.reconcile(folders: [closedFolder, folder]) { folder in
      asked.withLock { $0.append(folder) }
      return emptyRoot
    }
    await updates.waitUntilApplied()
    return asked.withLock { $0 }
  }
}
