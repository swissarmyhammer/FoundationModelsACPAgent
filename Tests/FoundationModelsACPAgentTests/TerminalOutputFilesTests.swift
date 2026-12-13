import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The engines of the agent keep the output of a terminal in files, and not in memory.
@Suite(.closesHarnesses) struct TerminalOutputFilesTests {
  /// The terminal of the tests.
  private static let terminalId = TerminalId(rawValue: "terminal-1")

  /// The number of chunks of the large output.
  private static let chunkCount = 50

  /// The bytes of one chunk: 1 MiB, so the large output is 50 MiB.
  private static let chunkSize = 1 << 20

  /// A new empty folder for the files of one test.
  private static func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("TerminalOutputFilesTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// The chunk update of `bytes`.
  private static func chunk(_ bytes: Data) -> SessionUpdate {
    .terminalOutputChunk(
      TerminalOutputChunk(data: bytes.base64EncodedString(), terminalId: terminalId))
  }

  /// The only terminal of an engine.
  private static func terminal(of engine: SessionMergeEngine) throws -> AccumulatedTerminal {
    for entry in engine.entries {
      if case .terminal(_, let terminal) = entry.kind { return terminal }
    }
    throw TerminalMissing()
  }

  /// The engine has no terminal.
  private struct TerminalMissing: Error {}

  /// The size of a file in bytes.
  private static func size(of url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
  }

  /// With no file source the 50 MiB are in memory: the output has no file. With the helper the
  /// output is in a file that holds all bytes, and the engine holds no bytes in memory.
  @Test func aLargeOutputIsInTheFileAndNotInMemory() throws {
    let folder = try Self.makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let bytes = Data(repeating: UInt8(ascii: "x"), count: Self.chunkSize)
    var inMemory = SessionMergeEngine()
    var inFile = TerminalOutputFiles.engine(in: folder)
    for _ in 0..<Self.chunkCount {
      inMemory.apply(Self.chunk(bytes))
      inFile.apply(Self.chunk(bytes))
    }
    let total = Self.chunkCount * Self.chunkSize

    let before = try Self.terminal(of: inMemory).output
    #expect(before.count == total)
    #expect(before.fileURL == nil)

    var path = ""
    do {
      let after = try Self.terminal(of: inFile).output
      #expect(after.count == total)
      let file = try #require(after.fileURL)
      #expect(file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
      #expect(try Self.size(of: file) == total)
      #expect(try after.data(in: 0..<16) == Data(repeating: UInt8(ascii: "x"), count: 16))
      #expect(try Self.terminal(of: inFile).outputFailure == nil)
      path = file.path
    }
    inFile = SessionMergeEngine()
    #expect(!FileManager.default.fileExists(atPath: path))
  }

  /// A folder that cannot be made shows as an output failure, and the engine goes on.
  @Test func aFailingFileFactoryShowsAnOutputFailure() throws {
    let folder = try Self.makeFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let blocker = folder.appendingPathComponent("file", isDirectory: false)
    try Data().write(to: blocker)
    var engine = TerminalOutputFiles.engine(in: blocker.appendingPathComponent("inside"))

    engine.apply(Self.chunk(Data("lost".utf8)))

    let terminal = try Self.terminal(of: engine)
    #expect(terminal.outputFailure?.lostByteCount == 4)
    #expect(terminal.output.count == 0)
  }

  /// Records one chunk of output in the history of the session of the fixture, and gives the file of
  /// the output. No copy of the history stays after the call, so only the session holds the file.
  private static func recordTerminalOutput(in fixture: ScriptedPromptFixture) async throws -> URL {
    let entry = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    entry.retainedHistory.apply(chunk(Data("output".utf8)))
    return try #require(try Self.terminal(of: entry.retainedHistory.snapshot).output.fileURL)
  }

  /// The file of a terminal in the history of a session is gone when the session is closed.
  @Test func aClosedSessionLeavesNoTerminalFile() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "TerminalOutputFilesTests-close")
    let file = try await Self.recordTerminalOutput(in: fixture)
    #expect(FileManager.default.fileExists(atPath: file.path))

    try await fixture.harness.closeSession(fixture.sessionId)
    // The close gives the history to the search index. The index holds the file until it applied the change.
    await fixture.harness.agent.transcriptSearchUpdates.waitUntilApplied()

    #expect(!FileManager.default.fileExists(atPath: file.path))
    await fixture.close()
  }
}
