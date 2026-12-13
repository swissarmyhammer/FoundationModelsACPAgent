import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// The `acp` subcommand (cli-plan.md §4, §5.3, §5.10): the stdio server
/// over the shared composition.
///
/// Four claims stand here. The wire ends when stdin ends, because the
/// ACP stdio transport has no teardown handshake. Each session takes
/// its project layer from its own `session/new(cwd)`, and never from the
/// directory the process started in — the "two loads" rule of §5.10.
/// The answer does not depend on the transport, so `run` mode's
/// in-process pair and the `acp` mode's stdio pipes give one text. And a
/// prompt over the stdio wire records its transcript, because both modes
/// compose one router.
///
/// One more proof is about the stub environment that the suites compose
/// over: a session of it starts no code context.
@Suite(.closesHarnesses, .stubModel) struct AcpCommandTests {
  // MARK: - Constants

  /// The prompt of the same-answer comparison. The echo model answers
  /// with the prompt it received, so the answer text carries it.
  private static let promptText = "echo this over both wires"

  /// The `compaction.toolOutputLimit` of the directory the process
  /// starts in. No session may resolve this one.
  private static let startDirectoryLimit = 111

  /// The `compaction.toolOutputLimit` of the first session's repository.
  private static let firstRepositoryLimit = 222

  /// The `compaction.toolOutputLimit` of the second session's
  /// repository.
  private static let secondRepositoryLimit = 333

  /// One framed line the inbound-end proof sends through the wrapper,
  /// to prove it forwards before it reports the end.
  private static let probeFrame = "{\"jsonrpc\":\"2.0\"}\n"

  // MARK: - Fixtures

  /// Writes a project-layer `config.yaml` under `directory` that sets
  /// `compaction.toolOutputLimit` to `limit`.
  ///
  /// The key is inert: it changes no model and no tool, so the value a
  /// session resolved says which project layer that session read, and
  /// nothing else.
  ///
  /// - Parameters:
  ///   - limit: The value to write.
  ///   - directory: The repository the project layer roots under.
  /// - Throws: The directory-creation or write error.
  private static func writeToolOutputLimit(_ limit: Int, under directory: URL) throws {
    try ConfigFileFixture.write(
      "compaction:\n  toolOutputLimit: \(limit)\n",
      in: directory.appendingPathComponent(
        ".\(AgentComposition.dotfolderName)", isDirectory: true))
  }

  // MARK: - The stdin-EOF lifecycle

  /// The wrapper hands every inbound chunk on, and reports the end of
  /// the inbound stream once the peer closes its outgoing direction.
  /// That report is what ends the `acp` process at stdin EOF: the
  /// client owns the lifecycle, and there is no teardown handshake.
  @Test
  func theInboundEndIsReportedWhenTheStreamEnds() async throws {
    let (peer, agentEnd) = InMemoryTransport.pair()
    let transport = InboundEndTransport(wrapping: agentEnd)
    var inbound = transport.bytes.makeAsyncIterator()

    try await peer.write(Data(Self.probeFrame.utf8))
    let forwarded = try await inbound.nextWithDeadline("the next element of inbound")
    #expect(forwarded.map { String(decoding: $0, as: UTF8.self) } == Self.probeFrame)

    peer.close()
    await transport.waitForInboundEnd()
    let afterEnd = try await inbound.nextWithDeadline("the next element of inbound")

    #expect(afterEnd == nil)
  }

  /// A client that wrote `initialize` before the agent was ready gets the
  /// answer to it, and no `methodNotFound`. The frame is in the pipe
  /// before `serve` runs, the same as a client that starts to write while
  /// the agent loads. The read loop of the connection holds it until the
  /// agent role is set (FoundationModelsACP `b6b265c`), thus the wrapper
  /// needs no gate of its own.
  @Test
  func anInitializeThatCameBeforeTheAgentWasReadyIsServed() async throws {
    let configHome = makeResolvedDirectory(label: "AcpCommandTests-early-config")
    let workspace = makeResolvedDirectory(label: "AcpCommandTests-early-repo")
    let composed = try await ComposedPromptFixture.compose(
      workingDirectory: workspace,
      environment: try ComposedPromptFixture.makeStubEnvironment(configHome: configHome),
      homeDirectory: makeResolvedDirectory(label: "AcpCommandTests-home"))
    let (peer, agentEnd) = InMemoryTransport.pair()
    defer { peer.close() }
    try await peer.write(try Self.initializeFrame())

    let connection = await composed.serve(over: InboundEndTransport(wrapping: agentEnd))
    defer { Task { await connection.close() } }

    let answer = try await Self.firstFrame(of: peer)
    #expect(answer["error"] == nil, "the early initialize got an error: \(answer)")
    #expect(answer["id"] as? Int == Self.initializeId)
    #expect(answer["result"] != nil)
  }

  /// The id of the early request.
  private static let initializeId = 1

  /// The `initialize` request as one framed line.
  private static func initializeFrame() throws -> Data {
    let params = try JSONSerialization.jsonObject(
      with: JSONEncoder().encode(AgentClientHarness.makeInitializeRequest()))
    let frame: [String: Any] = [
      "jsonrpc": "2.0", "id": initializeId, "method": "initialize", "params": params,
    ]
    return try JSONSerialization.data(withJSONObject: frame) + Data("\n".utf8)
  }

  /// The first framed line that a transport receives, decoded.
  private static func firstFrame(of peer: InMemoryTransport) async throws -> [String: Any] {
    var received = Data()
    let framed = try await TestWait.guarding("the first framed line of the transport") {
      () async throws -> [String: Any]? in
      for try await chunk in peer.bytes {
        received.append(chunk)
        if let end = received.firstIndex(of: UInt8(ascii: "\n")) {
          let line = received[received.startIndex..<end]
          return try #require(
            try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])
        }
      }
      return nil
    }
    if let framed {
      return framed
    }
    throw EarlyInitializeError.noFrame
  }

  /// The failure of ``firstFrame(of:)``.
  private enum EarlyInitializeError: Error {
    /// The transport ended before a frame came.
    case noFrame
  }

  // MARK: - The two loads (cli-plan.md §5.10)

  /// Two sessions against one composed agent resolve two project
  /// layers, each from its own `session/new(cwd)`, and neither takes
  /// the directory the process started in.
  ///
  /// The three directories carry three different values of one inert
  /// key, so each assertion names exactly one layer. The start-up load
  /// is asserted first, so "neither took the process working
  /// directory" rests on a value that layer really held.
  @Test
  func eachSessionResolvesItsOwnProjectLayer() async throws {
    let configHome = makeResolvedDirectory(label: "AcpCommandTests-config")
    let startDirectory = makeResolvedDirectory(label: "AcpCommandTests-start")
    let firstRepository = makeResolvedDirectory(label: "AcpCommandTests-repo-first")
    let secondRepository = makeResolvedDirectory(label: "AcpCommandTests-repo-second")
    try Self.writeToolOutputLimit(Self.startDirectoryLimit, under: startDirectory)
    try Self.writeToolOutputLimit(Self.firstRepositoryLimit, under: firstRepository)
    try Self.writeToolOutputLimit(Self.secondRepositoryLimit, under: secondRepository)
    let environment = try ComposedPromptFixture.makeStubEnvironment(configHome: configHome)

    // Load one: the start-up load, keyed by the directory the process
    // started in. `acp` passes `processWorkingDirectory` here.
    let startLoad = try AgentComposition.makeConfigurationLoader(
      workingDirectory: startDirectory, environment: environment
    ).load()
    #expect(startLoad.configuration.compaction.toolOutputLimit == Self.startDirectoryLimit)

    let composed = try await ComposedPromptFixture.compose(
      workingDirectory: startDirectory, environment: environment,
      homeDirectory: makeResolvedDirectory(label: "AcpCommandTests-home"))
    let agent = composed.agent
    _ = try await agent.initialize(AgentClientHarness.makeInitializeRequest())

    // Load two: one per session, keyed by the session's own cwd.
    let first = try await agent.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: firstRepository.path)))
    let second = try await agent.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: secondRepository.path)))

    let sessions = await agent.sessions
    let firstEntry = try #require(sessions[first.sessionId])
    let secondEntry = try #require(sessions[second.sessionId])
    #expect(firstEntry.configuration.compaction.toolOutputLimit == Self.firstRepositoryLimit)
    #expect(secondEntry.configuration.compaction.toolOutputLimit == Self.secondRepositoryLimit)
  }

  /// A session of the composed agent over the stub environment starts no
  /// code context. A code context starts an FSEvents stream, and fseventsd
  /// registers the streams of the whole machine one at a time, so each one
  /// that a unit suite starts makes the parallel run wait (task
  /// `^vjaka1g`).
  @Test
  func aSessionOverTheStubEnvironmentStartsNoCodeContext() async throws {
    let configHome = makeResolvedDirectory(label: "AcpCommandTests-no-code-context-config")
    let workspace = makeResolvedDirectory(label: "AcpCommandTests-no-code-context-repo")
    let composed = try await ComposedPromptFixture.compose(
      workingDirectory: workspace,
      environment: try ComposedPromptFixture.makeStubEnvironment(configHome: configHome),
      homeDirectory: makeResolvedDirectory(label: "AcpCommandTests-home"))
    let agent = composed.agent
    _ = try await agent.initialize(AgentClientHarness.makeInitializeRequest())

    let session = try await agent.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: workspace.path)))
    let entry = try #require(await agent.sessions[session.sessionId])

    #expect(entry.surface.codeContextLease == nil)
    _ = try await agent.closeSession(CloseSessionRequest(sessionId: session.sessionId))
  }

  // MARK: - The same answer over either wire (cli-plan.md §4, §9)

  /// One prompt, one scripted model, two transports: the in-process
  /// pair `run` mode uses, and a pair of real pipes carrying the ndJSON
  /// framing `acp` mode speaks. The answer text is the same, byte for
  /// byte, because only the transport changes.
  @Test
  func bothWiresGiveTheSameAnswer() async throws {
    let configHome = makeResolvedDirectory(label: "AcpCommandTests-config")
    let workspace = makeResolvedDirectory(label: "AcpCommandTests-repo")
    let environment = try ComposedPromptFixture.makeStubEnvironment(configHome: configHome)

    let inProcess = try await ComposedPromptFixture.answerText(
      environment: environment, workspace: workspace, prompt: Self.promptText,
      wire: .makeInMemory())
    let overPipes = try await ComposedPromptFixture.answerText(
      environment: environment, workspace: workspace, prompt: Self.promptText,
      wire: .makeStdioPipes())

    #expect(!inProcess.isEmpty)
    #expect(inProcess.contains(Self.promptText))
    #expect(inProcess == overPipes)
  }

  // MARK: - The recording of the stdio wire

  /// A prompt over the stdio wire writes
  /// `<recording root>/<sessionId>/transcript.jsonl`.
  ///
  /// `run` and `acp` compose one router, so the recorder cannot be on in
  /// one mode and off in the other. The assertion reads the recorded
  /// file, and never the `index.md` of the session folder: that record
  /// is written on a path that never touches the recorder.
  @Test
  func aPromptOverTheStdioWireRecordsTheSessionTranscript() async throws {
    let configHome = makeResolvedDirectory(label: "AcpCommandTests-record-config")
    let workspace = makeResolvedDirectory(label: "AcpCommandTests-record-repo")
    let environment = try ComposedPromptFixture.makeStubEnvironment(configHome: configHome)

    let outcome = try await ComposedPromptFixture.run(
      environment: environment, workspace: workspace, prompt: Self.promptText,
      wire: .makeStdioPipes())

    let root = try projectRecordingRoot(
      of: workspace, dotfolderName: AgentComposition.dotfolderName)
    let file = RecordedTranscriptFile.fileURL(
      under: root, sessionId: outcome.sessionId.rawValue)
    #expect(
      FileManager.default.fileExists(atPath: file.path),
      "no transcript stands at \(file.path)")
    #expect(!(try RecordedTranscriptFile.lines(under: root, sessionId: outcome.sessionId)).isEmpty)
  }
}
