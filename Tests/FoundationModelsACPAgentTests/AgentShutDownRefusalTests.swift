import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// An agent that was shut down refuses each new session with one coded error (card ^m1wzv1c).
///
/// After ``RoutedACPAgent/shutdown()`` the agent stops its rule watches, so a session that it
/// made later would read a stale rule book. The agent refuses `session/new`, `session/resume`,
/// `session/fork` and each registration of a session (a nested session too) with the error
/// ``RequestError/agentShutDown(operation:)``. The flag starts at the first step of the shutdown,
/// so a registration that runs while the shutdown is held is refused too.
///
/// No test has a clock. A test that holds a step waits for the arrival at the hold
/// (``UncancellableHold``).
@Suite(.closesHarnesses) struct AgentShutDownRefusalTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "AgentShutDownRefusalTests"

  /// The `data.code` of the refusal.
  private static let refusalCode = "AGENT_SHUT_DOWN"

  // MARK: - The entry points

  /// A `session/new` after the shutdown gives the coded error.
  @Test
  func aNewSessionAfterTheShutdownGivesTheCodedError() async throws {
    let agent = try await AgentClientHarness.makeInitializedAgent(label: "\(Self.label)-new")
    let folder = makeResolvedDirectory(label: "\(Self.label)-new-repo")
    await agent.shutdown()

    let error = await #expect(throws: RequestError.self) {
      try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
    }

    #expect(Self.code(of: error) == Self.refusalCode)
  }

  /// A `session/resume` after the shutdown gives the coded error, also for a session that the
  /// shutdown closed.
  @Test
  func aResumeAfterTheShutdownGivesTheCodedError() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: "\(Self.label)-resume")
    let agent = fixture.harness.agent
    await agent.shutdown()

    let error = await #expect(throws: RequestError.self) {
      try await fixture.harness.routedConnection.resumeSession(
        ResumeSessionRequest(
          cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    }

    #expect(Self.code(of: error) == Self.refusalCode)
  }

  /// A `session/fork` after the shutdown gives the coded error.
  @Test
  func aForkAfterTheShutdownGivesTheCodedError() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: "\(Self.label)-fork")
    let agent = fixture.harness.agent
    await agent.shutdown()

    let error = await #expect(throws: RequestError.self) {
      try await fixture.harness.routedConnection.forkSession(
        ForkSessionRequest(
          cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    }

    #expect(Self.code(of: error) == Self.refusalCode)
  }

  /// The refusal is of the internal error kind, as the other coded errors of the agent.
  @Test
  func theRefusalIsOfTheInternalErrorKind() async throws {
    let agent = try await AgentClientHarness.makeInitializedAgent(label: "\(Self.label)-kind")
    let folder = makeResolvedDirectory(label: "\(Self.label)-kind-repo")
    await agent.shutdown()

    let error = await #expect(throws: RequestError.self) {
      try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: folder))
    }

    #expect(error?.code == .internalError)
  }

  // MARK: - A registration while the shutdown is held

  /// A nested session that registers while the shutdown is held is refused. The shutdown holds at
  /// the teardown of the first of two root sessions, and the parent of the nested session is the
  /// other root, which does not close yet. Without the flag, only the state of the parent could
  /// refuse the session.
  @Test
  func aNestedSessionThatRegistersDuringAHeldShutdownIsRefused() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: "\(Self.label)-nested")
    let agent = fixture.harness.agent
    let second = try await fixture.harness.routedConnection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: fixture.cwd))
    let held = HeldTeardown()
    await agent.useTeardownGate { sessionId in await held.hold(sessionId) }
    let shutdown = Task { await agent.shutdown() }
    let heldId = try await held.waitForArrival()
    let open = [fixture.sessionId, second.sessionId].first { $0 != heldId }
    let parentId = try #require(open)
    let parentSession = try #require(await agent.sessions[parentId]?.session)
    let nested = SessionSetupNestedTests.makeNestedRouterSession(below: parentSession)

    let error = await #expect(throws: RequestError.self) {
      try await agent.registerNestedSession(nested, parent: parentId)
    }

    // The agent refused the session, so the test that made it closes it.
    await nested.close()
    held.release()
    await shutdown.value
    #expect(Self.code(of: error) == Self.refusalCode)
  }

  /// A `session/new` that passed the check of its entry, and registers while the shutdown runs,
  /// is refused at its registration. The follow of the folder of the session holds it there.
  @Test
  func aNewSessionThatRegistersAfterTheShutdownStartedIsRefused() async throws {
    let fixture = try await ScriptedPromptFixture.make(script: [.endPass], label: "\(Self.label)-root")
    let agent = fixture.harness.agent
    let hold = UncancellableHold()
    await agent.useFollowGate { _ in await hold.wait() }
    let routed = fixture.harness.routedConnection
    let request = AgentClientHarness.makeNewSessionRequest(cwd: fixture.cwd)
    let opening = Task { try await routed.newSession(request) }
    try await hold.waitForArrival()
    await agent.shutdown()
    hold.release()

    let outcome = await opening.result

    guard case .failure(let error) = outcome else {
      Issue.record("The registration after the start of the shutdown was not refused.")
      return
    }
    #expect(Self.code(of: error) == Self.refusalCode)
    #expect(await agent.sessions.isEmpty, "the shutdown closed the session of the fixture, and the refused session is not in the table")
  }

  // MARK: - Helpers

  /// The `data.code` of an error of the agent.
  ///
  /// - Parameter error: The error, or `nil`.
  /// - Returns: The code, or `nil` when the error has none.
  private static func code(of error: (any Error)?) -> String? {
    guard let request = error as? RequestError,
      case .string(let code)? = jsonObject(of: request.data)?[RequestError.codeMember]
    else {
      return nil
    }
    return code
  }
}

/// A hold at the start of the teardown of one session: the first teardown that arrives waits
/// until the test releases it.
private final class HeldTeardown: Sendable {
  /// The session that the hold holds, or `nil` before an arrival.
  private let arrival = WatchedValue<SessionId?>(nil)

  /// The hold.
  private let gate = UncancellableHold()

  /// Holds the first session that arrives. A later session passes.
  ///
  /// - Parameter sessionId: The session that closes.
  func hold(_ sessionId: SessionId) async {
    var isFirst = false
    arrival.update { held in
      isFirst = held == nil
      held = held ?? sessionId
    }
    guard isFirst else {
      return
    }
    await gate.wait()
  }

  /// Waits until a session arrived at the hold.
  ///
  /// - Returns: The session that waits.
  /// - Throws: When the test is cancelled first.
  func waitForArrival() async throws -> SessionId {
    let held = try await arrival.wait(for: "a teardown arrives at the hold") { $0 != nil }
    return try #require(held)
  }

  /// Ends the hold.
  func release() {
    gate.release()
  }
}
