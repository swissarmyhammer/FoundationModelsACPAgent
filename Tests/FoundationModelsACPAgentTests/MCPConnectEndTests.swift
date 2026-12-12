import Darwin
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// What ends the connect of an MCP server: the answer of the server, also a late one, and the
/// cancel of the caller. The servers connect at the same time in the background, a session starts
/// at once, and the first prompt waits for the servers.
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

    /// The script of a server that exits at its gate and never starts the executable.
    private static let exitingScript = #"read line < "$1"; exit 0"#

    /// The pipe that the shell reads.
    private let pipe: URL

    /// The server, as the client gives it in `session/new`.
    let clientServer: FoundationModelsACP.MCPServer

    /// Makes the pipe and the server.
    ///
    /// - Parameters:
    ///   - name: The name of the server.
    ///   - exitsAtTheGate: Whether the process ends at the open of its gate, before it answers.
    /// - Throws: When the pipe cannot be made, or when the executable is not there.
    init(name: String = "gated", exitsAtTheGate: Bool = false) throws {
      self.name = name
      pipe = makeResolvedDirectory(label: "MCPConnectEndTests-gate").appendingPathComponent("gate")
      try BlockingFIFO.makePipe(at: pipe)
      clientServer = .stdio(
        MCPServerStdio(
          command: AbsolutePath(rawValue: "/bin/sh"), name: name,
          args: [
            "-c", exitsAtTheGate ? Self.exitingScript : Self.script, "sh", pipe.path, try BuiltProductLocator.mcpTestServerURL().path,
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

  /// Connects client servers with no time limit, and waits for the end of each connect.
  ///
  /// - Parameter servers: The servers.
  /// - Returns: The connected composition.
  private static func connect(
    _ servers: [FoundationModelsACP.MCPServer]
  ) async -> MCPComposition.ConnectedServers {
    await MCPComposition.connectServers(
      mode: .open, section: .enabled(servers: []), clientServers: servers)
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

  /// The servers connect at the same time: a server that does not answer does not hold the server
  /// after it. The server that answers is connected while the first still connects.
  @Test func aServerThatDoesNotAnswerDoesNotHoldTheServerAfterIt() async throws {
    let slow = try GatedServer(name: "slow")
    let fast = try GatedServer(name: "fast")
    let connect = MCPBackgroundConnect(
      roster: MCPComposition.composeRoster(
        mode: .open, section: .enabled(servers: []),
        clientServers: [slow.clientServer, fast.clientServer]),
      mode: .open, userPresence: .interactive, httpConfiguration: { $0 })
    connect.start { _, _ in }
    let slowGate = try await slow.waitUntilItWaits()
    let fastGate = try await fast.waitUntilItWaits()

    try Self.open(fastGate)
    for await outcome in connect.updates(includingCurrent: false) where outcome.name == fast.name {
      break
    }
    let whileSlowWaits = connect.outcomes.map(\.result)
    try Self.open(slowGate)
    try await connect.waitUntilSettled()
    let settled = connect.outcomes.map(\.result)
    await connect.stop()
    await MCPComposition.shutDown(
      servers: connect.connected.servers, processes: connect.connected.processes)

    #expect(whileSlowWaits == [.connecting, .connected])
    #expect(settled == [.connected, .connected])
  }

  /// Two stdio servers spawn at the same time. The first one exits before it answers, and its
  /// connect ends with a failure: its stream ends, although the second process is alive. The
  /// second server is still connected after its answer. This holds Multitool 6cf2da79, which marks
  /// the child ends of the pipes close-on-exec, so a sibling does not keep the stream open.
  @Test func aServerThatExitsEndsItsStreamWhileASiblingStaysAlive() async throws {
    let exiting = try GatedServer(name: "exiting", exitsAtTheGate: true)
    let alive = try GatedServer(name: "alive")
    let connect = MCPBackgroundConnect(
      roster: MCPComposition.composeRoster(
        mode: .open, section: .enabled(servers: []),
        clientServers: [exiting.clientServer, alive.clientServer]),
      mode: .open, userPresence: .interactive, httpConfiguration: { $0 })
    connect.start { _, _ in }
    let exitingGate = try await exiting.waitUntilItWaits()
    let aliveGate = try await alive.waitUntilItWaits()

    try Self.open(exitingGate)
    for await outcome in connect.updates(includingCurrent: false)
    where outcome.name == exiting.name {
      if case .failed = outcome.result { break }
    }
    let whileTheSiblingWaits = connect.outcomes.map(\.result)
    try Self.open(aliveGate)
    try await connect.waitUntilSettled()
    let settled = connect.outcomes.map(\.result)
    await connect.stop()
    await MCPComposition.shutDown(
      servers: connect.connected.servers, processes: connect.connected.processes)

    #expect(whileTheSiblingWaits.first.map { if case .failed = $0 { true } else { false } } == true)
    #expect(whileTheSiblingWaits.last == .connecting)
    #expect(settled.last == .connected)
  }

  /// A cancel of the caller ends the connect of each stdio server that does not answer. The
  /// process of each server is gone then.
  @Test func aCancelEndsTheConnectOfAStdioServerThatDoesNotAnswer() async throws {
    let server = try GatedServer()
    let next = try GatedServer(name: "next")
    let composition = Task { await Self.connect([server.clientServer, next.clientServer]) }

    let gate = try await server.waitUntilItWaits()
    let nextGate = try await next.waitUntilItWaits()
    composition.cancel()
    let connected = await composition.value

    #expect(connected.servers.isEmpty)
    #expect(connected.processes.isEmpty)
    #expect(
      connected.outcomes == [
        MCPComposition.ServerOutcome(
          name: server.name, transport: .stdio, origin: .client,
          result: .failed(reason: .connectCancelled)),
        MCPComposition.ServerOutcome(
          name: next.name, transport: .stdio, origin: .client,
          result: .failed(reason: .connectCancelled)),
      ])
    #expect(throws: (any Error).self) { try Self.open(gate) }
    #expect(throws: (any Error).self) { try Self.open(nextGate) }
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

  /// A person who turns a server off while it connects ends its connect, and the connect is not
  /// "cancelled by the user": a disconnect replaced it.
  @Test func aDisconnectOfAServerThatConnectsEndsItsConnectAsReplaced() async throws {
    let server = try GatedServer()
    let connect = MCPBackgroundConnect(
      roster: MCPComposition.composeRoster(
        mode: .open, section: .enabled(servers: []), clientServers: [server.clientServer]),
      mode: .open, userPresence: .interactive, httpConfiguration: { $0 })
    connect.start { _, _ in }
    let gate = try await server.waitUntilItWaits()

    await connect.allServers[0].disconnect()
    try await connect.waitUntilSettled()
    await connect.stop()

    #expect(connect.outcomes.map(\.result) == [.failed(reason: .connectReplaced)])
    #expect(throws: (any Error).self) { try Self.open(gate) }
  }

  // MARK: - The session

  /// A fixture with one open session whose server waits at its gate.
  private struct GatedSession {
    /// The fixture.
    let fixture: ScriptedPromptFixture

    /// The gate of the server.
    let gate: FileHandle

    /// Opens the session. `session/new` does not wait for the server.
    ///
    /// - Parameters:
    ///   - label: The directory label.
    ///   - script: The script of the model.
    /// - Throws: Whatever the fixture or the wait throws.
    init(label: String, script: [ScriptedPassStep]) async throws {
      let server = try GatedServer()
      fixture = try await ScriptedPromptFixture.make(
        script: script, label: "MCPConnectEndTests-\(label)", mcpServers: [server.clientServer])
      gate = try await server.waitUntilItWaits()
    }

    /// The outcome results of the servers of the session now.
    func results() async -> [MCPComposition.ServerOutcome.Result] {
      await fixture.harness.agent.sessions[fixture.sessionId]?.surface.mcpServerOutcomes.map(\.result)
        ?? []
    }
  }

  /// A `session/new` does not wait for a server that does not answer: the session is open, and its
  /// server connects. The server is connected after its answer.
  @Test func aSessionStartsAtOnceWhileAServerConnects() async throws {
    let session = try await GatedSession(label: "start", script: [.endPass])

    let whileItConnects = await session.results()
    try Self.open(session.gate)
    let surface = try #require(
      await session.fixture.harness.agent.sessions[session.fixture.sessionId]?.surface)
    try await surface.waitForMCPServers()
    let afterTheAnswer = await session.results()
    await session.fixture.close()

    #expect(whileItConnects == [.connecting])
    #expect(afterTheAnswer == [.connected])
  }

  /// The first prompt waits for a server that answers late, and the tool of the server is in the
  /// registry of the prompt.
  @Test func theFirstPromptWaitsForAServerThatAnswersLate() async throws {
    // The code builds the text from two parts, so the word of the answer is not in the code.
    let code = "return await tools.gated.\(ScriptedServer.echoToolName)({ "
      + "\(ScriptedServer.echoTextArgument): \"pi\" + \"ng\" });"
    let session = try await GatedSession(
      label: "prompt", script: try ScriptedPromptFixture.makeToolPromptScript(code: code))

    let run = try await ScriptedPromptFixture.runPrompt(
      on: session.fixture, text: "Run the server tool"
    ) {
      try Self.open(session.gate)
    }
    let wire = try encodedWireText(of: run.updates)
    await session.fixture.close()

    #expect(ScriptedPromptFixture.idleStopReason(in: run.updates) == .endTurn)
    #expect(wire.contains("ping"))
  }

  /// A cancel of the prompt ends the wait for a server that does not answer. The prompt ends
  /// `cancelled`, and the session closes with the server stopped.
  @Test func aCancelOfThePromptEndsTheWaitForTheServers() async throws {
    let session = try await GatedSession(label: "cancel", script: [.endPass])
    let fixture = session.fixture

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: "Say something") {
      try await ScriptedPromptFixture.waitForRunning(fixture.collector)
      try await fixture.harness.connection.sessionCancel(
        CancelSessionNotification(sessionId: fixture.sessionId))
    }
    let whileItConnects = await session.results()
    await fixture.close()

    #expect(ScriptedPromptFixture.idleStopReason(in: run.updates) == .cancelled)
    #expect(whileItConnects == [.connecting])
    #expect(throws: (any Error).self) { try Self.open(session.gate) }
  }

  /// The close of a session ends the connect of a server that does not answer, and stops the
  /// process of the server. The server does not hold the close.
  @Test func theCloseOfTheSessionStopsAServerThatConnects() async throws {
    let session = try await GatedSession(label: "close", script: [.endPass])

    await session.fixture.close()

    #expect(throws: (any Error).self) { try Self.open(session.gate) }
  }

  /// The close of the connection stops the process of a server that does not answer. So the server
  /// does not hold the end of the connection.
  @Test func theCloseOfTheConnectionStopsAServerThatConnects() async throws {
    let session = try await GatedSession(label: "connection", script: [.endPass])
    let agent = session.fixture.harness.agent

    await ConnectionCloseTests.dropClientEnd(of: session.fixture.harness)
    await agent.waitForConnectionTeardown()
    await agent.closeOpenSessions()

    #expect(throws: (any Error).self) { try Self.open(session.gate) }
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
