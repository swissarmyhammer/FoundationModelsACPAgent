import FoundationModelsACPAgentTestSupport
import Testing

/// The tests of the deadline of the shared waits: a wait for a condition that never comes fails
/// at the deadline, with a message that names the condition and the last thing seen.
@Suite struct TestWaitDeadlineTests {
  /// The deadline of these tests. Short, so the tests end at once.
  private static let shortDeadline = Duration.milliseconds(200)

  /// A wait on a watched value that never meets its condition throws the timeout error, with the
  /// name of the condition and the last value.
  @Test
  func aWatchedValueWaitFailsAtTheDeadline() async {
    let watched = WatchedValue(41)
    do {
      _ = try await TestWait.withDeadline(Self.shortDeadline) {
        try await watched.wait(for: "the answer") { $0 == 42 }
      }
      Issue.record("the wait returned")
    } catch let error as ConditionWaitTimedOut {
      #expect(error.condition == "the answer")
      #expect(error.lastSeen == "41")
    } catch {
      Issue.record("the wait threw \(error)")
    }
  }

  /// A wait that succeeds before the deadline returns its value and leaves no timer behind.
  @Test
  func aWaitThatSucceedsReturnsItsValue() async throws {
    let watched = WatchedValue(0)
    let waiter = Task {
      try await TestWait.withDeadline(Self.shortDeadline) {
        try await watched.wait(for: "one") { $0 == 1 }
      }
    }
    watched.update { $0 = 1 }
    #expect(try await waiter.value == 1)
  }

  /// A wait on the updates of a collector names the last updates it saw.
  @Test
  func aCollectorWaitNamesItsLastUpdates() async {
    let collector = UpdateCollector()
    do {
      _ = try await TestWait.withDeadline(Self.shortDeadline) {
        try await collector.wait(for: "an idle update") { _ in false }
      }
      Issue.record("the wait returned")
    } catch let error as ConditionWaitTimedOut {
      #expect(error.description.contains("an idle update"))
      #expect(error.lastSeen.contains("0 update(s)"))
    } catch {
      Issue.record("the wait threw \(error)")
    }
  }

  /// A wait on a count of kept waits fails at the deadline, too.
  @Test
  func aKeptWaitCountFailsAtTheDeadline() async {
    let watched = WatchedValue(0)
    do {
      try await TestWait.withDeadline(Self.shortDeadline) {
        try await watched.waitUntilKept(atLeast: 1)
      }
      Issue.record("the wait returned")
    } catch is ConditionWaitTimedOut {
    } catch {
      Issue.record("the wait threw \(error)")
    }
  }

  /// The yield loop for a fact records a failure of the test that names the fact. The failure is
  /// expected here, so the test runs the wait where the issue is known.
  @Test
  func aYieldLoopRecordsAFailureAtTheDeadline() async {
    await withKnownIssue {
      await TestWait.withDeadline(Self.shortDeadline) {
        await TestWait.yieldUntil("a fact that never holds") { false }
      }
    }
  }

  /// A stream that gives no element records a failure, and the wait returns `nil`.
  @Test
  func aStreamWaitRecordsAFailureAtTheDeadline() async {
    let (stream, continuation) = AsyncStream.makeStream(of: Int.self)
    var element: Int?
    await withKnownIssue {
      element = await TestWait.withDeadline(Self.shortDeadline) {
        await TestWait.first(of: stream, "an element that never comes")
      }
    }
    #expect(element == nil)
    continuation.finish()
  }
}
