import Dispatch
import Foundation

/// The standard output of a child process, read until the child exits.
///
/// A read of a pipe to its end (`readDataToEndOfFile`) waits until every write
/// end of the pipe is closed. A child of the child (a daemon that git starts,
/// a background shell command) holds a copy of the write end, so the read
/// does not end although the process exited. This type does not wait for the
/// end of the pipe. It reads on a dispatch queue while the child runs, so a
/// child that writes more than the pipe buffer does not block. At the exit it
/// reads what the pipe holds now, and stops. Everything that the child wrote
/// is in the pipe at its exit, so no output is lost.
///
/// All reads and the final drain run on one serial queue, so the drain comes
/// after each read that was already started: there is no race, no clock and no
/// poll. It sets the `terminationHandler` of the process, so make it before
/// `run()`, and do not make a ``ProcessExitEvent`` for the same process.
public final class ProcessOutputCapture: Sendable {
  /// What the capture holds: the bytes read so far, and whether the child exited.
  private struct Captured: Sendable {
    var data = Data()
    var isFinished = false
  }

  /// The captured bytes and the exit flag, with the waits on them.
  private let captured = WatchedValue(Captured())

  /// The queue of all reads of the pipe.
  private let queue = DispatchQueue(label: "ProcessOutputCapture")

  /// The source that reads the pipe when it holds data.
  private let source: any DispatchSourceRead

  /// The read end of the pipe.
  private let descriptor: Int32

  /// Starts to read `pipe`. Call it before `process.run()`.
  ///
  /// - Parameters:
  ///   - process: The child. Its standard output must be `pipe`.
  ///   - pipe: The pipe that is the standard output of `process`.
  public init(watching process: Process, readingOutputOf pipe: Pipe) {
    let descriptor = pipe.fileHandleForReading.fileDescriptor
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    self.descriptor = descriptor
    let queue = queue
    let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
    self.source = source
    let captured = captured
    source.setEventHandler {
      let (bytes, isEnd) = Self.readAvailable(from: descriptor)
      captured.update { $0.data.append(bytes) }
      if isEnd { source.cancel() }
    }
    source.resume()
    process.terminationHandler = { _ in
      queue.async {
        let (bytes, _) = Self.readAvailable(from: descriptor)
        source.cancel()
        captured.update {
          $0.data.append(bytes)
          $0.isFinished = true
        }
      }
    }
  }

  /// Reads the bytes that the pipe holds now, and does not wait for more.
  ///
  /// - Parameter descriptor: The non-blocking read end of the pipe.
  /// - Returns: The bytes, and whether the pipe is at its end.
  private static func readAvailable(from descriptor: Int32) -> (Data, Bool) {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65_536)
    while true {
      let count = read(descriptor, &buffer, buffer.count)
      if count > 0 {
        data.append(contentsOf: buffer[0..<count])
      } else if count == 0 {
        return (data, true)
      } else if errno == EINTR {
        continue
      } else {
        return (data, false)
      }
    }
  }

  /// Stops the read source. Call it (with `defer`) before the pipe goes away, also when the
  /// spawn failed or the wait was cancelled. It does nothing when the source already stopped.
  public func stop() {
    source.cancel()
  }

  /// Waits until the child exited, and gives everything that it wrote to its
  /// standard output.
  ///
  /// - Returns: The bytes of the standard output.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  public func output() async throws -> Data {
    try await captured.wait(for: "the exit of the child") { $0.isFinished }.data
  }
}
