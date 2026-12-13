import Foundation
import FoundationModelsACP
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsExtras
import Testing

/// The `initialize` handshake of `RoutedACPAgent`:
/// version negotiation, the advertised capabilities, the order rule, and
/// the refused authentication methods.
@Suite(.closesHarnesses) struct InitializationTests {
  /// The protocol version a client older than v2 sends.
  static let protocolVersion1 = ProtocolVersion(rawValue: 1)

  /// The protocol version as the wire spells it: a bare integer.
  static let protocolVersion2WireValue = JSONValue.number(
    Double(ACPClient.supportedProtocolVersion.rawValue))

  /// The JSON-RPC wire value of "method not found".
  static let methodNotFoundWireValue = -32601

  /// The JSON-RPC wire value of "invalid request".
  static let invalidRequestWireValue = -32600

  /// The JSON-RPC wire value of "invalid params".
  static let invalidParamsWireValue = -32602

  /// A session id no session has, so that the order rule is the only
  /// thing a pre-initialize session call can trip on.
  static let unknownSessionId = SessionId(rawValue: "01ARZ3NDEKTSV4RRFFQ69G5FAV")

  /// Encodes a wire model and decodes it back as a JSON tree, so a test
  /// can assert the shape that crosses the wire.
  ///
  /// - Parameter model: The wire model.
  /// - Returns: The JSON tree of the model.
  /// - Throws: Rethrows the coder's errors.
  static func jsonTree(of model: some Encodable) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(model))
  }

  /// Runs `body` and asserts that it throws a `RequestError` with `code`.
  /// When the caller gives `data`, the error must also carry that `data`
  /// member.
  ///
  /// - Parameters:
  ///   - code: The expected error code.
  ///   - wireValue: The integer `code` must have on the wire.
  ///   - data: The `data` member the error must carry, or `nil` to not
  ///     check `data`.
  ///   - body: The call that must fail.
  static func expectRequestError(
    _ code: ErrorCode, wireValue: Int, data: FoundationModelsACP.JSONValue? = nil,
    from body: () async throws -> Void
  ) async {
    do {
      try await body()
      Issue.record("expected a \(code) error")
    } catch let error as RequestError {
      #expect(error.code == code)
      #expect(error.code.wireValue == wireValue)
      if let data {
        #expect(error.data == data)
      }
    } catch {
      Issue.record("expected a RequestError, got \(error)")
    }
  }

  // MARK: - Readers of a JSON shape

  /// The members of a message frame, or `nil` when the frame is not a
  /// message that carries a JSON object.
  ///
  /// A test unwraps the result with `try #require`, so a wrong shape
  /// fails the test instead of ending it quietly.
  ///
  /// - Parameter frame: The frame read from the wire.
  /// - Returns: The message members, or `nil`.
  private static func messageFields(in frame: NDJSONFrame) -> [String: JSONValue]? {
    guard case .message(let message) = frame else {
      return nil
    }
    return jsonObject(of: message)
  }

  // MARK: - Negotiation

  /// A client that sends `2` gets `2` back, with the implementation
  /// identity and no authentication surface.
  @Test
  func initializeEchoesVersion2AndReportsTheImplementation() async throws {
    let harness = try await AgentClientHarness.make()
    let response = try await harness.connection.initialize(
      AgentClientHarness.makeInitializeRequest())
    await harness.close()

    #expect(response.protocolVersion == ACPClient.supportedProtocolVersion)
    #expect(response.info == RoutedACPAgent.implementation)
    #expect(response.info.name != AgentClientHarness.dotfolderName)
    #expect(!response.info.version.isEmpty)
    #expect(response.info.title != nil)
    #expect(response.authMethods == nil)
    #expect(response.capabilities == RoutedACPAgent.advertisedCapabilities(in: .open))
  }

  /// A client that sends `1` gets `2` back in a normal, successful
  /// response, not an error. The agent supports ACP v2 only, and the
  /// client decides to disconnect.
  @Test func initializeWithVersion1AnswersVersion2Successfully() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let response = try await agent.initialize(
      AgentClientHarness.makeInitializeRequest(protocolVersion: Self.protocolVersion1))

    #expect(response.protocolVersion == .v2)
    #expect(response.info == RoutedACPAgent.implementation)
  }

  /// Over the wire, the v2-only client sees the successful `2` answer to
  /// its `1`, and then decides to disconnect with its own mismatch error.
  @Test
  func initializeWithVersion1ReachesTheClientAsASuccessfulVersion2Answer() async throws {
    let harness = try await AgentClientHarness.make()
    do {
      _ = try await harness.connection.initialize(
        AgentClientHarness.makeInitializeRequest(protocolVersion: Self.protocolVersion1))
      Issue.record("expected the client's own protocol-version mismatch error")
    } catch let error as ProtocolVersionMismatchError {
      #expect(error.sent == Self.protocolVersion1)
      #expect(error.received == .v2)
    }
    await harness.close()
  }

  // MARK: - Capabilities

  /// The response carries `capabilities.session` with the four markers as
  /// objects, `mcp` with both transports, `prompt` with the honest
  /// `embeddedContext` marker, `fork` with the cut flag
  /// `_meta.sah.forkCut = true` (D205), and nothing else: no auth and no
  /// permission capability. The agent has no authentication, and it asks
  /// for no permission before a command, so it never sends
  /// `session/request_permission`.
  @Test
  func advertisedCapabilitiesCarryTheSessionMarkersAsObjects() async throws {
    let harness = try await AgentClientHarness.make()
    let response = try await harness.connection.initialize(
      AgentClientHarness.makeInitializeRequest())
    await harness.close()

    let tree = try Self.jsonTree(of: response.capabilities)
    let root = try #require(
      jsonObject(of: tree),
      "expected capabilities.session to be an object, got \(tree)")
    let session = try #require(
      jsonObject(of: root["session"]),
      "expected capabilities.session to be an object, got \(tree)")
    #expect(Set(root.keys) == ["session"])
    #expect(Set(session.keys) == ["additionalDirectories", "delete", "fork", "mcp", "prompt"])
    #expect(session["additionalDirectories"] == .object([:]))
    #expect(session["delete"] == .object([:]))
    #expect(
      session["fork"] == .object(["_meta": .object(["sah": .object(["forkCut": .bool(true)])])]))
    #expect(session["prompt"] == .object(["embeddedContext": .object([:])]))
    #expect(session["mcp"] == .object(["stdio": .object([:]), "http": .object([:])]))
    #expect(response.capabilities.auth == nil)
  }

  // MARK: - Reading the client's capabilities

  /// Before `initialize`, nothing is negotiated. An advertised elicitation
  /// capability is read as supported; an absent one as unsupported.
  @Test func clientCapabilitiesAreReadWithAbsentMeaningUnsupported() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    #expect(agent.clientCapabilities(of: .direct) == nil)

    _ = try await agent.initialize(AgentClientHarness.makeInitializeRequest())
    let advertised = try #require(agent.clientCapabilities(of: .direct))
    #expect(advertised.supportsFormElicitation)
    #expect(advertised.supportsURLElicitation)

    _ = try await agent.initialize(
      AgentClientHarness.makeInitializeRequest(capabilities: ClientCapabilities()))
    let absent = try #require(agent.clientCapabilities(of: .direct))
    #expect(!absent.supportsFormElicitation)
    #expect(!absent.supportsURLElicitation)
  }

  /// A `capabilities` value that is not an object degrades to "supports
  /// nothing" and does not fail `initialize`.
  @Test
  func malformedClientCapabilitiesDegradeToSupportsNothing() async throws {
    let (clientEnd, agentEnd) = InMemoryTransport.pair()
    let agent = try await AgentClientHarness.makeAgent()
    // No time limit: a request of a test waits for its event, and the close of the wire ends it.
    let agentConnection = await AgentSideConnection(stream: agentEnd, requestTimeLimit: .noLimit) { _ in
      agent
    }
    let frames = NDJSONCodec.frames(from: clientEnd.bytes, logger: .disabled)

    let request: JSONValue = .object([
      "jsonrpc": .string("2.0"),
      "id": .number(1),
      "method": .string("initialize"),
      "params": .object([
        "info": .object(["name": .string("raw-client"), "version": .string("1.0.0")]),
        "protocolVersion": Self.protocolVersion2WireValue,
        "capabilities": .string("not an object"),
      ]),
    ])
    try await clientEnd.write(NDJSONCodec.encode(request))

    var iterator = frames.makeAsyncIterator()
    let frame = try #require(try await iterator.nextWithDeadline("the next element of iterator"))
    let fields = try #require(
      Self.messageFields(in: frame),
      "expected a successful initialize response, got \(frame)")
    let result = try #require(
      jsonObject(of: fields["result"]),
      "expected a successful initialize response, got \(frame)")
    #expect(fields["error"] == nil)
    #expect(result["protocolVersion"] == Self.protocolVersion2WireValue)

    let negotiated = try #require(agent.clientCapabilities(of: .direct))
    #expect(!negotiated.supportsFormElicitation)
    #expect(!negotiated.supportsURLElicitation)

    await agentConnection.close()
    clientEnd.close()
  }

  // MARK: - The order rule

  /// Each `session/*` request of the stable v2 surface.
  enum SessionMethod: CaseIterable {
    case new, list, resume, close, prompt, delete

    /// Sends this request over `connection`.
    ///
    /// - Parameter connection: The client side of the wire.
    /// - Throws: The agent's error.
    func call(over connection: ClientSideConnection) async throws {
      let cwd = AbsolutePath(rawValue: "/")
      let sessionId = InitializationTests.unknownSessionId
      switch self {
      case .new:
        _ = try await connection.newSession(NewSessionRequest(cwd: cwd))
      case .list:
        _ = try await connection.listSessions(ListSessionsRequest())
      case .resume:
        _ = try await connection.resumeSession(ResumeSessionRequest(cwd: cwd, sessionId: sessionId))
      case .close:
        _ = try await connection.closeSession(CloseSessionRequest(sessionId: sessionId))
      case .prompt:
        _ = try await connection.prompt(PromptRequest(prompt: [], sessionId: sessionId))
      case .delete:
        _ = try await connection.deleteSession(DeleteSessionRequest(sessionId: sessionId))
      }
    }
  }

  /// Any `session/*` request before `initialize` gets a JSON-RPC
  /// invalid-request error, so the agent never acts on capabilities that
  /// were not negotiated.
  @Test(arguments: SessionMethod.allCases)
  func sessionMethodBeforeInitializeGivesInvalidRequest(method: SessionMethod) async throws {
    let harness = try await AgentClientHarness.make()
    await Self.expectRequestError(.invalidRequest, wireValue: Self.invalidRequestWireValue) {
      try await method.call(over: harness.connection)
    }
    await harness.close()
  }

  // MARK: - No authentication surface

  /// `auth/login` and `auth/logout` get `-32601`, never `-32000`: the
  /// methods exist in the protocol, but not on this agent.
  @Test
  func authMethodsGiveMethodNotFound() async throws {
    let harness = try await AgentClientHarness.make()
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())

    await Self.expectRequestError(.methodNotFound, wireValue: Self.methodNotFoundWireValue) {
      _ = try await harness.connection.loginAuth(
        LoginAuthRequest(methodId: AuthMethodId(rawValue: "none")))
    }
    await Self.expectRequestError(.methodNotFound, wireValue: Self.methodNotFoundWireValue) {
      _ = try await harness.connection.logoutAuth(LogoutAuthRequest())
    }
    await harness.close()
  }

  // MARK: - The tool mode

  /// The `mode` member of `_meta.sah`, the one member that this suite reads
  /// from the SAH object.
  private struct AdvertisedMode: Decodable {
    /// The tool mode of the agent.
    let mode: ToolMode
  }

  /// The `initialize` response gives the tool mode of the agent in
  /// `_meta.sah.mode`, as the raw value of `ToolMode` (ACPA-19b).
  @Test(arguments: ToolMode.allCases)
  func initializeAdvertisesTheToolModeInTheSAHObject(_ mode: ToolMode) async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "InitializationTests-mode-cache"),
      mode: mode)

    let response = try await agent.initialize(AgentClientHarness.makeInitializeRequest())

    let advertised = try #require(
      ExtensionMeta.payload(AdvertisedMode.self, in: response.meta, member: SAH.metaKey))
    #expect(advertised.mode == mode)
  }

  /// The `mcp` capability that each tool mode advertises on the wire. An
  /// `open` agent advertises both stable transports. A `sandboxed` agent
  /// advertises `http` only, because it refuses each stdio server
  /// (`MCPComposition.Refusal.stdioInSandboxedMode`).
  static let advertisedMCPTransports: [(ToolMode, JSONValue)] = [
    (.open, .object(["stdio": .object([:]), "http": .object([:])])),
    (.sandboxed, .object(["http": .object([:])])),
  ]

  /// The `initialize` response advertises in `capabilities.session.mcp`
  /// only the MCP transports that the tool mode of the agent can start.
  @Test(arguments: advertisedMCPTransports)
  func initializeAdvertisesTheMCPTransportsOfTheToolMode(
    _ mode: ToolMode, expected: JSONValue
  ) async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "InitializationTests-mcp-cache"),
      mode: mode)

    let response = try await agent.initialize(AgentClientHarness.makeInitializeRequest())

    let session = try #require(response.capabilities.session)
    #expect(try Self.jsonTree(of: session.mcp) == expected)
  }
}
