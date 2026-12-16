import ACPImport
import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The index of the external sessions on the real disk (D212): a Claude Code root of 5,000
/// generated session files in a temporary folder. The first row of a folder costs a few bounded
/// file reads, and the build of the index adds less than 100 MB to the memory of the process.
///
/// The targets are of the D212 design (TestudoApp `features/session-import-redesign.md`, section
/// 4.6, "Targets"; section 7 asks for this test): "The first row of a folder with 5,000 files, no
/// index: < 1 s" and "Process memory added by the index, during a build and after it: < 100 MB".
///
/// The time of the first row is the time of a person on a Mac, and a shared CI Mac does not give
/// it: one build of the index took 0.13 s to its first row on a quiet Mac, and 1.15 s and 1.24 s
/// beside three other jobs (2026-12-16). So the test checks the work, which is the same on each
/// Mac and for a root of any size: the index reads the directory of the followed folder and no
/// other before it opens a file; the first row is one of the first files that it opens (one for
/// each worker); each of them is a file of the followed folder; and the index reads a bounded part
/// of each. The test prints the time of the first row.
///
/// The memory is the physical footprint of a process, read at each change that the build sends
/// and at its end. Thus the build runs in a child process of its own (an exit test), and that
/// process does no other work. In the shared test process, the live-model suites load models and
/// embed their catalogs at the same time, and the footprint of the process counts that memory
/// too. Measured on the remote Mac m3u1 (2026-12-09), with the same build of the index in one run
/// beside the live-model suites: 1,052 MB in the shared process, 37 MB in the child process. A
/// full run there read 863 MB in the shared process.
///
/// The unit suites test the index on a fake file system, and its wiring to the agent. This suite
/// reads real files, through the file system of the agent with a count of its work
/// (``CountingFileSystem``).
@Suite struct ExternalSessionRealDiskTests {
  /// The number of session files.
  private static let fileCount = 5_000

  /// The number of project folders.
  private static let projectCount = 50

  /// Each file whose number has the remainder 0 by this value is large (``largeFileSize``).
  private static let largeFileCycle = 100

  /// The approximate size of a large file: 1 MB.
  private static let largeFileSize = 1_048_576

  /// Of each 100 files, the number that are automated (`sdk-cli`). The others are typed.
  private static let automatedShare = 93

  /// The most bytes that the index reads of one file: the metadata windows of the reader (the D212
  /// design, section 4.3), 384 KB. A large file of the store has more than that.
  private static let bytesPerFileLimit = 384 * 1024

  /// The limit of the increase of the memory (the D212 design, section 4.6): 100 MB.
  private static let memoryLimit: UInt64 = 100 * 1_048_576

  @Test("the first row of a folder costs a few bounded reads, and the build adds less than 100 MB")
  func theRealDiskIndexIsCheapAndSmall() async {
    let child = await #expect(
      processExitsWith: .success, observing: [\.standardOutputContent]
    ) {
      try await ExternalSessionRealDiskTests.buildTheIndexAndCheckIt()
    }
    print(String(decoding: child?.standardOutputContent ?? [], as: UTF8.self), terminator: "")
  }

  /// Writes the store, builds the index of it, and checks the limits. Runs in the child process
  /// of the exit test only: the issues of its expectations go to the test in the parent process,
  /// and its standard output goes to the parent as the observed value.
  ///
  /// - Throws: The error of a write of the store, or of the query.
  private static func buildTheIndexAndCheckIt() async throws {
    let base = TestRunFolder.temporary.appendingPathComponent(
      "ExternalSessionRealDiskTests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent(".claude", isDirectory: true)
    try Self.writeStore(in: root)
    let fileSystem = CountingFileSystem()
    let index = ExternalSessionIndex(
      fileSystem: fileSystem, indexFolder: base.appendingPathComponent("index", isDirectory: true))
    let folder = Self.folder(of: 0)

    let memoryBefore = Self.footprint()
    var memoryHigh = memoryBefore
    var folderChanges = index.externalSessionChanges(folder: folder).makeAsyncIterator()
    var allChanges = index.externalSessionChanges(folder: nil).makeAsyncIterator()
    _ = await folderChanges.next()
    _ = await allChanges.next()
    let clock = ContinuousClock()
    let start = clock.now
    await index.replaceRoots([.claudeCode: root])
    var firstRow: ExternalSessionSummary?
    while firstRow == nil, let change = await folderChanges.next() {
      memoryHigh = max(memoryHigh, Self.footprint())
      firstRow = change.changed.first
    }
    let firstRowTime = clock.now - start
    var isComplete = false
    while !isComplete, let change = await allChanges.next() {
      memoryHigh = max(memoryHigh, Self.footprint())
      isComplete = change.indexState.isComplete
    }
    let buildTime = clock.now - start
    memoryHigh = max(memoryHigh, Self.footprint())
    let page = try await index.externalSessions(
      ExternalSessionQuery(automated: true, limit: Self.fileCount))
    let increase = memoryHigh - memoryBefore
    await index.stop()

    // A worker opens its next file after it gave its row, so the first row is of one of the first
    // files, one for each worker, on a Mac with any load.
    let work = fileSystem.work
    let firstFiles = work.opened.prefix(ExternalSessionIndex.workerCount)
    let firstBytes = firstFiles.map { work.bytesRead[$0, default: 0] }
    let followed = root.appendingPathComponent(
      "projects/\(Self.projectKey(of: folder))", isDirectory: true)

    print(
      "ExternalSessionRealDiskTests: first row \(firstRowTime), build \(buildTime), "
        + "memory increase \(increase / 1_048_576) MB; before the first open "
        + "\(work.itemsBeforeFirstOpen) directory items, then \(firstBytes) bytes of the first files")
    #expect(firstRow?.cwd?.standardizedFileURL.path == folder.path)
    #expect(page.sessions.count == Self.fileCount)
    #expect(work.itemsBeforeFirstOpen == Self.fileCount / Self.projectCount)
    let firstPath = try #require(firstRow).path
    #expect(firstFiles.contains(root.appendingPathComponent(firstPath).path))
    #expect(firstFiles.allSatisfy { $0.hasPrefix(followed.path + "/") }, "\(firstFiles)")
    #expect(firstBytes.allSatisfy { $0 > 0 && $0 <= Self.bytesPerFileLimit }, "\(firstBytes)")
    #expect(increase < Self.memoryLimit)
  }

  // MARK: - The store

  /// The working folder of a project.
  ///
  /// - Parameter project: The number of the project.
  /// - Returns: The folder.
  private static func folder(of project: Int) -> URL {
    URL(fileURLWithPath: "/work/project-\(project)", isDirectory: true)
  }

  /// The name of the project folder of a working folder in a Claude Code root.
  ///
  /// - Parameter folder: The working folder.
  /// - Returns: The name.
  private static func projectKey(of folder: URL) -> String {
    folder.path.replacingOccurrences(of: "/", with: "-")
  }

  /// Writes the Claude Code store: file `n` is in project `n % projectCount`.
  ///
  /// - Parameter root: The Claude Code root.
  /// - Throws: The error of a write.
  private static func writeStore(in root: URL) throws {
    for number in 0..<fileCount {
      let folder = folder(of: number % projectCount)
      let directory = root.appendingPathComponent(
        "projects/\(Self.projectKey(of: folder))", isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let id = UUID().uuidString.lowercased()
      try sessionFile(id: id, number: number, folder: folder)
        .write(to: directory.appendingPathComponent("\(id).jsonl"))
    }
  }

  /// The bytes of one session file: a user record, the records of an answer, and, for a large
  /// file, more answer records until the file is about ``largeFileSize``.
  ///
  /// - Parameters:
  ///   - id: The id of the session.
  ///   - number: The number of the file.
  ///   - folder: The working folder of the session.
  /// - Returns: The bytes.
  private static func sessionFile(id: String, number: Int, folder: URL) -> Data {
    let entrypoint = number % 100 < automatedShare ? "sdk-cli" : "cli"
    let minute = String(format: "%02d", number % 60)
    let user = """
      {"type":"user","uuid":"u-\(number)","sessionId":"\(id)","timestamp":"2026-11-01T10:\(minute):01.000Z","cwd":"\(folder.path)","entrypoint":"\(entrypoint)","message":{"role":"user","content":"Fix test \(number)."}}
      """
    let answer = """
      {"type":"assistant","uuid":"a-\(number)","sessionId":"\(id)","timestamp":"2026-11-01T10:\(minute):04.000Z","cwd":"\(folder.path)","message":{"role":"assistant","content":[{"type":"text","text":"Test \(number) passes now."}]}}
      """
    var lines = [user, answer]
    if number % largeFileCycle == 0 {
      let count = largeFileSize / answer.utf8.count
      lines += Array(repeating: answer, count: count)
    }
    return Data((lines + [""]).joined(separator: "\n").utf8)
  }

  // MARK: - The memory

  /// The physical footprint of this process now.
  ///
  /// - Returns: The footprint, in bytes, or 0 when the read fails.
  private static func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return info.phys_footprint
  }
}

/// The file system of the agent, with a count of the work that the index asks of it.
private final class CountingFileSystem: ExternalSessionFileSystem {
  /// The work of the index.
  struct Work: Sendable {
    /// The number of items that the directory reads gave before the first open of a file.
    var itemsBeforeFirstOpen = 0

    /// The path of each opened session file, in order.
    var opened: [String] = []

    /// The number of bytes that the index read of each file, by path.
    var bytesRead: [String: Int] = [:]
  }

  /// The file system of the agent.
  private let local = LocalExternalSessionFileSystem()

  /// The work until now.
  private let counted = Mutex(Work())

  /// The work until now.
  var work: Work { counted.withLock { $0 } }

  func items(in folder: URL) throws -> [ExternalSessionDirectoryItem] {
    let items = try local.items(in: folder)
    counted.withLock { work in
      if work.opened.isEmpty { work.itemsBeforeFirstOpen += items.count }
    }
    return items
  }

  func item(at url: URL) -> ExternalSessionDirectoryItem? {
    local.item(at: url)
  }

  func openForReading(_ file: URL) throws -> any SessionByteSource {
    counted.withLock { $0.opened.append(file.path) }
    return CountingByteSource(base: try local.openForReading(file)) { [self] count in
      counted.withLock { $0.bytesRead[file.path, default: 0] += count }
    }
  }

  func contents(of file: URL) -> Data? {
    local.contents(of: file)
  }

  func replaceContents(of file: URL, with data: Data) throws {
    try local.replaceContents(of: file, with: data)
  }

  func removeItem(at file: URL) {
    local.removeItem(at: file)
  }

  func watch(
    _ folders: [URL], onChange: @escaping @Sendable ([URL]) -> Void
  ) async -> (any ExternalSessionWatch)? {
    await local.watch(folders, onChange: onChange)
  }
}

/// The byte source of one file, with a report of each read.
private struct CountingByteSource: SessionByteSource {
  /// The source of the file.
  let base: any SessionByteSource

  /// Gets the number of bytes of each read.
  let onRead: @Sendable (Int) -> Void

  var size: Int { base.size }

  func read(offset: Int, length: Int) throws -> Data {
    let data = try base.read(offset: offset, length: length)
    onRead(data.count)
    return data
  }
}
