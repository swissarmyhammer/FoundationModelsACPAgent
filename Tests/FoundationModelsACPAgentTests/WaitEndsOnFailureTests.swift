import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

/// The end of a shared wait on the event that says its condition can no longer come (test rule
/// T1): the producer of the watched value ended. Such a wait fails at once with
/// ``WaitEndedOnFailure``, and a wait whose value comes late still passes.
///
/// No test here shortens the deadline. Each wait runs with ``TestWait/limit``, two minutes or
/// more, so a wait that ends with ``WaitEndedOnFailure`` ended on the event: a wait that went on
/// to its deadline throws ``ConditionWaitTimedOut``, and its test fails.
@Suite struct WaitEndsOnFailureTests {
  /// The event that the producers of these tests end at.
  private static let event = "the end of the producer"

  /// The error of `wait`, which must end on a failure event.
  ///
  /// - Parameter wait: The wait.
  /// - Returns: The error, or `nil` when the wait returned or threw another error. An issue
  ///   names that case.
  private static func failure<Value>(of wait: () async throws -> Value) async -> WaitEndedOnFailure? {
    do {
      _ = try await wait()
      Issue.record("the wait returned")
    } catch let error as WaitEndedOnFailure {
      return error
    } catch {
      Issue.record("the wait threw \(error)")
    }
    return nil
  }

  // MARK: - The watched value

  /// A producer that ends with no change that meets the condition fails the kept wait at once.
  /// The failure names the condition, the event and the last value.
  @Test
  func aKeptWaitFailsWhenItsProducerEnds() async throws {
    let watched = WatchedValue(41)
    let waiter = Task {
      await Self.failure { try await watched.wait(for: "the answer") { $0 == 42 } }
    }
    try await watched.waitUntilKept(atLeast: 1)

    watched.end(at: Self.event)

    let error = try #require(await waiter.value)
    #expect(error.condition == "the answer")
    #expect(error.event == Self.event)
    #expect(error.lastSeen == "41")
    #expect(
      error.description
        == "the wait for the answer ended at \(Self.event) before the condition came. Last seen: 41")
  }

  /// A producer that delivers late, after the wait is kept, and ends after that: the wait
  /// returns the value, and the end fails nothing.
  @Test
  func aKeptWaitPassesWhenItsProducerDeliversLateAndThenEnds() async throws {
    let watched = WatchedValue(41)
    let waiter = Task { try await watched.wait(for: "the answer") { $0 == 42 } }
    try await watched.waitUntilKept(atLeast: 1)

    watched.update { $0 = 42 }
    watched.end(at: Self.event)

    #expect(try await waiter.value == 42)
  }

  /// A wait that starts after the end returns when the last value meets its condition, and fails
  /// at once when it does not: the value changes no more.
  @Test
  func aWaitAfterTheEndReadsTheLastValue() async throws {
    let watched = WatchedValue(42)
    watched.end(at: Self.event)

    #expect(try await watched.wait(for: "the answer") { $0 == 42 } == 42)
    let error = try #require(
      await Self.failure { try await watched.wait(for: "another answer") { $0 == 43 } })
    #expect(error.condition == "another answer")
    #expect(error.lastSeen == "42")
  }

  /// The first end names the event of each failure. A second end changes nothing.
  @Test
  func theFirstEndIsTheEventOfTheFailures() async throws {
    let watched = WatchedValue(0)
    watched.end(at: Self.event)
    watched.end(at: "a later event")

    #expect(watched.endEvent == Self.event)
    let error = try #require(await Self.failure { try await watched.wait(for: "one") { $0 == 1 } })
    #expect(error.event == Self.event)
  }

  /// A wait for a count of kept waits fails when the producer ends: the end fails each kept
  /// wait, and no later wait is kept. The watcher can start before or after the end, and it
  /// fails on both paths.
  @Test
  func aWaitForKeptWaitsFailsWhenTheProducerEnds() async throws {
    let watched = WatchedValue(0)
    let waiter = Task { await Self.failure { try await watched.wait(for: "one") { $0 == 1 } } }
    try await watched.waitUntilKept(atLeast: 1)
    let watcher = Task { await Self.failure { try await watched.waitUntilKept(atLeast: 2) } }

    watched.end(at: Self.event)

    let error = try #require(await watcher.value)
    #expect(error.condition == "2 kept wait(s)")
    #expect(error.event == Self.event)
    #expect(await waiter.value != nil)
    let late = try #require(await Self.failure { try await watched.waitUntilKept(atLeast: 1) })
    #expect(late.lastSeen == "0 kept wait(s)")
  }

  // MARK: - The recorders of a client

  /// A collector whose updates ended fails a wait for an update, and names the updates it holds.
  @Test
  func aCollectorWaitFailsWhenTheUpdatesEnd() async throws {
    let collector = UpdateCollector()
    collector.end(at: Self.event)

    let error = try #require(
      await Self.failure { try await collector.wait(for: "an idle update") { !$0.isEmpty } })
    #expect(error.event == Self.event)
    #expect(error.lastSeen.contains("0 update(s)"))
  }

  /// A recorder of the requests of the agent whose requests ended fails each wait for a count.
  @Test
  func aRequestRecorderWaitFailsWhenTheRequestsEnd() async throws {
    let recorder = ElicitationWireRecorder()
    recorder.end(at: Self.event)

    let creates = try #require(await Self.failure { try await recorder.waitForCreates(count: 1) })
    #expect(creates.condition == "1 elicitation create request(s)")
    #expect(await Self.failure { try await recorder.waitForPermissions(count: 1) } != nil)
    #expect(await Self.failure { try await recorder.waitForAgentRequests(count: 1) } != nil)
  }

  /// A recorder of the GraphQL tunnel whose notifications ended fails a wait for one.
  @Test
  func aTunnelRecorderWaitFailsWhenTheNotificationsEnd() async throws {
    let recorder = GraphQLTunnelRecorder()
    recorder.end(at: Self.event)

    let error = try #require(
      await Self.failure { try await recorder.wait(for: "a notification") { !$0.isEmpty } })
    #expect(error.event == Self.event)
  }
}

/// The recorders of a harness end with its connection: a wait for an update that the wire can no
/// longer carry fails at the close, and a wait whose update came before the close passes.
@Suite(.closesHarnesses) struct HarnessWaitEndsAtTheCloseTests {
  /// The text of the event that a wait names when the connection of its harness closed.
  private static let closeText = "the close of the connection"

  /// The error of a wait for one more idle update than the collector holds.
  ///
  /// - Parameters:
  ///   - collector: The collector.
  ///   - count: The count of idle updates that never comes.
  /// - Returns: The error of the wait, or `nil` when the wait returned.
  private static func failureOfAnIdleWait(
    _ collector: UpdateCollector, count: Int
  ) async -> WaitEndedOnFailure? {
    do {
      _ = try await ScriptedPromptFixture.waitForIdle(collector, count: count)
      Issue.record("the wait returned")
    } catch let error as WaitEndedOnFailure {
      return error
    } catch {
      Issue.record("the wait threw \(error)")
    }
    return nil
  }

  /// A wait for an idle update that starts before the prompt passes when the idle comes. After
  /// the close of the harness, a wait for a second idle fails at once, and names the close and
  /// the last updates.
  @Test
  func aWaitPassesBeforeTheCloseAndFailsAfterIt() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta("late"), .endPass], label: "HarnessWaitEndsAtTheCloseTests-late")
    let collector = fixture.collector
    let waiter = Task { try await ScriptedPromptFixture.waitForIdle(collector) }
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: "Say it."))
    #expect(ScriptedPromptFixture.idleCount(in: try await waiter.value) == 1)

    await fixture.close()

    let error = try #require(await Self.failureOfAnIdleWait(collector, count: 2))
    #expect(error.condition == "2 idle update(s)")
    #expect(error.event.contains(Self.closeText))
    #expect(error.lastSeen.contains("update(s), the last"))
  }

  /// A wait that is kept when the stream from the agent ends fails at that end: the wire closed
  /// under the connection, with no close call of the test.
  @Test
  func aKeptWaitFailsWhenTheStreamFromTheAgentEnds() async throws {
    let harness = try await AgentClientHarness.makeRecording()
    let collector = try #require(harness.collector)
    let elicitations = try #require(harness.elicitations)
    let idle = Task { await Self.failureOfAnIdleWait(collector, count: 1) }
    let question = Task { () -> (any Error)? in
      do {
        _ = try await elicitations.waitForCreates(count: 1)
        return nil
      } catch {
        return error
      }
    }

    harness.wire.close()

    let error = try #require(await idle.value)
    #expect(error.event.contains(Self.closeText))
    #expect(error.lastSeen.contains("0 update(s)"))
    #expect(await question.value is WaitEndedOnFailure)
    await harness.close()
  }
}
