import Darwin
import Foundation
import FoundationModelsACPAgentTestSupport
import Synchronization
import Testing

/// A named pipe in a working directory, that a shell read of a test waits on.
///
/// A shell command `cat <name>` waits until a writer writes the pipe and
/// closes it. The test is that writer, thus the test decides when the shell
/// run settles.
///
/// The test process holds a write end of each pipe from its start until
/// ``write(_:toPipeAt:)`` (task ^jfwhwex). A shell child leads its own
/// process group, thus a kill of the test process does not reach it. When the
/// test process ends with no teardown, for example a killed test run, the
/// kernel closes that write end. The shell read then gets the end of the
/// pipe, and the shell child does not stay alive.
enum NamedPipe {
  /// The write end that the test process holds for each pipe that it did not
  /// write yet, by the path of the pipe.
  private static let heldWriteEnds = Mutex<[String: Int32]>([:])

  /// Makes a new working directory that holds one named pipe. The test
  /// process holds a write end of the pipe until ``write(_:toPipeAt:)``, or
  /// until the end of the test: the trait of the test ends the writer on each
  /// path (``endWriter(at:)``, card ^waw3sd1), so a test that never writes the
  /// pipe leaves no reader. The suite must carry `.closesHarnesses`.
  ///
  /// - Parameters:
  ///   - name: The file name of the pipe.
  ///   - label: The directory label of the calling suite.
  /// - Returns: The directory.
  /// - Throws: When the named pipe cannot be made or opened.
  static func makeDirectory(holding name: String, label: String) throws -> URL {
    let directory = makeResolvedDirectory(label: label)
    let pipe = directory.appendingPathComponent(name)
    try BlockingFIFO.makePipe(at: pipe)
    let writeEnd = try BlockingFIFO.openWriteEndWithNoReader(at: pipe)
    heldWriteEnds.withLock { $0[pipe.path] = writeEnd }
    HarnessRegistry.runAtTheEndOfTheCurrentTest { endWriter(at: pipe) }
    return directory
  }

  /// Ends the writer side of the pipe at `pipe`, so each reader of the pipe reads its end and
  /// exits: it closes the write end that the test process held, and then opens and closes a
  /// write end with no wait, which ends the wait of a reader that is in its open of the pipe. A
  /// second call does nothing more.
  ///
  /// - Parameter pipe: The named pipe.
  static func endWriter(at pipe: URL) {
    closeHeldWriteEnd(at: pipe)
    let writeEnd = Darwin.open(pipe.path, O_WRONLY | O_NONBLOCK | O_CLOEXEC)
    if writeEnd >= 0 {
      close(writeEnd)
    }
  }

  /// Closes the write end that the test process holds for the pipe at
  /// `pipe`. A second call does nothing.
  ///
  /// - Parameter pipe: The named pipe.
  private static func closeHeldWriteEnd(at pipe: URL) {
    guard let writeEnd = heldWriteEnds.withLock({ $0.removeValue(forKey: pipe.path) }) else {
      return
    }
    close(writeEnd)
  }

  /// Writes `text` into the pipe at `pipe` after a reader opened it, and
  /// then closes the write end and the write end that the test process held.
  /// The reader thus reads `text` and then the end of the stream. The open is
  /// ``BlockingFIFO/openWriteEnd(at:waitingAtMost:)``, with its default time
  /// limit.
  ///
  /// - Parameters:
  ///   - text: The text to write.
  ///   - pipe: The named pipe.
  /// - Throws: When the open or the write fails, or when no reader opened the
  ///   pipe in the time limit.
  static func write(_ text: String, toPipeAt pipe: URL) async throws {
    try await write(text, toPipeAt: pipe, whileTheReaderWaits: {})
  }

  /// Writes `text` into the pipe at `pipe` as ``write(_:toPipeAt:)`` does,
  /// and calls `body` after a reader opened the pipe and before the write.
  /// Thus `body` runs while the reader is alive and waits for `text`.
  ///
  /// The write end that the test process held is closed on each exit, also
  /// when the open, `body` or the write fails. A reader that comes later thus
  /// reads the end of the pipe, and does not wait for ever.
  ///
  /// - Parameters:
  ///   - text: The text to write.
  ///   - pipe: The named pipe.
  ///   - body: The work to do while the reader waits.
  /// - Returns: The value of `body`.
  /// - Throws: When the open, `body` or the write fails, or when no reader
  ///   opened the pipe in the time limit.
  static func write<Value>(
    _ text: String, toPipeAt pipe: URL, whileTheReaderWaits body: () throws -> Value
  ) async throws -> Value {
    defer { closeHeldWriteEnd(at: pipe) }
    let handle = try await BlockingFIFO.openWriteEnd(at: pipe)
    let value = try body()
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
    return value
  }

  /// Writes `text` into the pipe `name` in `directory`, so the shell run
  /// that waits on the pipe settles. While the reader of the pipe waits for
  /// `text`, it reads the processes in `directory`.
  ///
  /// A read after the write is not correct: the reader can exit at once.
  ///
  /// - Parameters:
  ///   - text: The release text.
  ///   - name: The file name of the pipe.
  ///   - directory: The working directory that holds the pipe.
  /// - Returns: The processes in `directory`, read while the reader waits. A
  ///   test expects this list not to be empty, thus a later check that each
  ///   process exited cannot pass with no process to check.
  /// - Throws: Whatever the write or the read of the process list throws.
  static func release(
    _ text: String, throughPipeNamed name: String, in directory: URL
  ) async throws -> [pid_t] {
    try await write(text, toPipeAt: directory.appendingPathComponent(name)) {
      try ProcessesInDirectory.pids(workingIn: directory)
    }
  }
}

/// A signal from inside a scripted pass: the pass writes a named pipe with a
/// ``ScriptedPassStep/writeFile(path:text:)`` step, and the test waits for one
/// byte of it. The wait uses no clock and no poll.
///
/// The signal holds the pipe open for reading and for writing from the start.
/// The read end keeps the byte of the step, which a pipe that no process holds
/// open would lose. The write end keeps a read from an end of file while the
/// step has not written yet.
struct NamedPipeSignal: Sendable {
  /// The open pipe.
  private let handle: FileHandle

  /// Opens the pipe at `pipe`.
  ///
  /// - Parameter pipe: The named pipe that the step writes.
  /// - Throws: The open error.
  init(pipe: URL) throws {
    handle = try FileHandle(forUpdating: pipe)
  }

  /// Waits until the step wrote one byte to the pipe, and takes that byte.
  /// The read blocks a thread, so it runs on a thread of its own and not on
  /// the cooperative pool.
  ///
  /// - Throws: The read error, or ``NamedPipeSignalError/ended`` when the pipe
  ///   ended with no byte.
  func wait() async throws {
    let handle = handle
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
      let reader = Thread {
        do {
          // The poll is the deadline of the wait: a pipe with no byte at the deadline fails.
          var request = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
          let milliseconds = Int32(clamping: TestWait.deadline.components.seconds * 1000)
          guard poll(&request, 1, milliseconds) != 0 else {
            continuation.resume(
              throwing: ConditionWaitTimedOut(
                condition: "one byte on the named pipe", lastSeen: "no byte came"))
            return
          }
          let byte = try handle.read(upToCount: 1)
          continuation.resume(with: byte?.isEmpty == false ? .success(()) : .failure(NamedPipeSignalError.ended))
        } catch {
          continuation.resume(throwing: error)
        }
      }
      reader.start()
    }
  }
}

/// An error of ``NamedPipeSignal/wait()``.
enum NamedPipeSignalError: Error {
  /// The pipe ended before a byte came.
  case ended
}
