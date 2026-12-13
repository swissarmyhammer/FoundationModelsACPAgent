import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// How a wait for the keeps of a gate ended (``SessionAnnouncementGate/waitForKeep(_:whileRunning:)``).
enum KeepWaitEnd {
  /// The gate kept the number of sends.
  case kept

  /// The call that submits the send ended first, so the gate did not keep the send.
  case callEnded

  /// The stream of the keeps ended first, so no keep can come.
  case keepsEnded

  /// ``TestWait/deadline`` passed before any of the other events.
  case deadlinePassed
}

extension SessionAnnouncementGate {
  /// Waits until `count` sends wait in the gate, while `call` submits a send to the gate.
  ///
  /// The wait ends at the keep that makes the count (``waitForKeep(_:whileRunning:)``). When the
  /// call ends first, the gate did not keep its send. When the stream of the keeps ends first, no
  /// keep can come. Then the wait fails.
  ///
  /// - Parameters:
  ///   - count: The number of sends that wait in the gate at the end of the wait.
  ///   - call: The task that submits the send. A kept send keeps the task waiting.
  /// - Throws: An issue when the call or the stream of the keeps ended before the count.
  func waitUntilKeeping(_ count: Int, whileRunning call: Task<Void, Never>) async throws {
    let end = await waitForKeep(count, whileRunning: call)
    try #require(end == .kept, "the gate did not keep \(count) send(s): \(end)")
  }

  /// Waits for the first of three events: `count` sends wait in the gate, `call` ends, or the
  /// stream of the keeps of the gate (``keptSends()``) ends. The wait uses no clock and no poll.
  ///
  /// - Parameters:
  ///   - count: The number of sends that wait in the gate.
  ///   - call: The task of a call that can submit a send to the gate.
  /// - Returns: The first event. A cancel of the wait gives ``KeepWaitEnd/keepsEnded``.
  func waitForKeep(_ count: Int, whileRunning call: Task<Void, Never>) async -> KeepWaitEnd {
    let keeps = keptSends()
    let (ends, end) = AsyncStream.makeStream(of: KeepWaitEnd.self)
    let watch = Task {
      if self.pendingCount == count {
        end.yield(.kept)
        return
      }
      for await keep in keeps where keep.pendingCount == count {
        end.yield(.kept)
        return
      }
      end.yield(.keepsEnded)
    }
    let callEnd = Task {
      await call.value
      end.yield(.callEnded)
    }
    let timer = TestWait.timer { end.yield(.deadlinePassed) }
    defer {
      timer.cancel()
      watch.cancel()
      callEnd.cancel()
    }
    var iterator = ends.makeAsyncIterator()
    return await iterator.next() ?? .keepsEnded
  }
}
