import ACPImport
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Logging
import Synchronization
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The folders with no access, the info lines of the progress of a root, and the state of an
/// index with no root (``ExternalSessionIndex``, ``LocalExternalSessionFileSystem``).
///
/// Each folder is a synthetic temporary folder. A folder with the permissions 000 gives
/// `EACCES`, as a folder of the sandbox that the user did not give access to gives `EPERM`.
@Suite(.removesTemporaryFolders) struct ExternalSessionIndexAccessTests {
  /// The prefix of the temporary folders.
  private static let label = "ExternalSessionIndexAccessTests"

  /// The number of files of the fake store.
  private static let fileCount = 3

  /// The number of project folders of the fake store.
  private static let projectCount = 1

  /// The most rows of a page.
  private static let limit = 10

  // MARK: - The file system

  @Test("the state of a path tells a missing path from a path with no access")
  func theStateOfAPathTellsMissingFromNoAccess() throws {
    let base = TemporaryFolders.make(label: Self.label)
    let closed = try Self.closedFolder(in: base)
    defer { Self.open(closed) }

    #expect(LocalExternalSessionFileSystem.pathState(of: base) == .directory)
    #expect(
      LocalExternalSessionFileSystem.pathState(of: base.appendingPathComponent("none")) == .missing)
    #expect(
      LocalExternalSessionFileSystem.pathState(of: closed.appendingPathComponent("projects"))
        == .noAccess(EACCES))
  }

  @Test("the read of a missing folder gives no item and no warning")
  func aMissingFolderGivesNoItemAndNoWarning() async throws {
    let missing = TemporaryFolders.make(label: Self.label).appendingPathComponent("projects")

    let (records, items) = try await TelemetryCapture.run(forbidding: []) { context in
      (context.logRecords, try LocalExternalSessionFileSystem().items(in: missing))
    }

    #expect(items.isEmpty)
    #expect(!records.contains { $0.level == .warning || $0.level == .error })
  }

  /// A folder that the process has no access to.
  enum ClosedFolder: String, CaseIterable, Sendable, CustomTestStringConvertible {
    /// The folder has the permissions 000: `stat` works, and the directory read fails.
    case folder

    /// The parent of the folder has the permissions 000: `stat` of the folder fails.
    case parent

    /// The name of the case in the test results.
    var testDescription: String { rawValue }
  }

  @Test("the read of a folder with no access throws, and gives a warning with the path and the errno",
    arguments: ClosedFolder.allCases)
  func aFolderWithNoAccessThrowsAndWarns(_ closed: ClosedFolder) async throws {
    let base = TemporaryFolders.make(label: Self.label)
    let parent = base.appendingPathComponent(".claude", isDirectory: true)
    let folder = parent.appendingPathComponent("projects", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let shut = closed == .folder ? folder : parent
    Self.close(shut)
    defer { Self.open(shut) }

    let (records, error) = try await TelemetryCapture.run(forbidding: []) { context in
      let error = #expect(throws: ExternalSessionNoAccessError.self) {
        try LocalExternalSessionFileSystem().items(in: folder)
      }
      return (context.logRecords, error)
    }

    let pathValue = Logger.MetadataValue.string(folder.path)
    let errnoValue = Logger.MetadataValue.string("\(EACCES)")
    let warnings = records.filter { $0.level == .warning }
    #expect(error == ExternalSessionNoAccessError(path: folder.path, code: EACCES))
    #expect(
      warnings.contains { record in
        record.metadata["path"] == pathValue && record.metadata["errno"] == errnoValue
      })
  }

  // MARK: - The index

  @Test("a root with a folder that has no access is an unreadable source, and it is not after access")
  func aRootWithNoAccessIsUnreadable() async throws {
    let base = TemporaryFolders.make(label: Self.label)
    let root = base.appendingPathComponent(".claude", isDirectory: true)
    let projects = root.appendingPathComponent("projects", isDirectory: true)
    try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
    Self.close(projects)
    defer { Self.open(projects) }
    let index = ExternalSessionIndex(fileSystem: UnwatchedLocalFileSystem(), indexFolder: nil)

    await index.replaceRoots([.claudeCode: root])
    await index.waitUntilIdle()
    let closedPage = try await index.externalSessions(ExternalSessionQuery(limit: Self.limit))
    let closedSources = await index.noAccessSources
    Self.open(projects)
    await index.rebuild(.claudeCode)
    await index.waitUntilIdle()
    let openPage = try await index.externalSessions(ExternalSessionQuery(limit: Self.limit))

    #expect(closedSources == [.claudeCode])
    #expect(closedPage.unreadableSources.contains(ImportSourceAgent.claudeCode.rawValue))
    #expect(!openPage.unreadableSources.contains(ImportSourceAgent.claudeCode.rawValue))
    await index.stop()
  }

  @Test("an index writes one info line when a root starts, when its find ends, and when its reads end")
  func anIndexWritesTheProgressOfARoot() async throws {
    let store = FakeSessionStore.make(fileCount: Self.fileCount, projectCount: Self.projectCount)
    let recorder = RecordingLogHandler.Records()
    let index = ExternalSessionIndex(
      fileSystem: store.fileSystem, indexFolder: FakeSessionStore.indexFolder, clock: store.clock,
      logger: Logger(label: Self.label) { _ in RecordingLogHandler(records: recorder) })

    await index.replaceRoots(store.roots)
    await index.waitUntilIdle()
    let lines = recorder.lines.filter { $0.level == .info }

    let source = ImportSourceAgent.claudeCode.rawValue
    #expect(
      lines.map(\.message) == [
        "A root of external sessions starts. The index loads its index file, then finds its files.",
        "The find of a root of external sessions ended.",
        "The reads of a root of external sessions ended.",
      ])
    #expect(lines.allSatisfy { $0.metadata["source"] == .string(source) })
    #expect(lines[1].metadata["filesFound"] == .string("\(Self.fileCount)"))
    #expect(lines[2].metadata["filesRead"] == .string("\(Self.fileCount)"))
    #expect(lines[2].metadata["filesUnreadable"] == .string("0"))
    await index.stop()
  }

  @Test("an index with no root is not complete, in its first change and in its counts")
  func anIndexWithNoRootIsNotComplete() async throws {
    let store = FakeSessionStore.make(fileCount: Self.fileCount, projectCount: Self.projectCount)
    let index = store.makeIndex()
    var changes = index.externalSessionChanges(folder: nil).makeAsyncIterator()

    let first = await changes.nextWithDeadline("the next element of changes")
    let counts = try await index.externalSessionCounts(source: nil, folder: nil)
    let folderCounts = try await index.externalSessionCounts(
      source: nil, folder: store.folder(ofProject: 0))

    #expect(first?.indexState == ExternalSessionIndexState(filesFound: 0, filesRead: 0, isComplete: false))
    #expect(counts.indexState.isComplete == false)
    #expect(folderCounts.indexState.isComplete == false)
    await index.stop()
  }

  @Test("an index with a root and no session file is complete after its find")
  func anIndexWithAnEmptyRootIsComplete() async throws {
    let store = FakeSessionStore.make(fileCount: 0, projectCount: Self.projectCount)
    let index = store.makeIndex()

    await index.replaceRoots(store.roots)
    await index.waitUntilIdle()

    #expect(await index.indexState == ExternalSessionIndexState(filesFound: 0, filesRead: 0, isComplete: true))
    await index.stop()
  }

  // MARK: - Helpers

  /// Makes a folder with the permissions 000 in a base folder.
  ///
  /// - Parameter base: The base folder.
  /// - Returns: The closed folder.
  /// - Throws: The error of the make of the folder.
  private static func closedFolder(in base: URL) throws -> URL {
    let folder = base.appendingPathComponent(".claude", isDirectory: true)
    try FileManager.default.createDirectory(
      at: folder.appendingPathComponent("projects"), withIntermediateDirectories: true)
    close(folder)
    return folder
  }

  /// Sets the permissions of a folder to 000.
  ///
  /// - Parameter folder: The folder.
  private static func close(_ folder: URL) {
    chmod(folder.path, 0)
  }

  /// Sets the permissions of a folder to 755, so the trait of the suite can remove it.
  ///
  /// - Parameter folder: The folder.
  private static func open(_ folder: URL) {
    chmod(folder.path, 0o755)
  }
}

/// A log handler that keeps each record in memory, for a logger that a test gives to the code.
struct RecordingLogHandler: LogHandler {
  /// One record.
  struct Line: Sendable {
    /// The level of the record.
    let level: Logger.Level

    /// The message of the record.
    let message: String

    /// The metadata of the record.
    let metadata: Logger.Metadata
  }

  /// The records of the handler. Each copy of the handler shares them.
  final class Records: Sendable {
    /// The records, in the order of their log calls.
    private let storage = Mutex<[Line]>([])

    /// The records now.
    var lines: [Line] { storage.withLock { $0 } }

    /// Keeps one record.
    ///
    /// - Parameter line: The record.
    func append(_ line: Line) {
      storage.withLock { $0.append(line) }
    }
  }

  /// The records.
  let records: Records

  var metadata: Logger.Metadata = [:]

  var logLevel: Logger.Level = .trace

  subscript(metadataKey key: String) -> Logger.Metadata.Value? {
    get { metadata[key] }
    set { metadata[key] = newValue }
  }

  func log(event: LogEvent) {
    records.append(
      Line(
        level: event.level, message: event.message.description,
        metadata: metadata.merging(event.metadata ?? [:]) { _, new in new }))
  }
}
