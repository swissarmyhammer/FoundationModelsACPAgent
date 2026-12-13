import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsKanban
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// A teardown that runs is joined, and not skipped (card ^fx2rjdq).
///
/// `shutdown()` skipped each session that was closed already, and a session marks itself closed
/// early in its teardown. So a shutdown that ran while a `session/close` was still ending the
/// surface of its session could return while the MCP servers and the watches of that surface
/// still ran. A teardown of a session that runs now is joined: the second caller waits for its
/// end. A table entry is in the table until its teardown ended (card ^1xa46ze), so a session
/// that the table holds is either open or in its teardown.
///
/// No test has a clock. The mount of a tool factory holds the end of the surface of a session at
/// a gate (``UncancellableHold``), and a test gate tells when the second caller joined
/// (``RoutedACPAgent/useTeardownJoinGate(_:)``). A test waits for the first of two events: the
/// join, or the end of the call that should have joined, so a product that does not join fails
/// the test and does not hang it.
@Suite(.closesHarnesses) struct SessionTeardownJoinTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "SessionTeardownJoinTests"

  // MARK: - The shutdown

  /// A shutdown that runs while a `session/close` ends the surface of its session waits for that
  /// end.
  @Test
  func aShutdownJoinsTheCloseThatEndsTheSurface() async throws {
    let held = try await HeldSurfaceClose.start(label: "\(Self.label)-shutdown")
    defer { held.hold.release() }
    let agent = held.fixture.harness.agent
    let first = OneShot()
    await agent.useTeardownJoinGate { _ in first.fire(true) }
    let shutdown = Task {
      await agent.shutdown()
      first.fire(false)
    }

    let joined = try await first.wait(for: "the teardown join gate or the end of the call")

    held.hold.release()
    _ = try await held.closing.value
    await shutdown.value
    #expect(joined, "the shutdown returned before the close ended the surface")
  }

  // MARK: - The second close

  /// A second `session/close` of a session in its teardown waits for the end of that teardown, and
  /// the surface ends one time.
  @Test
  func aSecondCloseJoinsTheCloseThatRuns() async throws {
    let held = try await HeldSurfaceClose.start(label: "\(Self.label)-second")
    defer { held.hold.release() }
    let routed = held.fixture.harness.routedConnection
    let sessionId = held.fixture.sessionId
    let first = OneShot()
    await held.fixture.harness.agent.useTeardownJoinGate { _ in first.fire(true) }
    let second = Task {
      _ = try await routed.closeSession(CloseSessionRequest(sessionId: sessionId))
      first.fire(false)
    }

    let joined = try await first.wait(for: "the teardown join gate or the end of the call")

    held.hold.release()
    _ = try await held.closing.value
    try await second.value
    #expect(joined, "the second close answered before the first close ended")
    #expect(held.surfaceEnds.value == 1)
  }
}

/// A session whose `session/close` waits at the end of its surface: the close of a mount of a tool
/// factory holds at a gate.
private struct HeldSurfaceClose {
  /// The wired agent with its one session.
  let fixture: ScriptedPromptFixture

  /// The gate that holds the close of the mount.
  let hold: UncancellableHold

  /// The number of closes of the mount.
  let surfaceEnds: WatchedValue<Int>

  /// The `session/close` that waits at the gate.
  let closing: Task<CloseSessionResponse, any Error>

  /// Opens the session, starts its close, and waits until the close arrives at the gate.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The held close.
  /// - Throws: What the fixture or the wait throws.
  static func start(label: String) async throws -> HeldSurfaceClose {
    let hold = UncancellableHold()
    let surfaceEnds = WatchedValue(0)
    let kanban = try KanbanOperationTool.sessionToolFactory
    let factory = SessionToolFactory(schemaOnlyGroup: kanban.schemaOnlyGroup) { context in
      try await kanban.make(context).map { mount in
        SessionOperationMount(noun: mount.noun, tool: mount.tool) {
          await mount.close?()
          surfaceEnds.update { $0 += 1 }
          await hold.wait()
        }
      }
    }
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: label, sessionToolFactories: [factory])
    let routed = fixture.harness.routedConnection
    let sessionId = fixture.sessionId
    let closing = Task { try await routed.closeSession(CloseSessionRequest(sessionId: sessionId)) }
    try await hold.waitForArrival()
    return HeldSurfaceClose(
      fixture: fixture, hold: hold, surfaceEnds: surfaceEnds, closing: closing)
  }
}
