import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

/// The read of the output of a child ends at the exit of the child, also when a
/// child of the child still holds a copy of the write end of the pipe (card
/// ^szf7kgz). A read to the end of the pipe did not end then, and a wide test run hung.
@Suite struct ProcessOutputCaptureTests {
  /// A shell that writes `hello`, starts a background child that inherits its standard output
  /// and holds it until the named pipe `$1` gets a writer, and exits at once.
  @Test func theOutputEndsAtTheExitOfTheChildWhileAGrandchildHoldsThePipe() async throws {
    let directory = TestRunFolder.current.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let gate = directory.appendingPathComponent("gate.fifo")
    try #require(mkfifo(gate.path, 0o600) == 0)

    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "{ read line < \"$1\"; } & echo hello", "sh", gate.path]
    process.standardOutput = output
    let capture = ProcessOutputCapture(watching: process, readingOutputOf: output)
    defer { capture.stop() }
    try process.run()

    // The grandchild is alive here: it waits on the gate, and it holds the write end of the pipe.
    let data = try await capture.output()

    // Release the grandchild. The open of the write end returns when the grandchild opened the
    // gate for reading. The grandchild exits on the line that it reads: the end of a named pipe
    // is not a safe signal for a reader that waits in its read (see `NamedPipe`).
    let writer = Darwin.open(gate.path, O_WRONLY)
    try #require(writer >= 0)
    #expect(Darwin.write(writer, "\n", 1) == 1)
    close(writer)

    #expect(String(decoding: data, as: UTF8.self) == "hello\n")
  }

  /// A child that writes more than the pipe holds is read while it runs.
  @Test func aLargeOutputIsReadWhileTheChildRuns() async throws {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/head")
    process.arguments = ["-c", "1000000", "/dev/zero"]
    process.standardOutput = output
    let capture = ProcessOutputCapture(watching: process, readingOutputOf: output)
    defer { capture.stop() }
    try process.run()

    #expect(try await capture.output().count == 1_000_000)
  }
}
