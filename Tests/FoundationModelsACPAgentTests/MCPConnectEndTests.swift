import Darwin
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// What ends the connect of an MCP server: the answer of the server, also a late one, and the
/// cancel of the caller.
///
/// No connect of this suite has a time limit, so each test waits for an event. The server is a
/// shell that waits for a line in a named pipe before it starts the `mcp-test-server` executable
/// (``GatedServer``). So the test knows that the server runs, and decides when it can answer.
@Suite(.closesHarnesses) struct MCPConnectEndTests {
  // MARK: - The server with a gate

  /// A stdio MCP server that does not answer before the test opens its gate.
  private struct GatedServer {
    /// The name of the server.
    let name: String

    /// The script of the server. Its arguments are the pipe and the executable.
    private static let script = #"read line < "$1"; exec "$2" "$3" "$4""#

    /// The pipe that the shell reads.
    private let pipe: URL

    /// The server, as the client gives it in `session/new`.
    let clientServer: FoundationModelsACP.MCPServer

    /// Makes the pipe and the server.
    ///
    /// - Parameter name: The name of the server.
    /// - Throws: When the pipe cannot be made, or when the executable is not there.
    init(name: String = "gated") throws {
      self.name = name
      pipe = makeResolvedDirectory(label: "MCPConnectEndTests-gate").appendingPathComponent("gate")
      try BlockingFIFO.makePipe(at: pipe)
      clientServer = .stdio(
        MCPServerStdio(
          command: AbsolutePath(rawValue: "/bin/sh"), name: name,
          args: [
            "-c", Self.script, "sh", pipe.path, try BuiltProductLocator.mcpTestServerURL().path,
            ServerMode.flagName, ServerMode.echo.rawValue,
          ]))
    }

    /// Waits until the process of the server runs and waits at its gate.
    ///
    /// - Returns: The gate.
    /// - Throws: When the process does not come.
    func waitUntilItWaits() async throws -> FileHandle {
      try await BlockingFIFO.openWriteEnd(at: pipe)
    }
  }

  /// Opens a gate.
  ///
  /// - Parameter gate: The gate.
  /// - Throws: `EPIPE` when the process of the server is gone.
  private static func open(_ gate: FileHandle) throws {
    try gate.write(contentsOf: Data("go\n".utf8))
  }

  /// Connects client servers with no time limit.
  ///
  /// - Parameter servers: The servers.
  /// - Returns: The connected composition.
  private static func connect(
    _ servers: [FoundationModelsACP.MCPServer]
  ) async -> MCPComposition.ConnectedServers {
    await MCPComposition.connectServers(
      mode: .open, section: .enabled(servers: []), clientServers: servers, timeLimit: nil)
  }

  // MARK: - The composition

  /// A server that answers late is connected.
  @Test func aServerThatAnswersLateIsConnected() async throws {
    let server = try GatedServer()
    async let composition = Self.connect([server.clientServer])

    try Self.open(try await server.waitUntilItWaits())
    let connected = await composition
    await MCPComposition.shutDown(servers: connected.servers, processes: connected.processes)

    #expect(
      connected.outcomes == [
        MCPComposition.ServerOutcome(
          name: server.name, transport: .stdio, origin: .client, result: .connected)
      ])
  }

  /// A cancel of the caller ends the connect of a stdio server that does not answer. The process
  /// of the server is gone then, and the next server does not start.
  @Test func aCancelEndsTheConnectOfAStdioServerThatDoesNotAnswer() async throws {
    let server = try GatedServer()
    let next = try GatedServer(name: "next")
    let composition = Task { await Self.connect([server.clientServer, next.clientServer]) }

    let gate = try await server.waitUntilItWaits()
    composition.cancel()
    let connected = await composition.value

    #expect(connected.servers.isEmpty)
    #expect(connected.processes.isEmpty)
    #expect(
      connected.outcomes == [
        MCPComposition.ServerOutcome(
          name: server.name, transport: .stdio, origin: .client,
          result: .failed(reason: .connectCancelled))
      ])
    #expect(throws: (any Error).self) { try Self.open(gate) }
  }

  /// A cancel of the caller ends the connect of an http server that takes the request and does
  /// not answer.
  @Test func aCancelEndsTheConnectOfAnHTTPServerThatDoesNotAnswer() async throws {
    let listener = try SilentListener()
    let server = FoundationModelsACP.MCPServer.http(
      MCPServerHTTP(name: "silent", url: "http://127.0.0.1:\(listener.port)/mcp"))
    let composition = Task { await Self.connect([server]) }

    try await listener.waitForAConnection()
    composition.cancel()
    let connected = await composition.value

    #expect(connected.outcomes.map(\.result) == [.failed(reason: .connectCancelled)])
  }

  // MARK: - The session

  /// A fixture whose agent has no time limit for a connect, and a `session/new` request with a
  /// server that waits at its gate.
  private struct WaitingRequest {
    /// The fixture, with one open session.
    let fixture: ScriptedPromptFixture

    /// The `session/new` request that waits for the server.
    let request: Task<NewSessionResponse, any Error>

    /// The gate of the server.
    let gate: FileHandle

    /// Sends the request, and waits until its server runs.
    ///
    /// - Parameter label: The directory label.
    /// - Throws: Whatever the fixture or the wait throws.
    init(label: String) async throws {
      let server = try GatedServer()
      let fixture = try await ScriptedPromptFixture.make(
        script: [.endPass], label: "MCPConnectEndTests-\(label)")
      self.fixture = fixture
      await fixture.harness.agent.useMCPConnectTimeLimit(nil)
      var new = AgentClientHarness.makeNewSessionRequest(cwd: fixture.cwd)
      new.mcpServers = [server.clientServer]
      request = Task { [new] in try await fixture.harness.connection.newSession(new) }
      gate = try await server.waitUntilItWaits()
    }
  }

  /// A `session/new` waits for a server that answers late, and the session then opens.
  @Test func aSessionWaitsForAServerThatAnswersLate() async throws {
    let waiting = try await WaitingRequest(label: "late")

    try Self.open(waiting.gate)
    let response = try await waiting.request.value

    #expect(await waiting.fixture.harness.agent.sessions[response.sessionId] != nil)
  }

  /// A cancel of `session/new` ends the request, stops the process of the server, and opens no
  /// session. The next `session/new` on the same connection is successful.
  @Test func aCancelOfSessionNewEndsItAndStopsTheServer() async throws {
    let waiting = try await WaitingRequest(label: "cancel")
    let agent = waiting.fixture.harness.agent

    waiting.request.cancel()
    await #expect(throws: (any Error).self) { try await waiting.request.value }
    let next = try await waiting.fixture.harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: waiting.fixture.cwd))
    // The teardown of the connection waits for the end of each request.
    await ConnectionCloseTests.dropClientEnd(of: waiting.fixture.harness)
    await agent.waitForConnectionTeardown()

    #expect(throws: (any Error).self) { try Self.open(waiting.gate) }
    #expect(await Set(agent.sessions.keys) == [waiting.fixture.sessionId, next.sessionId])
    await agent.closeOpenSessions()
  }

  /// The close of the connection ends a `session/new` that waits for a server, and stops the
  /// process of the server. So the server does not hold the end of the connection.
  @Test func theCloseOfTheConnectionEndsSessionNewAndStopsTheServer() async throws {
    let waiting = try await WaitingRequest(label: "close")
    let agent = waiting.fixture.harness.agent

    await ConnectionCloseTests.dropClientEnd(of: waiting.fixture.harness)
    await agent.waitForConnectionTeardown()

    #expect(throws: (any Error).self) { try Self.open(waiting.gate) }
    #expect(await Set(agent.sessions.keys) == [waiting.fixture.sessionId])
    await agent.closeOpenSessions()
  }
}

/// A TCP port of the loopback interface that takes a connection and never answers.
private final class SilentListener: Sendable {
  /// The number of connections that wait in the kernel.
  private static let backlog: Int32 = 1

  /// The descriptor of the port.
  private let descriptor: Int32

  /// The number of the port.
  let port: UInt16

  /// Opens a free port.
  ///
  /// - Throws: When the port does not open.
  init() throws {
    descriptor = socket(AF_INET, SOCK_STREAM, 0)
    try #require(descriptor >= 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let descriptor = descriptor
    let isOpen = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
        bind(descriptor, generic, length) == 0 && listen(descriptor, Self.backlog) == 0
          && getsockname(descriptor, generic, &length) == 0
      }
    }
    port = UInt16(bigEndian: address.sin_port)
    try #require(isOpen)
  }

  /// Closes the port.
  deinit {
    close(descriptor)
  }

  /// Waits until a client connected. The wait blocks a thread, so it runs on a thread of its own.
  ///
  /// - Throws: When the wait fails.
  func waitForAConnection() async throws {
    let count = await withCheckedContinuation { (continuation: CheckedContinuation<Int32, Never>) in
      Thread { [self] in
        var request = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
        // A negative time is no limit.
        continuation.resume(returning: poll(&request, 1, -1))
      }.start()
    }
    try #require(count == 1)
  }
}
