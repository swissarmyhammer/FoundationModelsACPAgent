import Darwin
import Foundation
import Synchronization
import FoundationModelsACPAgentTestSupport
import Testing

/// The named pipe of a test, and its reader.
///
/// The reader of a pipe waits for one line and exits when it read the line.
/// It does not wait for the end of the pipe, which a busy machine does not
/// always give to a reader that waits in its read.
///
/// The test process holds a write end of the pipe until the end of the test
/// (task ^jfwhwex). A shell read of the pipe thus gets the end of the pipe
/// also when the test process ends with no teardown, for example a killed
/// test run. The trait of the test releases the pipe at the end of each
/// test, on each path (card ^waw3sd1), so a test that never writes the pipe
/// leaves no reader.
@Suite(.closesHarnesses) struct NamedPipeTests {
  /// The file name of the pipe.
  private static let pipeName = "release.fifo"

  /// The line that a test writes into the pipe.
  private static let text = "the reader can exit"

  /// A reader of the pipe that runs, with the event of its exit and the
  /// capture of its output.
  private struct Reader: Sendable {
    /// The reader process.
    let process: Process

    /// The pipe of the standard output of the reader. The reader keeps it
    /// open for ``output``.
    let standardOutput: Pipe

    /// What the reader printed.
    let output: ProcessOutputCapture

    /// Waits for the exit of the reader.
    ///
    /// - Returns: The text that the reader printed, and its exit status.
    /// - Throws: When the exit does not come in the time limit of a test wait.
    func exit() async throws -> (printed: String, status: Int32) {
      defer { output.stop() }
      let printed = String(decoding: try await output.output(), as: UTF8.self)
      return (printed, process.terminationStatus)
    }
  }

  /// Starts the reader of the pipe ``pipeName`` in `directory`: the program
  /// and the arguments of ``NamedPipe/readCommand(forPipeNamed:)``.
  ///
  /// - Parameter directory: The working directory that holds the pipe.
  /// - Returns: The reader.
  /// - Throws: When the process cannot start.
  private static func startReader(in directory: URL) throws -> Reader {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: NamedPipe.readerPath)
    process.arguments = NamedPipe.readerArguments(forPipeNamed: pipeName)
    process.currentDirectoryURL = directory
    process.standardError = FileHandle.nullDevice
    let standardOutput = Pipe()
    process.standardOutput = standardOutput
    let output = ProcessOutputCapture(watching: process, readingOutputOf: standardOutput)
    do {
      try process.run()
    } catch {
      output.stop()
      throw error
    }
    return Reader(process: process, standardOutput: standardOutput, output: output)
  }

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

  /// A reader of a new pipe finds a writer: its read waits for data
  /// (`EAGAIN`), and does not give the end of the pipe.
  @Test
  func aReaderOfANewPipeFindsAWriter() throws {
    let pipe = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-writer")
      .appendingPathComponent(Self.pipeName)

    #expect(try Self.readErrorWithNoWait(at: pipe) == EAGAIN)
  }

  /// The reader exits on the line that the test writes, and not on the end
  /// of the pipe: after the write, the test process still holds a writer, so
  /// the pipe has no end, and the reader printed the line and exited.
  @Test
  func theReaderExitsOnTheLineOfTheWriteWhileThePipeHasAWriter() async throws {
    let directory = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-line")
    let reader = try Self.startReader(in: directory)
    let pipe = directory.appendingPathComponent(Self.pipeName)

    try await NamedPipe.write(Self.text, toPipeAt: pipe)
    let exit = try await reader.exit()

    #expect(exit.printed == Self.text + "\n")
    #expect(exit.status == 0)
    #expect(try Self.readErrorWithNoWait(at: pipe) == EAGAIN)
  }

  /// A reader that comes after a write whose open failed does not wait for
  /// ever: the end of the test releases it, and it exits.
  ///
  /// The write is cancelled before a reader comes, thus its open fails.
  @Test
  func aReaderThatComesAfterAFailedWriteExitsAtTheEndOfTheTest() async throws {
    let started = Mutex<Reader?>(nil)
    try await Self.inTheScopeOfATest {
      let directory = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-failed-open")
      let pipe = directory.appendingPathComponent(Self.pipeName)
      let write = Task { try await NamedPipe.write(Self.text, toPipeAt: pipe) }
      write.cancel()
      await #expect(throws: CancellationError.self) { try await write.value }
      let reader = try Self.startReader(in: directory)
      // An open of the write end returns when the reader holds the pipe: the reader opened it.
      try await BlockingFIFO.openWriteEnd(at: pipe).close()
      started.withLock { $0 = reader }
    }

    let reader = try #require(started.withLock { $0 })
    let exit = try await reader.exit()

    #expect(exit.printed == "\n")
    #expect(exit.status == 0)
  }

  /// A pipe has no name after its test: a reader that starts later finds no
  /// pipe, and does not wait in its open for a writer that never comes.
  @Test func aPipeHasNoNameAfterItsTest() async throws {
    let pipe = Mutex<URL?>(nil)

    try await Self.inTheScopeOfATest {
      let made = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-unwritten")
      pipe.withLock { $0 = made.appendingPathComponent(Self.pipeName) }
    }

    let path = try #require(pipe.withLock { $0 }).path
    #expect(Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC) == -1)
    #expect(errno == ENOENT)
  }

  /// A reader of a pipe that its test never writes reads the line of the
  /// release at the end of the test, and exits.
  @Test func aReaderOfAPipeThatItsTestNeverWritesExits() async throws {
    let started = Mutex<Reader?>(nil)
    try await Self.inTheScopeOfATest {
      let directory = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-reader")
      let reader = try Self.startReader(in: directory)
      // An open of the write end returns when the reader holds the pipe: the reader opened it.
      try await BlockingFIFO.openWriteEnd(at: directory.appendingPathComponent(Self.pipeName)).close()
      started.withLock { $0 = reader }
    }

    let reader = try #require(started.withLock { $0 })
    let exit = try await reader.exit()

    #expect(exit.printed == "\n")
    #expect(exit.status == 0)
  }

  /// A release of a pipe lists the reader of the pipe: the release reads the
  /// processes in the directory while the reader waits for the text.
  @Test
  func aReleaseListsTheReaderThatWaitsOnThePipe() async throws {
    let directory = try NamedPipe.makeDirectory(holding: Self.pipeName, label: "NamedPipeTests-release")
    let reader = try Self.startReader(in: directory)

    let waitingProcesses = try await NamedPipe.release(
      Self.text, throughPipeNamed: Self.pipeName, in: directory)
    let exit = try await reader.exit()

    #expect(waitingProcesses.contains(reader.process.processIdentifier))
    #expect(exit.printed == Self.text + "\n")
  }
}
