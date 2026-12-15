import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// The shutdown of the host always ends (card ^b4zf9hh).
///
/// A host quits with ``RoutedACPAgent/shutdownAfterConnectionTeardown()``. Before, the shutdown
/// waited for the value of the teardown task of each bound connection. That wait had no end when
/// the host did not close its connection, and it did not end when its task was cancelled. A quit of
/// the app or a close of its window then waited for ever.
///
/// Each test here has no clock and no time limit. A test of a wait runs the wait on one serial
/// queue (``returnsAtTheCancel(of:)``), so a wait that does not end on a cancel fails the test. A
/// test of a closed connection waits for the first of two events
/// (``closesTheConnection(after:of:)``): the end of the teardown of the connection, or the end of
/// the shutdown. A test of a step that a package can hold (``UncancellableHold``) runs that step
/// alone on the serial queue (``returnsAtTheCancel(of:)``): a step that does not end at the cancel
/// then fails the test, and does not hang it. A test that holds a step inside the whole shutdown
/// can only wait for the end of the shutdown, because no other event tells that a shutdown does
/// not end. The request test (``aCancelledShutdownEndsTheRequestThatWaitsForTheClient()``) is
/// such a test: it ends at the first of the end of the request and the end of the shutdown, so a
/// product that does not close the connection fails it.
@Suite(.closesHarnesses) struct ShutdownEndsTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ShutdownEndsTests"

  /// The label of the serial queue that runs a wait and its cancel.
  private static let queueLabel = "ShutdownEndsTests.serial"

  /// The text that the model gives before it holds the pass.
  private static let startedText = "SHUTDOWN-ENDS-STARTED"

  /// The text of the prompt.
  private static let promptText = "Hold the pass."

  /// The extension notification that the agent side sends to learn if it is closed.
  private static let probeMethod = "_shutdownEndsTests/probe"

  // MARK: - The wait for the teardown

  /// A cancelled wait for the teardown returns while the connection is open.
  @Test
  func aCancelledTeardownWaitReturnsWhileTheConnectionIsOpen() async throws {
    let harness = try await Self.makeHarnessThatEndsAfterTheTest()

    let returned = await Self.returnsAtTheCancel { await harness.agent.waitForConnectionTeardown() }

    #expect(returned)
  }

  /// A wait for the teardown returns at once when the connection closed before the wait.
  @Test
  func aTeardownWaitReturnsWhenTheConnectionClosedBeforeTheWait() async throws {
    let harness = try await Self.makeHarnessThatEndsAfterTheTest()
    await harness.connection.close()
    await harness.agent.waitForTeardown(of: harness.routedConnection.id)

    let returned = await Self.returnsAtTheCancel { await harness.agent.waitForConnectionTeardown() }

    #expect(returned)
  }

  // MARK: - A connection that the host did not close

  /// A shutdown with no cancel closes the agent side of a connection that the host did not close.
  @Test
  func aShutdownWithNoCancelClosesTheConnectionThatTheHostDidNotClose() async throws {
    let harness = try await AgentClientHarness.make()
    let agent = harness.agent

    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }

    #expect(try await Self.closesTheConnection(after: shutdown, of: harness))
  }

  /// A cancelled shutdown closes the agent side of a connection that the host did not close.
  @Test
  func aCancelledShutdownClosesTheConnectionThatTheHostDidNotClose() async throws {
    let harness = try await AgentClientHarness.make()

    #expect(try await Self.cancelledShutdownClosesTheConnection(of: harness))
  }

  /// The teardown that a cancelled shutdown started ends: the row of the connection is gone.
  @Test
  func theTeardownThatACancelledShutdownStartedEnds() async throws {
    let harness = try await AgentClientHarness.make()
    // An open agent side has no teardown that ends. The check stops the test before that wait.
    try #require(try await Self.cancelledShutdownClosesTheConnection(of: harness))

    await harness.agent.waitForTeardown(of: harness.routedConnection.id)

    #expect(harness.agent.connections.path(of: harness.routedConnection.id) == nil)
  }

  // MARK: - A prompt that does not end

  /// A shutdown during a prompt whose pass holds ends that prompt as interrupted.
  @Test
  func aShutdownDuringAHeldPromptEndsThePromptAsInterrupted() async throws {
    let held = try await Self.startHeldPrompt(named: "interrupted")
    defer { held.hold.release() }

    let end = try await Self.shutDownDuring(held)

    #expect(end.stopReason == .unknown(PromptExecution.interruptedStopReasonValue))
  }

  /// A shutdown during a prompt whose pass holds closes the connection of that prompt.
  @Test
  func aShutdownDuringAHeldPromptClosesTheConnection() async throws {
    let held = try await Self.startHeldPrompt(named: "closed")
    defer { held.hold.release() }

    let end = try await Self.shutDownDuring(held)

    #expect(end.isClosed)
  }

  // MARK: - The table of the connections

  /// The table keeps no entry of a connection after its teardown ended.
  @Test
  func theEntryOfAConnectionLeavesTheTableAfterItsTeardown() async throws {
    let harness = try await Self.makeHarnessThatEndsAfterTheTest()
    await harness.connection.close()

    await harness.agent.waitForTeardown(of: harness.routedConnection.id)

    #expect(harness.agent.connectionTeardowns.count == 0)
  }

  // MARK: - A stop that does not end

  /// The wait for a stop ends at the cancel, while the stop does not end.
  @Test
  func theWaitForAStopEndsAtTheCancelWhileTheStopDoesNotEnd() async {
    let hold = UncancellableHold()
    defer { hold.release() }

    let returned = await Self.returnsAtTheCancel {
      await CancellableWait.stop { await hold.wait() }
    }

    #expect(returned)
  }

  /// The wait for the delivery of the hook events ends at the cancel while a stop of a package does
  /// not end: the delivery of the `SessionEnd` to a hook visitor holds until the test releases it.
  ///
  /// The test runs the wait of the shutdown alone, on one serial queue (``returnsAtTheCancel(of:)``),
  /// so a wait that does not end at the cancel fails the test with `false`. A test of the whole
  /// shutdown could only wait for its end, and it would hang when a step ignores the cancel (card
  /// ^b4zf9hh).
  @Test
  func theWaitForTheHookEventsEndsAtTheCancelWhileAVisitorHolds() async throws {
    let hold = UncancellableHold()
    defer { hold.release() }
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(Self.label)-hook",
      hookVisitors: [HeldSessionEndVisitor(hold: hold)])
    let agent = fixture.harness.agent
    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))
    try await hold.waitForArrival()

    let returned = await Self.returnsAtTheCancel { await agent.drainHookEvents(endsAtCancel: true) }

    #expect(returned)
  }

  /// The wait for the search index ends at the cancel while the index does not apply its changes:
  /// the read of the summary of a session holds until the test releases it. The test runs the
  /// wait alone, as ``theWaitForTheHookEventsEndsAtTheCancelWhileAVisitorHolds()`` does.
  @Test
  func theWaitForTheSearchIndexEndsAtTheCancelWhileTheIndexHolds() async throws {
    let hold = UncancellableHold()
    defer { hold.release() }
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(Self.startedText), .endPass], label: "\(Self.label)-index")
    let agent = fixture.harness.agent
    await agent.transcriptSearchUpdates.useSummaryReader { _ in
      await hold.wait()
      return nil
    }
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.promptText)
    try await hold.waitForArrival()

    let returned = await Self.returnsAtTheCancel { await agent.waitUntilTheSearchIndexApplied() }

    #expect(returned)
  }

  // MARK: - A question of a session that the shutdown did not pause yet

  /// A cancelled shutdown closes the connection while a child, which the shutdown pauses after
  /// its root, waits for the answer of a permission request. The call of the child is not ended
  /// with a `cancel`: its status in the history file is `paused`, or `in_progress` when the cancel
  /// came before the shutdown closed the child (the file is written at that close, and the run
  /// is orphaned in the journal, so a resume restores it). A final status is the failure.
  @Test
  func aCancelledShutdownPausesTheCallOfAChildThatWaitsForTheClient() async throws {
    let run = try await ChildPermissionTests.startAskingRun(runClock: ManualRunClock())
    let agent = run.fixture.harness.agent
    let childDirectory = try #require(await agent.sessions[run.childId]).transcriptDirectory

    await Self.shutDownAndCancel(agent)

    let history = try #require(try SessionHistoryFile.read(from: childDirectory))
    let statuses = history.toolCalls.map(\.status)
    #expect(
      statuses == [.value(.paused)] || statuses == [.value(.inProgress)],
      "a final status ended the call for good: \(statuses)")
  }

  /// The run of that child stays restorable: it is orphaned in the journal of the root, and it
  /// has no ended mark.
  @Test
  func aCancelledShutdownLeavesTheRunOfAWaitingChildRestorable() async throws {
    let run = try await ChildPermissionTests.startAskingRun(runClock: ManualRunClock())
    let agent = run.fixture.harness.agent
    let rootID = try #require(await agent.sessions[run.rootId]).session.id
    let directory = agent.sessionDirectory

    await Self.shutDownAndCancel(agent)

    let statuses = try await directory.runStatuses(of: rootID)
    let children = try await directory.recordedChildren(of: rootID)
    #expect(Array(statuses.values) == [.orphaned], "\(statuses)")
    #expect(children.map(\.ended?.reason) == [nil])
  }

  // MARK: - A request that waits for the client

  /// A cancel of a shutdown whose step waits for a reply of the client ends that request with
  /// `ConnectionError.closed`. The step is a hook visitor of the `SessionEnd`: the shutdown waits
  /// for its delivery, and the client holds the permission request with no answer.
  @Test
  func aCancelledShutdownEndsTheRequestThatWaitsForTheClient() async throws {
    let visitor = RequestingSessionEndVisitor()
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(Self.label)-request", hookVisitors: [visitor])
    visitor.target.update { $0 = (fixture.harness.agentConnection, fixture.sessionId) }
    let agent = fixture.harness.agent
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    _ = try await visitor.outcome.wait(for: "the request waits for the client") { $0 == .waiting }

    Self.cancel(shutdown)
    // Two events end the wait, so a product that does not close the connection fails the test
    // and does not hang it: the request ended, or the shutdown ended. A shutdown that ended
    // with an open agent side did not reject the request, and the wait for its outcome would
    // have no end, so the test does not make it.
    let ends = OneShot()
    Task {
      _ = try? await visitor.outcome.wait(for: "the request ended") { $0 != .waiting }
      ends.fire(true)
    }
    Task {
      await shutdown.value
      ends.fire(await Self.isAgentSideClosed(fixture.harness))
    }
    try #require(
      try await ends.wait(for: "the request or the shutdown ended"))
    let outcome = try await visitor.outcome.wait(for: "the request ended") { $0 != .waiting }
    await shutdown.value

    #expect(outcome == .closed)
  }

  // MARK: - Helpers

  /// Makes a harness whose agent the trait shuts down after the test, so each watch of the agent
  /// stops. A test of a wait does not shut the agent down itself.
  ///
  /// - Returns: The harness.
  /// - Throws: Whatever the harness throws.
  private static func makeHarnessThatEndsAfterTheTest() async throws -> AgentClientHarness {
    let harness = try await AgentClientHarness.make()
    HarnessRegistry.endAfterTheCurrentTest(harness.agent)
    return harness
  }

  /// Runs `wait` in a task on one serial queue, cancels that task in the next step of the queue,
  /// and tells whether `wait` returned before the step after the cancel.
  ///
  /// The queue runs one step at a time, in order. A wait that ends on a cancel resumes inside
  /// `cancel()`, so its next step is in the queue before the step that gives `false`. A wait that
  /// returns with no suspension ends in its first step. A wait that does not end on the cancel
  /// stays open: the test then gets `false`, and it ends with no time limit. The close of the
  /// harness at the end of the test ends that wait.
  ///
  /// - Parameter wait: The wait to run.
  /// - Returns: `true` when `wait` returned before the step after the cancel.
  private static func returnsAtTheCancel(of wait: @escaping @Sendable () async -> Void) async -> Bool {
    let executor = BlockingFileReadExecutor(queue: DispatchQueue(label: queueLabel))
    let returned = OneShot()
    let waiter = Task(executorPreference: executor) {
      await wait()
      returned.fire(true)
    }
    Task(executorPreference: executor) {
      waiter.cancel()
      Task(executorPreference: executor) { returned.fire(false) }
    }
    return await withCheckedContinuation { returned.arm($0) }
  }

  /// Tells whether `shutdown` closed the connection of `harness`, at the first of two events:
  ///
  /// - the teardown of the connection ended: the agent closed it, so the result is `true`;
  /// - the shutdown ended: the result is what the agent side tells (``isAgentSideClosed(_:)``).
  ///
  /// The teardown ends with no wait for the end of the shutdown, so a step of the shutdown that
  /// does not end keeps no test open when the shutdown closed the connection.
  ///
  /// - Parameters:
  ///   - shutdown: The task of the shutdown.
  ///   - harness: The harness of the connection.
  /// - Returns: `true` when the agent closed the connection.
  private static func closesTheConnection(
    after shutdown: Task<Void, Never>, of harness: AgentClientHarness
  ) async throws -> Bool {
    let closed = OneShot()
    let agent = harness.agent
    let id = harness.routedConnection.id
    Task {
      await agent.waitForTeardown(of: id)
      closed.fire(true)
    }
    Task {
      await shutdown.value
      closed.fire(await isAgentSideClosed(harness))
    }
    return try await closed.wait(for: "the teardown or the shutdown closed the connection")
  }

  /// Runs the shutdown of the host, cancels it at once, and tells whether it closed the
  /// connection of `harness` (``closesTheConnection(after:of:)``).
  ///
  /// A correct shutdown closes each open connection also when it is cancelled. The cancel lets a
  /// shutdown that waits for an open connection return, so the test fails and does not hang.
  ///
  /// - Parameter harness: The harness of the connection.
  /// - Returns: `true` when the agent closed the connection.
  private static func cancelledShutdownClosesTheConnection(of harness: AgentClientHarness)
    async throws
    -> Bool
  {
    let agent = harness.agent
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    cancel(shutdown)
    return try await closesTheConnection(after: shutdown, of: harness)
  }

  /// Runs the shutdown of the host, cancels it at once, and waits for its end.
  ///
  /// - Parameter agent: The agent to shut down.
  private static func shutDownAndCancel(_ agent: RoutedACPAgent) async {
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    cancel(shutdown)
    await shutdown.value
  }

  /// Cancels `shutdown`. A cancelled shutdown does not wait for its stops, so a folder watch of
  /// the test can end after the shutdown returned: the check of the watched folders waits for
  /// that end.
  ///
  /// - Parameter shutdown: The task of the shutdown.
  private static func cancel(_ shutdown: Task<Void, Never>) {
    HarnessRegistry.current?.expectLateWatchEnds()
    shutdown.cancel()
  }

  /// Tells whether the agent side of the connection of `harness` is closed: a closed side refuses
  /// to send a notification.
  ///
  /// - Parameter harness: The harness of the connection.
  /// - Returns: `true` when the agent side refuses the notification as closed.
  private static func isAgentSideClosed(_ harness: AgentClientHarness) async -> Bool {
    do {
      try await harness.agentConnection.sendExtensionNotification(probeMethod, [String: String]())
      return false
    } catch ConnectionError.closed {
      return true
    } catch {
      Issue.record("The probe failed for a reason that is not the close: \(error)")
      return false
    }
  }

  /// A prompt whose pass holds until the test releases the hold.
  struct HeldPrompt {
    /// The wired agent with its one session.
    let fixture: ScriptedPromptFixture

    /// The hold of the pass of the prompt.
    let hold: ScriptedHold
  }

  /// What a shutdown during a held prompt gave.
  struct HeldPromptEnd {
    /// The stop reason of the `idle` that ended the prompt.
    let stopReason: StopReason?

    /// Whether the agent closed the connection of the prompt.
    let isClosed: Bool
  }

  /// Starts a prompt whose pass gives one text and then holds, and waits for that text.
  ///
  /// - Parameter name: The label of the test, for the folders.
  /// - Returns: The prompt that holds.
  /// - Throws: Whatever the fixture, the prompt or the wait throws.
  private static func startHeldPrompt(named name: String) async throws -> HeldPrompt {
    let hold = ScriptedHold()
    let fixture = try await ScriptedPromptFixture.make(
      script: [.textDelta(startedText), .holdUntilReleased(hold), .endPass],
      label: "\(label)-\(name)")
    // The shutdown of the test is cancelled while it runs, so the trait shuts the agent down
    // again after the test, with no cancel.
    HarnessRegistry.endAfterTheCurrentTest(fixture.harness.agent)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: promptText))
    _ = try await fixture.collector.wait(for: "the first text of the prompt") { updates in
      ScriptedPromptFixture.agentText(in: updates).contains(startedText)
    }
    return HeldPrompt(fixture: fixture, hold: hold)
  }

  /// Runs the shutdown during the held prompt, waits for the `idle` that ends the prompt, then
  /// cancels the shutdown and tells whether it closed the connection
  /// (``closesTheConnection(after:of:)``).
  ///
  /// The shutdown ends the prompt before it closes a connection, so the `idle` reaches the client.
  /// The cancel comes while the shutdown closes the session, as a cancelled close of a window.
  ///
  /// - Parameter held: The held prompt.
  /// - Returns: The stop reason of the `idle`, and whether the agent closed the connection.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled before the `idle`.
  private static func shutDownDuring(_ held: HeldPrompt) async throws -> HeldPromptEnd {
    let harness = held.fixture.harness
    let agent = harness.agent
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    defer { shutdown.cancel() }
    let updates = try await held.fixture.collector.wait(for: "the idle of the prompt") { updates in
      ScriptedPromptFixture.idleStopReason(in: updates) != nil
    }
    cancel(shutdown)
    let isClosed = try await closesTheConnection(after: shutdown, of: harness)
    return HeldPromptEnd(
      stopReason: ScriptedPromptFixture.idleStopReason(in: updates), isClosed: isClosed)
  }
}

/// A hold that a cancel does not end, as a stop of a package that does not read the cancel. The
/// holder waits until the test releases it. One task at a time waits.
struct UncancellableHold: Sendable {
  /// Whether a task arrived at the hold.
  private let arrived = WatchedValue(false)

  /// The release of the hold.
  private let released = OneShot()

  /// Records the arrival, and waits until ``release()``. A cancel does not end the wait.
  func wait() async {
    arrived.update { $0 = true }
    _ = await withCheckedContinuation { released.arm($0) }
  }

  /// Waits until a task arrived at the hold.
  ///
  /// - Throws: When the test is cancelled first.
  func waitForArrival() async throws {
    _ = try await arrived.wait(for: "a task arrives at the hold") { $0 }
  }

  /// Ends the wait, and each later wait.
  func release() {
    released.fire(true)
  }
}

/// A visitor whose work on a `SessionEnd` waits at a hold that a cancel does not end.
struct HeldSessionEndVisitor: HookVisitor {
  /// The hold.
  let hold: UncancellableHold

  /// Waits at the hold.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<SessionEnd>) async {
    await hold.wait()
  }
}

/// How the permission request of a ``RequestingSessionEndVisitor`` went.
enum PermissionRequestOutcome: Sendable, Equatable {
  /// The visitor did not send the request.
  case notSent

  /// The request waits for the reply of the client.
  case waiting

  /// The client answered the request.
  case answered

  /// The request ended with `ConnectionError.closed`.
  case closed

  /// The request ended with another error.
  case failed
}

/// A visitor whose work on a `SessionEnd` sends one permission request to the client and waits for
/// its reply. The session model of the client holds the request until a person answers, so the
/// delivery of the `SessionEnd`, and the shutdown that waits for it, wait for that reply.
struct RequestingSessionEndVisitor: HookVisitor {
  /// The title of the permission request.
  private static let title = "Wait for the client."

  /// The agent side of the connection and the session that the request names, or `nil` before
  /// the test sets them.
  let target = WatchedValue<(connection: AgentSideConnection, sessionId: SessionId)?>(nil)

  /// How the request went.
  let outcome = WatchedValue(PermissionRequestOutcome.notSent)

  /// Sends the request, and records how it went.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<SessionEnd>) async {
    guard let target = target.value else {
      return
    }
    outcome.update { $0 = .waiting }
    let request = RequestPermissionRequest(
      options: ScriptedPermission.options, sessionId: target.sessionId,
      title: Self.title)
    do {
      _ = try await target.connection.requestPermission(request)
      outcome.update { $0 = .answered }
    } catch ConnectionError.closed {
      outcome.update { $0 = .closed }
    } catch {
      outcome.update { $0 = .failed }
    }
  }
}
