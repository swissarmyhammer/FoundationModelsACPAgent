import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// A disable of an MCP server reaches the sessions that run (card `^fty10wn`, a security defect).
///
/// The agent attaches the connected servers of each session to Multitool's
/// `MCPSessionConnections`, the port of its `MCPServerRegistry`. A disable then disconnects the
/// server in each running session, an enable connects it again, and the close of a session
/// detaches its servers before the server pool shuts down.
@Suite(.closesHarnesses) struct MCPSessionDisconnectTests {
  /// The name of the loopback `mcp-test-server` in the user list.
  private static let serverName = "disconnect_loopback"

  /// The entry of the loopback `mcp-test-server` of the user list.
  ///
  /// - Returns: The entry.
  /// - Throws: When the built `mcp-test-server` product is not found.
  private static func loopbackEntry() throws -> MCPServerEntry {
    MCPServerEntry(
      name: serverName,
      transport: .stdio(
        command: try BuiltProductLocator.mcpTestServerURL().path,
        args: [ServerMode.flagName, ServerMode.loopback.rawValue], env: [:]))
  }

  /// An agent whose user list has the loopback server, and one session that runs.
  private struct Fixture {
    /// The agent and its close.
    let composed: ComposedAgent

    /// The session.
    let sessionId: SessionId

    /// The connections of the loopback server, one for each session that has it.
    var connections: [MCPServerConnection] {
      get async { await composed.agent.mcpConnections.connections(of: MCPSessionDisconnectTests.serverName) }
    }

    /// Makes the agent, adds the server, and opens one session.
    ///
    /// - Parameter label: The label of the folders of the test.
    /// - Throws: Whatever the agent, the registry or the session throws.
    init(label: String) async throws {
      composed = try await composeStubAgent(
        name: "MCPSessionDisconnectTests", label: "MCPSessionDisconnectTests-\(label)")
      _ = try await composed.agent.mcpServerRegistry.add(try MCPSessionDisconnectTests.loopbackEntry())
      _ = try await composed.agent.initialize(AgentClientHarness.makeInitializeRequest())
      sessionId = try await composed.agent.newSession(
        AgentClientHarness.makeNewSessionRequest(
          cwd: makeResolvedDirectory(label: "MCPSessionDisconnectTests-\(label)-cwd"))
      ).sessionId
      // The session starts at once and its server connects in the background. A disable of a
      // server that still connects ends that connect and shuts its process down, so the tests
      // start when the server is connected.
      try await composed.agent.sessions[sessionId]?.surface.waitForMCPServers()
    }
  }

  /// A session that starts attaches its server: the port has one connection of it.
  @Test func aSessionAttachesItsServer() async throws {
    let fixture = try await Fixture(label: "attach")

    let count = await fixture.connections.count
    await fixture.composed.closeOpenSessions()

    #expect(count == 1)
  }

  /// A disable of the server disconnects it in the running session before the call returns.
  @Test func aDisableDisconnectsTheServerInARunningSession() async throws {
    let fixture = try await Fixture(label: "disable")

    _ = try await fixture.composed.agent.mcpServerRegistry.setEnabled(false, named: Self.serverName)

    let states = await fixture.connections.map(\.state)
    await fixture.composed.closeOpenSessions()
    #expect(states == [.disconnected])
  }

  /// An enable after a disable connects the server again in the running session.
  @Test func anEnableConnectsTheServerAgain() async throws {
    let fixture = try await Fixture(label: "enable")
    _ = try await fixture.composed.agent.mcpServerRegistry.setEnabled(false, named: Self.serverName)
    let changes = fixture.composed.agent.mcpConnections.changes()

    _ = try await fixture.composed.agent.mcpServerRegistry.setEnabled(true, named: Self.serverName)

    // A change can come with no connection (the detach of the old one) or with the old state,
    // and the connect can end before the first read. So the wait reads the state first, and it
    // ends only with the end state of the connect: a change follows each step of the connect.
    func hasEnded(_ states: [MCPServerState]) -> Bool {
      states == [.ready] || states.contains(where: { if case .faulted = $0 { true } else { false } })
    }
    var states = await fixture.connections.map(\.state)
    if !hasEnded(states) {
      await TestWait.guarding("the stream loop over name in changes where name == Self.serverName")
      {
        for await name in changes where name == Self.serverName {
          states = await fixture.connections.map(\.state)
          if hasEnded(states) { break }
        }
      }
    }
    await fixture.composed.closeOpenSessions()
    #expect(states == [.ready])
  }

  /// A disable during the first connect, and then an enable, connects the server. The disable ends
  /// the first connect, the server stays attached with the state `disconnected`, and the enable
  /// starts a new process of the server: it answers when its gate opens.
  @Test func anEnableAfterADisableDuringTheFirstConnectConnectsTheServer() async throws {
    let server = try GatedServer()
    let composed = try await composeStubAgent(
      name: "MCPSessionDisconnectTests", label: "MCPSessionDisconnectTests-first-connect")
    _ = try await composed.agent.mcpServerRegistry.add(server.registryEntry)
    _ = try await composed.agent.initialize(AgentClientHarness.makeInitializeRequest())
    let sessionId = try await composed.agent.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "MCPSessionDisconnectTests-first-connect-cwd"))
    ).sessionId
    let firstGate = try await server.waitUntilItWaits()
    let surface = try #require(await composed.agent.sessions[sessionId]?.surface)

    _ = try await composed.agent.mcpServerRegistry.setEnabled(false, named: server.name)
    try await surface.waitForMCPServers()
    let afterTheDisable = await composed.agent.mcpConnections.connections(of: server.name).map(\.state)
    let changes = composed.agent.mcpConnections.changes()
    _ = try await composed.agent.mcpServerRegistry.setEnabled(true, named: server.name)
    // The new process waits at the same gate. The end of the first process closed its reader.
    let secondGate = try await server.waitUntilItWaits()
    try secondGate.write(contentsOf: Data("go\n".utf8))
    withExtendedLifetime(firstGate) {}

    func hasEnded(_ states: [MCPServerState]) -> Bool {
      states == [.ready] || states.contains(where: { if case .faulted = $0 { true } else { false } })
    }
    var states = await composed.agent.mcpConnections.connections(of: server.name).map(\.state)
    if !hasEnded(states) {
      await TestWait.guarding("the stream loop over name in changes where name == server.name") {
        for await name in changes where name == server.name {
          states = await composed.agent.mcpConnections.connections(of: server.name).map(\.state)
          if hasEnded(states) { break }
        }
      }
    }
    await composed.closeOpenSessions()
    #expect(afterTheDisable == [.disconnected])
    #expect(states == [.ready])
  }

  /// The close of a session detaches its servers: the port has no connection of the server.
  @Test func aCloseDetachesTheSession() async throws {
    let fixture = try await Fixture(label: "close")

    _ = try await fixture.composed.agent.closeSession(CloseSessionRequest(sessionId: fixture.sessionId))

    let count = await fixture.connections.count
    await fixture.composed.closeOpenSessions()
    #expect(count == 0)
  }
}
