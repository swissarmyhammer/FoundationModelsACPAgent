import Darwin
import Foundation
import Synchronization
import FoundationModelsACPAgentTestSupport
import Testing

/// The named pipe of a test holds a writer, the test process, until the test
/// writes it (task ^jfwhwex). A shell read of the pipe thus gets the end of
/// the pipe also when the test process ends with no teardown, for example a
/// killed test run, and the shell child does not stay alive. The trait of the
/// test also ends the writer at the end of each test, on each path (card
/// ^waw3sd1), so a test that never writes the pipe leaves no reader.
@Suite(.closesHarnesses) struct NamedPipeTests {
  /// The file name of the pipe.
  private static let pipeName = "release.fifo"

  /// Opens the read end of `pipe` with no wait, and reads one time with no
  /// wait.
  ///
  /// - Parameter pipe: The named pipe.
  /// - Returns: The `errno` of the read, or `0` when the read gave the end of
  ///   the pipe.
  private static func readErrorWithNoWait(at pipe: URL) throws -> Int32 {
    let descriptor = Darwin.open(pipe.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
    try #require(descriptor >= 0)
    defer { close(descriptor) }
    var byte: UInt8 = 0
    return read(descriptor, &byte, 1) < 0 ? errno : 0
  }

  /// A reader of a new pipe finds a writer: its read waits for data
  /// (`EAGAIN`), and does not give the end of the pipe.
  @Test
  func aReaderOfANewPipeFindsAWriter() throws {
    let pipe = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-writer")
      .appendingPathComponent(Self.pipeName)

    #expect(try Self.readErrorWithNoWait(at: pipe) == EAGAIN)
  }

  /// A write whose open fails closes the write end that the test process
  /// held. A reader of the pipe then reads the end of the pipe (a read of
  /// `0` bytes), and does not wait for ever.
  ///
  /// The write is cancelled before a reader comes, thus its open fails.
  @Test
  func aFailedOpenOfAWriteClosesTheHeldWriteEnd() async throws {
    let pipe = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-failed-open")
      .appendingPathComponent(Self.pipeName)
    let write = Task { try await NamedPipe.write("text", toPipeAt: pipe) }
    write.cancel()
    await #expect(throws: CancellationError.self) { try await write.value }

    #expect(try Self.readErrorWithNoWait(at: pipe) == 0)
  }

  /// Runs `body` in the scope of the trait of a test (``ClosesHarnessesTrait``), as a test of a
  /// suite with the trait runs, so the end of the scope is the end of a test.
  ///
  /// - Parameter body: The body of the test.
  /// - Throws: The error of `body`.
  private static func inTheScopeOfATest(_ body: @escaping @Sendable () async throws -> Void)
    async throws
  {
    try await ClosesHarnessesTrait().provideScope(
      for: try #require(Test.current), testCase: Test.Case.current, performing: body)
  }

  /// A pipe that its test never writes has no writer after the test: a reader reads the end of
  /// the pipe.
  @Test func aPipeThatItsTestNeverWritesHasNoWriterAfterTheTest() async throws {
    let pipe = Mutex<URL?>(nil)

    try await Self.inTheScopeOfATest {
      let made = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-unwritten")
      pipe.withLock { $0 = made.appendingPathComponent(Self.pipeName) }
    }

    #expect(try Self.readErrorWithNoWait(at: try #require(pipe.withLock { $0 })) == 0)
  }

  /// A `cat` reader of a pipe that its test never writes reads the end of the pipe at the end
  /// of the test, and exits.
  @Test func aReaderOfAPipeThatItsTestNeverWritesExits() async throws {
    let started = Mutex<(process: Process, exit: ProcessExitEvent)?>(nil)
    let pipe = Mutex<URL?>(nil)
    try await Self.inTheScopeOfATest {
      let directory = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-reader")
      let reader = Process()
      reader.executableURL = URL(fileURLWithPath: "/bin/cat")
      reader.arguments = [Self.pipeName]
      reader.currentDirectoryURL = directory
      reader.standardOutput = FileHandle.nullDevice
      let exit = ProcessExitEvent(watching: reader)
      try reader.run()
      started.withLock { $0 = (reader, exit) }
      // An open of the write end returns when the reader holds the pipe: the reader opened it.
      let path = directory.appendingPathComponent(Self.pipeName)
      try await BlockingFIFO.openWriteEnd(at: path).close()
      pipe.withLock { $0 = path }
    }
    try #require(try Self.readErrorWithNoWait(at: try #require(pipe.withLock { $0 })) == 0)
    let reader = try #require(started.withLock { $0 })

    try await reader.exit.wait()

    #expect(reader.process.terminationStatus == 0)
  }

  /// A release of a pipe lists the reader of the pipe: the release reads the
  /// processes in the directory while the reader waits for the text.
  @Test
  func aReleaseListsTheReaderThatWaitsOnThePipe() async throws {
    let directory = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-release")
    let reader = Process()
    reader.executableURL = URL(fileURLWithPath: "/bin/cat")
    reader.arguments = [Self.pipeName]
    reader.currentDirectoryURL = directory
    reader.standardOutput = FileHandle.nullDevice
    let exit = ProcessExitEvent(watching: reader)
    try reader.run()

    let waitingProcesses = try await NamedPipe.release(
      "text", throughPipeNamed: Self.pipeName, in: directory)
    try await exit.wait()

    #expect(waitingProcesses.contains(reader.processIdentifier))
  }
}
