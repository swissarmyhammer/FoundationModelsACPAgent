import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import Synchronization

/// One column of a board record.
public struct BoardColumnSummary: Sendable, Equatable, Codable {
  /// The id of the column.
  public let id: String

  /// The name of the column.
  public let name: String

  /// The number of tasks in the column.
  public let taskCount: Int

  /// Makes a column summary.
  ///
  /// - Parameters:
  ///   - id: The id of the column.
  ///   - name: The name of the column.
  ///   - taskCount: The number of tasks in the column.
  public init(id: String, name: String, taskCount: Int) {
    self.id = id
    self.name = name
    self.taskCount = taskCount
  }
}

/// The record of the board of one folder (D214, part 3): the folder, and the columns in their
/// order with the count of tasks in each.
public struct BoardContentRecord: Sendable, Equatable, Codable, Identifiable {
  /// The folder of the board.
  public let folder: URL

  /// The columns, in their order.
  public let columns: [BoardColumnSummary]

  /// The id: the folder.
  public var id: URL { folder }

  /// Makes a board record.
  ///
  /// - Parameters:
  ///   - folder: The folder of the board.
  ///   - columns: The columns, in their order.
  public init(folder: URL, columns: [BoardColumnSummary]) {
    self.folder = folder
    self.columns = columns
  }
}

/// The id of one task record: the folder of its board and the id of the task.
public struct TaskContentID: Sendable, Hashable, Codable {
  /// The folder of the board.
  public let folder: URL

  /// The id of the task in the board.
  public let taskID: String

  /// Makes an id.
  ///
  /// - Parameters:
  ///   - folder: The folder of the board.
  ///   - taskID: The id of the task.
  public init(folder: URL, taskID: String) {
    self.folder = folder
    self.taskID = taskID
  }
}

/// One task that a task depends on.
public struct TaskDependency: Sendable, Equatable, Codable {
  /// The id of the task, or the URI text of a task of another board.
  public let id: String

  /// The title of the task, or `nil` when the board does not hold it.
  public let title: String?

  /// Makes a dependency.
  ///
  /// - Parameters:
  ///   - id: The id or the URI text of the task.
  ///   - title: The title, or `nil`.
  public init(id: String, title: String?) {
    self.id = id
    self.title = title
  }
}

/// The record of one task for the content catalog of a host (D214, part 3).
public struct TaskContentRecord: Sendable, Equatable, Codable, Identifiable {
  /// The id: the folder and the id of the task.
  public let id: TaskContentID

  /// The short id of the task.
  public let shortID: String

  /// The title.
  public let title: String

  /// The description.
  public let description: String

  /// The id of the column of the task.
  public let columnID: String

  /// The name of the column of the task.
  public let columnName: String

  /// The tags, sorted.
  public let tags: [String]

  /// The names of the assignees.
  public let assignees: [String]

  /// The tasks that the task depends on.
  public let dependsOn: [TaskDependency]

  /// The text of each comment, in order.
  public let comments: [String]

  /// The date of the creation.
  public let created: Date

  /// The date of the last change.
  public let updated: Date

  /// True when the task is done.
  public let isDone: Bool

  /// Makes a task record.
  public init(
    id: TaskContentID, shortID: String, title: String, description: String, columnID: String,
    columnName: String, tags: [String], assignees: [String], dependsOn: [TaskDependency],
    comments: [String], created: Date, updated: Date, isDone: Bool
  ) {
    self.id = id
    self.shortID = shortID
    self.title = title
    self.description = description
    self.columnID = columnID
    self.columnName = columnName
    self.tags = tags
    self.assignees = assignees
    self.dependsOn = dependsOn
    self.comments = comments
    self.created = created
    self.updated = updated
    self.isDone = isDone
  }
}

/// The board of one folder, as a source reads it.
public struct BoardContent: Sendable, Equatable {
  /// The record of the board.
  public let board: BoardContentRecord

  /// The records of the tasks.
  public let tasks: [TaskContentRecord]

  /// Makes a board content.
  ///
  /// - Parameters:
  ///   - board: The record of the board.
  ///   - tasks: The records of the tasks.
  public init(board: BoardContentRecord, tasks: [TaskContentRecord]) {
    self.board = board
    self.tasks = tasks
  }
}

/// One change of the board of one folder, as a source gives it.
public enum BoardSourceChange: Sendable, Equatable {
  /// These tasks are new or changed.
  case tasksChanged(Set<String>)

  /// These tasks went away.
  case tasksRemoved(Set<String>)

  /// The board changed: a column, a tag, an actor or the board itself.
  case boardChanged

  /// The board went away.
  case boardRemoved
}

/// The source of the boards of the folders (D214, part 3). The library does not link
/// FoundationModelsKanban, so a host gives the source: an adapter over `KanbanHost`
/// (`readBoard(inFolder:)`, `boardStamp(ofFolder:)`, `boardChanges(inFolder:)`). The source only
/// reads; its change stream can write the merge of an iCloud conflict, as `KanbanHost` does.
public protocol BoardContentSource: Sendable {
  /// The stamp of the board of a folder, or `nil` when the folder has no board. The read opens
  /// no log.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The stamp, or `nil`.
  func stamp(ofFolder folder: URL) -> ContentStamp?

  /// The board of a folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The board, or `nil` when the folder has no board.
  /// - Throws: The error of the read, for example a board of an older format.
  func board(inFolder folder: URL) async throws -> BoardContent?

  /// A stream of the changes of the board of a folder. The stream ends when the task that reads
  /// it is cancelled.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The stream.
  /// - Throws: The error of the start of the watch.
  func changes(inFolder folder: URL) async throws -> AsyncStream<BoardSourceChange>
}

/// The boards part of the content catalog (D214, part 3). A domain is the board of one known
/// folder: the folder of a session of the session directory that the `readableFolder` rule
/// permits. Its records are the tasks; ``board(of:)`` gives the record of the board.
///
/// With no source (``RoutedACPAgent/useBoardContentSource(_:)``), the part has no domain.
public struct BoardContentCatalog: Sendable {
  /// The session directory, for the known folders.
  private let directory: any SessionDirectory

  /// Tells whether the process can read a folder now with no prompt.
  private let readableFolder: @Sendable (URL) -> Bool

  /// The source of the boards, or `nil`.
  private let source: (any BoardContentSource)?

  /// The stamp of each folder that a read of this part gave, for the catch-up of a new watch, and
  /// the tasks that the reader of each open watch can have, for its removals.
  private let given: BoardGivenReads

  /// Makes the part.
  ///
  /// - Parameters:
  ///   - directory: The session directory.
  ///   - readableFolder: The folder rule of the host.
  ///   - source: The source of the boards, or `nil`.
  ///   - given: The stamps that the reads gave and the tasks of the open watches. Each part of one
  ///     agent uses the same value.
  init(
    directory: any SessionDirectory, readableFolder: @escaping @Sendable (URL) -> Bool,
    source: (any BoardContentSource)?, given: BoardGivenReads = BoardGivenReads()
  ) {
    self.directory = directory
    self.readableFolder = readableFolder
    self.source = source
    self.given = given
  }

  /// The stamp of the board of each known folder that has a board.
  ///
  /// - Returns: The stamp of each folder.
  /// - Throws: The error of the session directory.
  public func stamps() async throws -> [URL: ContentStamp] {
    guard let source else { return [:] }
    var stamps: [URL: ContentStamp] = [:]
    for folder in try await knownFolders() {
      let stamp = source.stamp(ofFolder: folder)
      given.record(stamp, for: folder)
      stamps[folder] = stamp
    }
    return stamps
  }

  /// The records of the tasks of the board of a folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The tasks, in the order of their ids, or none for a folder with no board or a
  ///   folder that the rule refuses.
  /// - Throws: The error of the read of the board.
  public func records(of folder: URL) async throws -> [TaskContentRecord] {
    try await content(of: folder)?.tasks.sorted { $0.id.taskID < $1.id.taskID } ?? []
  }

  /// The record of the board of a folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The record, or `nil` for a folder with no board or a folder that the rule refuses.
  /// - Throws: The error of the read of the board.
  public func board(of folder: URL) async throws -> BoardContentRecord? {
    try await content(of: folder)?.board
  }

  /// The record of one task.
  ///
  /// - Parameter id: The id of the task.
  /// - Returns: The record, or `nil` when the board has no such task.
  /// - Throws: The error of the read of the board.
  public func record(_ id: TaskContentID) async throws -> TaskContentRecord? {
    try await records(of: id.folder).first { $0.id == id }
  }

  /// Makes a new stream of the changes of the boards of the known folders: the folders known at
  /// the call, and the folder of each session that starts later. Each call gives a new stream of
  /// its own.
  ///
  /// - Changed tasks give `changed` with their records.
  /// - Removed tasks give `removed` with their ids. An id that the reader cannot have gives no
  ///   change: a task that was not live when the watch started and that no read gave while the
  ///   watch was open, or a task whose removal the stream gave before.
  /// - A change of the board gives `changed` with each task.
  /// - A removed board gives `domainRemoved`.
  ///
  /// The changes that the subscriber did not read wait in the stream (``ContentCatalogChange``).
  /// The stream ends when the subscriber stops it.
  ///
  /// - Returns: The stream of the changes after this call.
  public func changes() -> AsyncStream<ContentCatalogChange<URL, TaskContentRecord>> {
    let (stream, buffer) = SubscriberBuffer<
      ContentCatalogChange<URL, TaskContentRecord>
    >.makeStream()
    guard source != nil else {
      buffer.finish()
      return stream
    }
    let events = directory.events()
    let part = self
    let task = Task {
      await withTaskGroup(of: Void.self) { group in
        var watched: Set<URL> = []
        func follow(_ folder: URL) {
          guard watched.insert(folder).inserted else { return }
          group.addTask { await part.follow(folder, into: buffer) }
        }
        for folder in (try? await part.knownFolders()) ?? [] {
          follow(folder)
        }
        for await event in events {
          guard case .started(let summary, _) = event else { continue }
          let folder = summary.workingDirectory.standardizedFileURL
          if part.readableFolder(folder) {
            follow(folder)
          }
        }
        group.cancelAll()
      }
      buffer.finish()
    }
    buffer.onTermination { task.cancel() }
    return stream
  }

  // MARK: - The reads

  /// The working folder of each session of the directory that the rule permits, sorted.
  ///
  /// - Returns: The folders.
  /// - Throws: The error of the session directory.
  private func knownFolders() async throws -> [URL] {
    let summaries = try await directory.sessions(
      matching: SessionQuery(includesRecorded: true, limit: nil))
    return Set(summaries.map { $0.workingDirectory.standardizedFileURL })
      .filter(readableFolder)
      .sorted { $0.path < $1.path }
  }

  /// The board of a folder that the rule permits.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The board, or `nil`.
  /// - Throws: The error of the read of the board.
  private func content(of folder: URL) async throws -> BoardContent? {
    guard let source, readableFolder(folder) else { return nil }
    let folder = folder.standardizedFileURL
    // The stamp before the read: a board that changes during the read gives one more change of
    // the catch-up, never one less.
    given.record(source.stamp(ofFolder: folder), for: folder)
    let content = try await source.board(inFolder: folder)
    given.record(taskIDs: Set(content?.tasks.map(\.id.taskID) ?? []), for: folder)
    return content
  }

  /// The tasks of the board of a folder now. The read does not record a given stamp, so the
  /// catch-up of another watch is kept.
  ///
  /// - Parameters:
  ///   - folder: The folder.
  ///   - source: The source of the boards.
  /// - Returns: The ids of the tasks, none for a folder with no board, or `unknown` when the read
  ///   failed.
  private static func liveTasks(of folder: URL, in source: any BoardContentSource) async
    -> BoardWatchTasks
  {
    do {
      return .known(Set(try await source.board(inFolder: folder)?.tasks.map(\.id.taskID) ?? []))
    } catch {
      return .unknown
    }
  }

  /// Follows the changes of the board of one folder, and yields each change of the catalog.
  ///
  /// - Parameters:
  ///   - folder: The folder.
  ///   - buffer: The buffer of the stream of the catalog.
  private func follow(
    _ folder: URL, into buffer: SubscriberBuffer<ContentCatalogChange<URL, TaskContentRecord>>
  ) async {
    guard let source, let changes = try? await source.changes(inFolder: folder) else { return }
    // The watch is open before the read of the live tasks, so a read in between adds its tasks.
    let watch = given.openWatch(of: folder)
    defer { given.closeWatch(watch, of: folder) }
    given.add(await Self.liveTasks(of: folder, in: source), to: watch, of: folder)
    // The watch starts after the call of `changes()`. A change of the board before the watch
    // started gives no event, so compare the stamp now with the stamp that a read gave.
    if case .some(let seen) = given.stamp(of: folder) {
      let now = source.stamp(ofFolder: folder)
      if now != seen {
        if now == nil {
          buffer.yield(.domainRemoved(folder))
        } else {
          buffer.yield(.changed(folder, (try? await records(of: folder)) ?? []))
        }
      }
    }
    for await change in changes {
      switch change {
      case .tasksChanged(let ids):
        let records = ((try? await records(of: folder)) ?? []).filter { ids.contains($0.id.taskID) }
        if !records.isEmpty {
          buffer.yield(.changed(folder, records))
        }
      case .tasksRemoved(let ids):
        let gone = given.takeRemoved(ids, by: watch, of: folder)
        if !gone.isEmpty {
          buffer.yield(.removed(folder, gone.map { TaskContentID(folder: folder, taskID: $0) }))
        }
      case .boardChanged:
        buffer.yield(.changed(folder, (try? await records(of: folder)) ?? []))
      case .boardRemoved:
        buffer.yield(.domainRemoved(folder))
      }
    }
  }
}

/// The id of one open watch of the boards part: one stream of the catalog and one folder.
struct BoardWatchID: Hashable, Sendable {
  /// The value of the id.
  let value = UUID()
}

/// The tasks that the reader of one open watch can have.
enum BoardWatchTasks: Equatable, Sendable {
  /// The reader can have these tasks and no other: the tasks that were live when the watch
  /// started and the tasks that a read gave after that, less each task whose removal the watch
  /// gave.
  case known(Set<String>)

  /// The read of the live tasks failed, so the watch cannot tell which tasks the reader has. Each
  /// removal goes to the reader, also a repeat: the watch never loses a removal.
  case unknown
}

/// The stamp of the board of each folder that a read of the boards part gave, and the tasks of
/// each open watch. A new watch of a folder compares the stamp with the stamp now, so that a change
/// before the watch started is not lost. A watch gives the removal of a task only when its reader
/// can have the task, and only one time. The tasks of a watch go away with their removal and with
/// the close of the watch, so they do not grow without end.
final class BoardGivenReads: Sendable {
  /// The stamp of each folder that a read gave: `nil` for a folder with no board.
  private let stamps = Mutex<[URL: ContentStamp?]>([:])

  /// The tasks of each open watch, for each folder that has an open watch.
  private let watches = Mutex<[URL: [BoardWatchID: BoardWatchTasks]]>([:])

  /// Records the stamp that a read gave.
  ///
  /// - Parameters:
  ///   - stamp: The stamp, or `nil` for no board.
  ///   - folder: The folder.
  func record(_ stamp: ContentStamp?, for folder: URL) {
    stamps.withLock { $0[folder.standardizedFileURL] = .some(stamp) }
  }

  /// The stamp that a read gave for a folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: `nil` when no read gave a stamp; `.some(nil)` when a read found no board.
  func stamp(of folder: URL) -> ContentStamp?? {
    stamps.withLock { $0[folder.standardizedFileURL] }
  }

  /// Opens a watch of a folder with no known task.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The id of the watch.
  func openWatch(of folder: URL) -> BoardWatchID {
    let watch = BoardWatchID()
    watches.withLock { $0[folder.standardizedFileURL, default: [:]][watch] = .known([]) }
    return watch
  }

  /// Closes a watch: its tasks go away, and the folder goes away with its last watch.
  ///
  /// - Parameters:
  ///   - watch: The watch.
  ///   - folder: The folder of the watch.
  func closeWatch(_ watch: BoardWatchID, of folder: URL) {
    let key = folder.standardizedFileURL
    watches.withLock { all in
      all[key]?[watch] = nil
      if all[key]?.isEmpty == true {
        all[key] = nil
      }
    }
  }

  /// Adds the tasks of a read to one open watch.
  ///
  /// - Parameters:
  ///   - tasks: The tasks of the read, or `unknown` when the read failed.
  ///   - watch: The watch.
  ///   - folder: The folder of the watch.
  func add(_ tasks: BoardWatchTasks, to watch: BoardWatchID, of folder: URL) {
    watches.withLock { all in
      guard let now = all[folder.standardizedFileURL]?[watch] else { return }
      all[folder.standardizedFileURL]?[watch] = now.adding(tasks)
    }
  }

  /// Records the tasks that a read gave in each open watch of the folder.
  ///
  /// - Parameters:
  ///   - ids: The ids of the tasks.
  ///   - folder: The folder.
  func record(taskIDs ids: Set<String>, for folder: URL) {
    watches.withLock { all in
      all[folder.standardizedFileURL] = all[folder.standardizedFileURL]?.mapValues {
        $0.adding(.known(ids))
      }
    }
  }

  /// Takes the ids of a removal of the source for one watch: gives the ids that its reader can
  /// have, and forgets them, so that a second removal of the same id gives none.
  ///
  /// - Parameters:
  ///   - ids: The ids that the source gave as removed.
  ///   - watch: The watch.
  ///   - folder: The folder of the watch.
  /// - Returns: The ids to give to the reader, sorted.
  func takeRemoved(_ ids: Set<String>, by watch: BoardWatchID, of folder: URL) -> [String] {
    let key = folder.standardizedFileURL
    return watches.withLock { all in
      guard case .known(let known) = all[key]?[watch] else { return ids.sorted() }
      let gone = ids.intersection(known)
      all[key]?[watch] = .known(known.subtracting(gone))
      return gone.sorted()
    }
  }

  /// The tasks of the open watches of a folder. The size test of the watches reads it.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The tasks of each open watch, or `nil` when the folder has no open watch.
  func watchTasks(of folder: URL) -> [BoardWatchTasks]? {
    watches.withLock { $0[folder.standardizedFileURL].map { Array($0.values) } }
  }
}

extension BoardWatchTasks {
  /// These tasks with the tasks of a read added.
  ///
  /// - Parameter other: The tasks of the read.
  /// - Returns: The union, or `unknown` when one of the two is `unknown`.
  func adding(_ other: BoardWatchTasks) -> BoardWatchTasks {
    switch (self, other) {
    case (.known(let ids), .known(let more)): .known(ids.union(more))
    case (.unknown, _), (_, .unknown): .unknown
    }
  }
}

/// The source of the boards that a host gives to the agent.
final class BoardContentSourceHolder: Sendable {
  /// The source, or `nil`.
  private let held = Mutex<(any BoardContentSource)?>(nil)

  /// The stamps that the reads of the boards part gave, and the tasks of the open watches.
  let given = BoardGivenReads()

  /// The source now.
  var source: (any BoardContentSource)? {
    held.withLock { $0 }
  }

  /// Replaces the source.
  ///
  /// - Parameter source: The new source, or `nil`.
  func use(_ source: (any BoardContentSource)?) {
    held.withLock { $0 = source }
  }
}

extension RoutedACPAgent {
  /// Gives the source of the boards of the folders to the boards part of the content catalog
  /// (D214, part 3). The library does not link FoundationModelsKanban, so the host gives an
  /// adapter over `KanbanHost`. With no source, the boards part has no domain.
  ///
  /// - Parameter source: The source, or `nil`.
  public nonisolated func useBoardContentSource(_ source: (any BoardContentSource)?) {
    boardContentSource.use(source)
  }
}
