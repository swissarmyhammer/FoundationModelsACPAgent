import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The shutdown of the host always ends (card ^b4zf9hh).
///
/// A host quits with ``RoutedACPAgent/shutdownAfterConnectionTeardown()``. Before, the shutdown
/// waited for the value of the teardown task of each bound connection. That wait had no end when
/// the host did not close its connection, and it did not end when its task was cancelled. A quit of
/// the app or a close of its window then waited for ever.
///
/// Each test here ends with no clock and no time limit, also when the product is wrong. A test of a
/// wait runs the wait on one serial queue (``returnsAtTheCancel(of:)``). A test of the shutdown
/// cancels the shutdown: a correct shutdown closes each open connection also when it is cancelled,
/// so the cancel changes no expectation of a correct shutdown. The cancel lets a wrong shutdown
/// return, and the test then fails and does not hang.
///
/// A cancelled shutdown can leave one folder watch, and a second shutdown does not remove it. The
/// trait of the suite records that leak. The fix is a stop of a watch that completes when its caller
/// is cancelled (lane W, card ^y022hpv). Until that fix, the held-prompt tests, which cancel the
/// shutdown while it closes the session, record the leak.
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

  /// A shutdown closes the agent side of a connection that the host did not close.
  @Test
  func aShutdownClosesTheConnectionThatTheHostDidNotClose() async throws {
    let harness = try await AgentClientHarness.make()

    await Self.shutDown(harness.agent)

    #expect(await Self.isAgentSideClosed(harness))
  }

  /// The teardown that the shutdown started ends: the row of the connection is gone.
  @Test
  func theTeardownThatTheShutdownStartedEnds() async throws {
    let harness = try await AgentClientHarness.make()
    await Self.shutDown(harness.agent)
    // An open agent side has no teardown that ends. The check stops the test before that wait.
    try #require(await Self.isAgentSideClosed(harness))

    await harness.agent.waitForTeardown(of: harness.routedConnection.id)

    #expect(harness.agent.connections.path(of: harness.routedConnection.id) == nil)
  }

  // MARK: - A prompt that does not end

  /// A shutdown during a prompt whose pass holds ends that prompt as interrupted.
  @Test
  func aShutdownDuringAHeldPromptEndsThePromptAsInterrupted() async throws {
    let held = try await Self.startHeldPrompt(named: "interrupted")
    defer { held.hold.release() }

    let stopReason = try await Self.shutDownAndReadTheStopReason(of: held.fixture)

    #expect(stopReason == .unknown(PromptExecution.interruptedStopReasonValue))
  }

  /// A shutdown during a prompt whose pass holds closes the connection of that prompt.
  @Test
  func aShutdownDuringAHeldPromptClosesTheConnection() async throws {
    let held = try await Self.startHeldPrompt(named: "closed")
    defer { held.hold.release() }

    _ = try await Self.shutDownAndReadTheStopReason(of: held.fixture)

    #expect(await Self.isAgentSideClosed(held.fixture.harness))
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

  /// Runs the shutdown of the host, cancels it, and waits until it returned.
  ///
  /// A correct shutdown closes each open connection also when it is cancelled. The cancel lets a
  /// shutdown that waits for an open connection return, so the test fails and does not hang.
  ///
  /// - Parameter agent: The agent to shut down.
  private static func shutDown(_ agent: RoutedACPAgent) async {
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    shutdown.cancel()
    await shutdown.value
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
  /// cancels the shutdown and waits until it returned.
  ///
  /// The shutdown ends the prompt before it closes a connection, so the `idle` reaches the client.
  /// The cancel comes while the shutdown closes the session, as a cancelled close of a window.
  ///
  /// - Parameter fixture: The wired agent with the held prompt.
  /// - Returns: The stop reason of the `idle`.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled before the `idle`.
  private static func shutDownAndReadTheStopReason(of fixture: ScriptedPromptFixture) async throws
    -> StopReason?
  {
    let agent = fixture.harness.agent
    let shutdown = Task { await agent.shutdownAfterConnectionTeardown() }
    defer { shutdown.cancel() }
    let updates = try await fixture.collector.wait(for: "the idle of the prompt") { updates in
      ScriptedPromptFixture.idleStopReason(in: updates) != nil
    }
    shutdown.cancel()
    await shutdown.value
    return ScriptedPromptFixture.idleStopReason(in: updates)
  }
}
