import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The end of a child whose root session is slow. The root session handles the `send caller`
/// message of the child, and this gives the outgoing view and its link to the child stream. The
/// child must not send its last state before these views.
///
/// The test holds the root session with a gate: the projector of the root session waits in the
/// write of one frame. The gate opens only after the run of the child ended and the end of its
/// session started (task ^wywc9qn).
@Suite(.closesHarnesses) struct SubagentHeldRootTests {
  /// The text of the update that holds the root session. Only the frame of this update waits.
  private static let heldText = "ROOT-UPDATE-THAT-THE-WIRE-HOLDS"

  /// One step of the child stream that the order rule is about.
  enum ChildStep: Equatable {
    /// An outgoing view with this text.
    case outgoing(String)

    /// The patch that names this incoming view in the outgoing view.
    case link(MessageId)

    /// The last state of the child.
    case lastState

    /// Makes the step of an update.
    ///
    /// - Parameter update: An update of the child stream.
    /// - Returns: The step, or `nil` for an update that the rule is not about.
    init?(_ update: SessionUpdate) {
      if SubagentMessageWireTests.isLastState(update) {
        self = .lastState
      } else if let text = update.sessionMessagePayload?.firstText {
        self = .outgoing(text)
      } else if case .value(let incoming) = update.sessionMessagePayload?.recipientMessageId {
        self = .link(incoming)
      } else {
        return nil
      }
    }
  }

  /// A root session whose projector waits at the gate, and its child that reached its end.
  private struct HeldRoot {
    /// The open fixture.
    let fixture: ScriptedPromptFixture

    /// The gate that holds the projector of the root session.
    let gate: FrameHoldingTransport

    /// The prompt of the root session.
    let prompt: Task<PromptResponse, any Error>

    /// The id of the child.
    let child: SessionId

    /// The steps of the child stream on the wire now, in wire order.
    var childSteps: [ChildStep] {
      get async {
        SubagentHeldRootTests.childSteps(of: child, in: await fixture.collector.updates)
      }
    }

    /// The steps that the child stream must have: each view, and then the last state.
    var expectedSteps: [ChildStep] {
      get async throws {
        try SubagentHeldRootTests.expectedSteps(
          on: fixture.sessionId, in: await fixture.collector.updates)
      }
    }
  }

  /// The steps of the child stream, in wire order.
  ///
  /// - Parameters:
  ///   - child: The child.
  ///   - updates: The updates on the wire.
  /// - Returns: The steps.
  static func childSteps(of child: SessionId, in updates: [UpdateSessionNotification])
    -> [ChildStep]
  {
    updates.filter { $0.sessionId == child }.compactMap { ChildStep($0.update) }
  }

  /// The steps that the stream of a messenger child must have: each view, and then the last state.
  ///
  /// - Parameters:
  ///   - root: The root session, which has the incoming view of the message.
  ///   - updates: The updates on the wire.
  /// - Returns: The steps.
  /// - Throws: The failure of the requirement that the root session has the incoming view.
  static func expectedSteps(on root: SessionId, in updates: [UpdateSessionNotification]) throws
    -> [ChildStep]
  {
    let incoming = try #require(
      updates.filter { $0.sessionId == root }.compactMap(\.update.sessionMessagePayload)
        .first { $0.firstText == SubagentMessageWireTests.message })
    return [
      .outgoing(SubagentMessageWireTests.message), .link(incoming.messageId),
      .outgoing(SubagentMessageWireTests.finalText), .lastState,
    ]
  }

  /// Starts a root session and its child, holds the projector of the root session at the gate, and
  /// then lets the child send its message and end. The call returns when the run of the child
  /// ended with success and the end of its session started.
  ///
  /// - Returns: The held root session.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func holdRootUntilTheChildEnds() async throws -> HeldRoot {
    let childHold = ScriptedHold()
    let wire = HarnessWire.makeInMemory()
    let gate = FrameHoldingTransport(
      wrapping: wire.agentEnd, holdingFirstFrameContaining: heldText)
    let (fixture, prompt) = try await SubagentMessageWireTests.openMessengerChild(
      holdingOn: childHold, wire: wire.replacingAgentEnd(with: gate))
    let root = fixture.sessionId
    do {
      let updates = try await fixture.collector.wait(for: "the child is announced") {
        AnnouncedChild.first(in: $0, on: root) != nil
      }
      let child = try #require(AnnouncedChild.first(in: updates, on: root))
      let entry = try #require(await fixture.harness.agent.sessions[root])
      let runId = try #require(ULID(ulidString: child.rawValue))
      let run = try #require(await entry.surface.agents?.runner.run(id: runId))
      let outputs = await entry.session.streamSessionEvents()
      Task {
        await entry.projector.commandSink(
          .agentMessageChunk(
            ContentChunk(
              content: .text(TextContent(text: heldText)),
              messageId: ACPEventTranslator.makeMessageId())))
      }
      await gate.waitUntilHolding()
      childHold.release()
      try #require(try await run.result() == SubagentMessageWireTests.finalText)
      try await waitUntilTheEndStarted(of: child, in: fixture, rootOutputs: outputs)
      return HeldRoot(fixture: fixture, gate: gate, prompt: prompt, child: child)
    } catch {
      childHold.release()
      gate.release()
      throw error
    }
  }

  /// Waits until the end of the child session started. One of two events shows this. The agent
  /// asks the root session to handle its outputs, and the Router session of the root answers with
  /// `signalDone`. Or the last state of the child is on the wire, which is the defect.
  ///
  /// - Parameters:
  ///   - child: The child.
  ///   - fixture: The open fixture.
  ///   - rootOutputs: The outputs of the Router session of the root, from before the end of the
  ///     run of the child.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  private static func waitUntilTheEndStarted(
    of child: SessionId, in fixture: ScriptedPromptFixture,
    rootOutputs: AsyncStream<SessionOutput>
  ) async throws {
    let started = WatchedValue(false)
    let signal = Task {
      await TestWait.guarding("the stream loop over output in rootOutputs") {
        for await output in rootOutputs {
          if case .signalDone = output.event {
            started.update { $0 = true }
          }
        }
      }
    }
    let lastState = Task {
      _ = try await fixture.collector.wait(for: "the last state of the child") { updates in
        updates.contains {
          $0.sessionId == child && SubagentMessageWireTests.isLastState($0.update)
        }
      }
      started.update { $0 = true }
    }
    defer {
      signal.cancel()
      lastState.cancel()
    }
    _ = try await started.wait(for: "the end of the child session") { $0 }
  }

  @Test("the views of a message to a slow root session come before the last state of the child")
  func theViewsComeBeforeTheLastStateOfTheChild() async throws {
    let held = try await Self.holdRootUntilTheChildEnds()

    held.gate.release()
    try await ChildSessionProjectionTests.waitForTheFinalAgentsCall(
      in: held.fixture.collector, of: held.fixture.sessionId)

    let steps = await held.childSteps
    let expected = try await held.expectedSteps
    #expect(steps == expected)
    _ = try await held.prompt.value
    await held.fixture.close()
  }

  /// The session that a client cancels while the end of the child waits.
  enum CancelTarget: CaseIterable {
    /// The root session.
    case root

    /// The child.
    case child
  }

  @Test(
    "a cancel while the end of the child waits for the root session ends both",
    arguments: CancelTarget.allCases)
  func aCancelDuringTheWaitEndsBoth(target: CancelTarget) async throws {
    let held = try await Self.holdRootUntilTheChildEnds()
    let root = held.fixture.sessionId

    try await held.fixture.harness.connection.sessionCancel(
      CancelSessionNotification(sessionId: target == .root ? root : held.child))
    held.gate.release()
    try await ChildSessionProjectionTests.waitForTheFinalAgentsCall(
      in: held.fixture.collector, of: root)

    let steps = await held.childSteps
    let expected = try await held.expectedSteps
    #expect(steps == expected)
    _ = try await held.prompt.value
    await held.fixture.close()
  }

  @Test("a close of the root session while the end of the child waits for it ends both")
  func aCloseDuringTheWaitEndsBoth() async throws {
    let held = try await Self.holdRootUntilTheChildEnds()
    let root = held.fixture.sessionId
    let agent = held.fixture.harness.agent

    let close = Task {
      try await held.fixture.harness.connection.closeSession(CloseSessionRequest(sessionId: root))
    }
    held.gate.release()
    _ = try await close.value

    let steps = await held.childSteps
    let expected = try await held.expectedSteps
    #expect(steps == expected)
    #expect(await agent.sessions[held.child] == nil)
    #expect(await agent.isClosedInStore(root))
    _ = try await held.prompt.value
    await held.fixture.close()
  }
}
