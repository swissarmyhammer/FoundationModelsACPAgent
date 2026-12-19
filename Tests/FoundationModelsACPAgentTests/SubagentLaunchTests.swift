import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The one start of a sub-agent (Router card ^zq9dm8z, Agents card ^ef3k6pe).
///
/// The session directory gives each start that a session asks for (a `sessions.sendMessage` to an
/// agent address, a `sessions start`) to `launchSubagent(for:)`. The agent starts the child
/// through the same code as `start agent` of the `agents` tool: a run of the runner of the caller,
/// with the caller as its caller. So the caller has work until the child ends, by any route.
@Suite(.closesHarnesses) struct SubagentLaunchTests {
  /// Opens a root session in a folder that holds the slow agent of ``AgentsToolTests``.
  ///
  /// - Parameters:
  ///   - label: The label of the fixture.
  ///   - hold: The hold that keeps the run of the slow agent open.
  /// - Returns: The fixture and the id of its root session.
  /// - Throws: Whatever the fixture throws.
  private static func rootSession(
    label: String, hold: ScriptedHold
  ) async throws -> (fixture: ScriptedPromptFixture, root: ULID) {
    let cwd = makeResolvedDirectory(label: "SubagentLaunchTests-\(label)-repo")
    try AgentsToolTests.writeAgent(named: AgentsToolTests.slowAgent, in: cwd)
    let fixture = try await ScriptedPromptFixture.make(
      script: AgentsToolTests.startAgentScript(hold: hold), label: "SubagentLaunchTests-\(label)",
      workingDirectory: cwd)
    let root = try #require(ULID(ulidString: fixture.sessionId.rawValue))
    return (fixture, root)
  }

  /// The start request of a send from `caller` to the slow agent.
  ///
  /// - Parameters:
  ///   - caller: The session that sends.
  ///   - call: The call of the request.
  /// - Returns: The request.
  private static func request(from caller: ULID, call: SubagentStartRequest.Call) -> SubagentStartRequest {
    SubagentStartRequest(
      start: SessionStartRequest(
        agent: .named(AgentsToolTests.slowAgent), firstMessage: AgentsToolTests.slowRunPrompt,
        parent: .session(caller), origin: .message),
      caller: caller, call: call)
  }

  /// A root session starts a sub-agent through the launcher: the child is a run of the runner of
  /// the root, with the root as its caller, as for `start agent`. Its session is the session that
  /// the launcher gives back.
  @Test func aRootSessionStartsASubagentAsARunOfItsRunner() async throws {
    let hold = ScriptedHold()
    let (fixture, root) = try await Self.rootSession(label: "root", hold: hold)
    let entry = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    let runner = try #require(entry.surface.agents?.runner)
    let launcher = AgentSessionLauncher(agent: fixture.harness.agent)

    let child = try await launcher.launchSubagent(
      for: Self.request(from: root, call: .toolCall(ModelRun.context(of: root))))

    let runs = await runner.runs
    #expect(runs.contains { $0.id == child.id && $0.parent == .session(root) })
    hold.release()
    await fixture.close()
  }

  /// A start that comes from no tool call is refused: a sub-agent is the child of one call.
  @Test func aStartOutsideAToolCallIsRefused() async throws {
    let hold = ScriptedHold()
    let (fixture, root) = try await Self.rootSession(label: "outside", hold: hold)
    let launcher = AgentSessionLauncher(agent: fixture.harness.agent)

    await #expect(throws: SubagentLaunchError.outsideToolCall(caller: root)) {
      _ = try await launcher.launchSubagent(for: Self.request(from: root, call: .outsideToolCall))
    }
    hold.release()
    await fixture.close()
  }

  /// A start for a session that is not live in this agent is refused.
  @Test func aStartForAnUnknownCallerIsRefused() async throws {
    let hold = ScriptedHold()
    let (fixture, _) = try await Self.rootSession(label: "unknown", hold: hold)
    let launcher = AgentSessionLauncher(agent: fixture.harness.agent)
    let stranger = ULID()

    await #expect(throws: SubagentLaunchError.unknownCaller(stranger)) {
      _ = try await launcher.launchSubagent(
        for: Self.request(from: stranger, call: .toolCall(ModelRun.context(of: stranger))))
    }
    hold.release()
    await fixture.close()
  }

  /// A start with no agent id is refused: a sub-agent is always one agent of the catalog.
  @Test func aStartWithNoAgentIsRefused() async throws {
    let hold = ScriptedHold()
    let (fixture, root) = try await Self.rootSession(label: "no-agent", hold: hold)
    let launcher = AgentSessionLauncher(agent: fixture.harness.agent)
    let request = SubagentStartRequest(
      start: SessionStartRequest(firstMessage: "hello", parent: .session(root), origin: .tool),
      caller: root, call: .toolCall(ModelRun.context(of: root)))

    await #expect(throws: SubagentLaunchError.noAgent(caller: root)) {
      _ = try await launcher.launchSubagent(for: request)
    }
    hold.release()
    await fixture.close()
  }
}
