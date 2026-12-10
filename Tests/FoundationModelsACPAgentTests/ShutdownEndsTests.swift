import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsHooks
import Testing

@testable import FoundationModelsACPAgent

/// The shutdown of the host always ends (card ^b4zf9hh).
///
/// A host quits with ``RoutedACPAgent/shutdownAfterConnectionTeardown()``. Before, the shutdown
/// waited for the value of the teardown task of each bound connection. That wait had no end when
/// the host did not close its connection, and it did not end when its task was cancelled. A quit of
/// the app or a close of its window then waited for ever.
///
/// Each test here has no clock and no time limit. A test of a wait runs the wait on one serial
/// queue (``returnsAtTheCancel(of:)``). A test of a shutdown waits for the first of two events
/// (``closesTheConnection(after:of:)``): the end of the teardown of the connection, or the end of
/// the shutdown. So a test also ends when one step of the shutdown does not read the cancel, as
/// long as the shutdown closed the connection. Only a shutdown that neither closes the connection
/// nor ends keeps such a test open: no event comes from it.
///
/// A cancelled shutdown can leave one folder watch, and a second shutdown does not remove it. The
/// trait of the suite records that leak. The fix is a stop of a watch that completes when its caller
/// is cancelled (lane W, card ^y022hpv). Until that fix, the tests that cancel the shutdown while it
/// closes a session record the leak.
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

    #expect(await Self.closesTheConnection(after: shutdown, of: harness))
  }

  /// A cancelled shutdown closes the agent side of a connection that the host did not close.
  @Test
  func aCancelledShutdownClosesTheConnectionThatTheHostDidNotClose() async throws {
    let harness = try await AgentClientHarness.make()

    #expect(await Self.cancelledShutdownClosesTheConnection(of: harness))
  }

  /// The teardown that a cancelled shutdown started ends: the row of the connection is gone.
  @Test
  func theTeardownThatACancelledShutdownStartedEnds() async throws {
    let harness = try await AgentClientHarness.make()
    // An open agent side has no teardown that ends. The check stops the test before that wait.
    try #require(await Self.cancelledShutdownClosesTheConnection(of: harness))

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

    shutdown.cancel()
    let outcome = try await visitor.outcome.wait(for: "the request ended") { $0 != .waiting }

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
  ) async -> Bool {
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
    return await withCheckedContinuation { closed.arm($0) }
  }

  /// Runs the shutdown of the host, cancels it at once, and tells whether it closed the
  /// connection of `harness` (``closesTheConnection(after:of:)``).
  ///
  /// A correct shutdown closes each open connection also when it is cancelled. The cancel lets a
  /// shutdown that waits for an open connection return, so the test fails and does not hang.
  ///
  /// - Parameter harness: The harness of the connection.
  /// - Returns: `true` when the agent closed the connection.
  private static func cancelledShutdownClosesTheConnection(of harness: AgentClientHarness) async
    -> Bool
  {
    let agent = harness.agent
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    shutdown.cancel()
    return await closesTheConnection(after: shutdown, of: harness)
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
    // again after the test, with no cancel. That second shutdown does not stop a watch whose stop
    // the cancel cut (card ^y022hpv).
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
    shutdown.cancel()
    let isClosed = await closesTheConnection(after: shutdown, of: harness)
    return HeldPromptEnd(
      stopReason: ScriptedPromptFixture.idleStopReason(in: updates), isClosed: isClosed)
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
