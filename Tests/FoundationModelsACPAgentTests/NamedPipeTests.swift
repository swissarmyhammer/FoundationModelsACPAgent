import Darwin
import Foundation
import Testing

/// The named pipe of a test holds a writer, the test process, until the test
/// writes it (task ^jfwhwex). A shell read of the pipe thus gets the end of
/// the pipe also when the test process ends with no teardown, for example a
/// killed test run, and the shell child does not stay alive.
@Suite struct NamedPipeTests {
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
    _ = await write.result

    #expect(try Self.readErrorWithNoWait(at: pipe) == 0)
  }
}
