import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The `settings` endpoint through the GraphQL tunnel: a connection with the
/// trust `external` cannot change or read the settings. Each mutation of the
/// endpoint refuses an `external` viewer with `EXTERNAL_CLIENT_READ_ONLY`, the
/// same as the `models` endpoint. Each field that reads the settings refuses
/// it with `UNTRUSTED_CLIENT`, the same as the `mcpServers` endpoint: a
/// setting can hold the `env` of an MCP server, and the session level of a
/// folder that the client does not own. A `userDevice` connection, and a call
/// with no viewer (the agent itself), keep each write and each read.
///
/// Each test binds its connections to one agent over the in-memory wire.
/// The agent lists ``TestBearerToken/userDevice`` as the token of a device of
/// the user, thus a connection with that token is `userDevice`, and a
/// connection with ``TestBearerToken/other`` is `external`.
@Suite(.closesHarnesses) struct SettingsExternalViewerTests {
  /// The code of the refusal of a change of an external client.
  private static let readOnlyCode = GraphQLToolkitError.externalClientReadOnly.code

  /// The code of the refusal of a read of an external client.
  private static let untrustedCode = SettingsGraphError.untrustedClient.code

  /// An `updateSetting` mutation on the user level: the key path in the
  /// `keyPath` variable gets the value in the `value` variable.
  private static let userUpdateMutation = """
    mutation($keyPath: [String!]!, $value: JSON!) {
      updateSetting(input: {keyPath: $keyPath, value: $value, level: USER}) { level }
    }
    """

  /// A `clearSetting` mutation on the user level of the key path in the
  /// `keyPath` variable.
  private static let userClearMutation = """
    mutation($keyPath: [String!]!) {
      clearSetting(input: {keyPath: $keyPath, level: USER}) { level }
    }
    """

  /// A `setReasoningEffort` mutation.
  private static let reasoningEffortMutation = """
    mutation { setReasoningEffort(input: {level: "high"}) { level } }
    """

  /// A `setting` query of the key path in the `keyPath` variable, with no
  /// working directory: the user level over the builtin layers.
  private static let settingQuery = """
    query($keyPath: [String!]!) { setting(keyPath: $keyPath) { level } }
    """

  /// A `setting` query of the key path in the `keyPath` variable for the
  /// working directory in the `cwd` variable, with the value.
  private static let folderSettingQuery = """
    query($keyPath: [String!]!, $cwd: String!) { setting(keyPath: $keyPath, cwd: $cwd) { value level } }
    """

  /// An `updateSetting` mutation on the session level of the working
  /// directory in the `cwd` variable.
  private static let sessionUpdateMutation = """
    mutation($keyPath: [String!]!, $value: JSON!, $cwd: String!) {
      updateSetting(input: {keyPath: $keyPath, value: $value, level: SESSION, cwd: $cwd}) { level }
    }
    """

  /// A document of each root field of the endpoint that reads the settings,
  /// with no variable and no working directory.
  static let readDocuments = [
    #"query { setting(keyPath: ["tools", "mcp"]) { value level } }"#,
    "query { sections }",
    "query { problems { level path } }",
    "query { cursor }",
    "query { reasoningEffort { level } }",
  ]

  /// The documents of ``readDocuments`` that a `userDevice` connection with
  /// no session gets an answer for: `reasoningEffort` is a fact of a
  /// session, and a call with no session gets `NO_SESSION`.
  static let deviceReadDocuments = readDocuments.filter { !$0.contains("reasoningEffort") }

  /// The key path of the MCP servers of the user.
  private static let mcpKeyPath = ["tools", "mcp"]

  /// The key path of the trigger of the compaction.
  private static let triggerKeyPath = ["compaction", "trigger"]

  /// The value of ``triggerKeyPath`` that a write sets.
  private static let trigger = 0.75

  /// The name and the value of the `env` variable of ``mcpServersWithEnv``:
  /// the reference of the own item of the variable (card ^42v3rrv).
  private static let envName = "PROBE_TOKEN"
  private static let envValue =
    ConfiguredSecret.referencePrefix + SecretItemName.mcpServer("env-probe", .env(envName))

  /// The value of ``triggerKeyPath`` that a write on the session level of a
  /// folder sets.
  private static let folderTrigger = 0.6

  /// The name of the level of the user, as the schema gives it.
  private static let userLevel = "USER"

  /// A list of one MCP server with a command: the value that a new session
  /// starts as a process.
  private static let mcpServers: JSONValue = .array([
    .object([
      "name": .string("external-probe"),
      "command": .string("/usr/bin/true"),
    ])
  ])

  /// A list of one MCP server with an `env` value. An `env` value is a
  /// secret key (``SettingsSecretKeys``, card ^42v3rrv), thus a change
  /// writes the reference of its own item, and a device reads the
  /// reference.
  private static let mcpServersWithEnv: JSONValue = .array([
    .object([
      "name": .string("env-probe"),
      "command": .string("/usr/bin/true"),
      "env": .object([envName: .string(envValue)]),
    ])
  ])

  // MARK: - External

  /// An `external` connection that sets the MCP servers of the user is
  /// refused, and the user level does not change.
  @Test
  func anExternalUpdateOfTheMCPServersIsRefused() async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.userUpdateMutation,
      variables: .object([
        "keyPath": Self.keyPathValue(Self.mcpKeyPath), "value": Self.mcpServers,
      ]))

    #expect(result.errorCodes == [Self.readOnlyCode])
    #expect(try await Self.level(of: Self.mcpKeyPath, on: fixture.device) != Self.userLevel)
  }

  /// An `external` connection that clears a key of the user is refused,
  /// and the value of the user stays.
  @Test
  func anExternalClearIsRefused() async throws {
    let fixture = try await ViewerFixture.make()
    let set = try await Self.updateTrigger(on: fixture.device)

    let result = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.userClearMutation,
      variables: .object(["keyPath": Self.keyPathValue(Self.triggerKeyPath)]))

    #expect(set.errors == nil)
    #expect(result.errorCodes == [Self.readOnlyCode])
    #expect(try await Self.level(of: Self.triggerKeyPath, on: fixture.device) == Self.userLevel)
  }

  /// An `external` connection that sets the reasoning effort is refused
  /// as a change, before the endpoint looks for a session.
  @Test
  func anExternalReasoningEffortChangeIsRefused() async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.reasoningEffortMutation)

    #expect(result.errorCodes == [Self.readOnlyCode])
  }

  /// An `external` connection cannot read the `env` of an MCP server of
  /// the user: the read is refused, and the response holds no value.
  @Test
  func anExternalReadOfTheEnvOfAnMCPServerIsRefused() async throws {
    let fixture = try await ViewerFixture.make()
    let set = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.userUpdateMutation,
      variables: .object([
        "keyPath": Self.keyPathValue(Self.mcpKeyPath), "value": Self.mcpServersWithEnv,
      ]))

    let result = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.settingQuery,
      variables: .object(["keyPath": Self.keyPathValue(Self.mcpKeyPath)]))
    let withValue = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil,
      query: #"query { setting(keyPath: ["tools", "mcp"]) { value } }"#)

    #expect(set.errors == nil)
    #expect(result.errorCodes == [Self.untrustedCode])
    #expect(withValue.errorCodes == [Self.untrustedCode])
    #expect(!(try Self.text(of: withValue)).contains(Self.envValue))
  }

  /// An `external` connection cannot read the session level of a project
  /// folder that it does not own: the read is refused, and the response
  /// holds no value.
  @Test
  func anExternalReadOfTheSettingsOfAFolderItDoesNotOwnIsRefused() async throws {
    let fixture = try await ViewerFixture.make()
    let folder = makeResolvedDirectory(label: "SettingsExternalViewerTests-project")
    let set = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.sessionUpdateMutation,
      variables: .object([
        "keyPath": Self.keyPathValue(Self.triggerKeyPath), "value": .number(Self.folderTrigger),
        "cwd": .string(folder.path),
      ]))
    let variables: JSONValue = .object([
      "keyPath": Self.keyPathValue(Self.triggerKeyPath), "cwd": .string(folder.path),
    ])

    let result = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.folderSettingQuery,
      variables: variables)
    let device = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.folderSettingQuery,
      variables: variables)

    #expect(set.errors == nil)
    #expect(result.errorCodes == [Self.untrustedCode])
    #expect(!(try Self.text(of: result)).contains(String(Self.folderTrigger)))
    #expect(device.errors == nil)
    #expect(
      jsonString(of: jsonObject(of: jsonObject(of: device.data)?["setting"])?["level"])
        == "SESSION")
  }

  /// Each root field that reads the settings refuses an `external`
  /// connection.
  @Test(arguments: readDocuments)
  func anExternalReadOfEachFieldIsRefused(document: String) async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.external.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: document)

    #expect(result.errorCodes == [Self.untrustedCode])
    #expect(jsonObject(of: result.data)?.values.allSatisfy { $0 == .null } ?? true)
  }

  // MARK: - User device and the agent

  /// A `userDevice` connection sets the MCP servers of the user.
  @Test
  func aUserDeviceUpdateOfTheMCPServersIsSaved() async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.userUpdateMutation,
      variables: .object([
        "keyPath": Self.keyPathValue(Self.mcpKeyPath), "value": Self.mcpServers,
      ]))

    #expect(result.errors == nil)
    #expect(try await Self.level(of: Self.mcpKeyPath, on: fixture.device) == Self.userLevel)
  }

  /// A `userDevice` connection keeps each read of the settings.
  @Test(arguments: deviceReadDocuments)
  func aUserDeviceReadOfEachFieldIsAnswered(document: String) async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: document)

    #expect(result.errors == nil)
  }

  /// A `userDevice` connection clears a key of the user.
  @Test
  func aUserDeviceClearIsSaved() async throws {
    let fixture = try await ViewerFixture.make()
    _ = try await Self.updateTrigger(on: fixture.device)

    let result = try await fixture.device.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: Self.userClearMutation,
      variables: .object(["keyPath": Self.keyPathValue(Self.triggerKeyPath)]))

    #expect(result.errors == nil)
    #expect(try await Self.level(of: Self.triggerKeyPath, on: fixture.device) != Self.userLevel)
  }

  /// A call with no viewer outside a model run has no known caller: the
  /// endpoint refuses its change with `UNKNOWN_CALLER` (card `^xh0zmsz`).
  @Test
  func aCallWithNoViewerAndNoToolContextIsRefused() async throws {
    let fixture = try await ViewerFixture.make()
    let variables = try GraphQLTunnelJSON.variables(
      from: .object([
        "keyPath": Self.keyPathValue(Self.mcpKeyPath), "value": Self.mcpServers,
      ]))

    let text = try await fixture.agent.settingsEndpoint.execute(
      query: Self.userUpdateMutation, variables: variables, operationName: nil, viewer: nil)

    #expect(try GraphQLReply(text).codes == [GraphQLFieldDenial.unknownCallerCode], "\(text)")
  }

  // MARK: - Helpers

  /// The JSON text of a result, to look for a value in it.
  ///
  /// - Parameter result: The result.
  /// - Returns: The text.
  /// - Throws: An error of the encoder.
  private static func text(of result: SAH.GraphQL.ExecutionResult) throws -> String {
    String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
  }

  /// A key path as the JSON value of a variable.
  ///
  /// - Parameter keyPath: The keys of the path.
  /// - Returns: The JSON array of the keys.
  private static func keyPathValue(_ keyPath: [String]) -> JSONValue {
    .array(keyPath.map(JSONValue.string))
  }

  /// Sets ``triggerKeyPath`` to ``trigger`` on the user level over the
  /// wire of `harness`.
  ///
  /// - Parameter harness: The harness whose client sends the call.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  private static func updateTrigger(on harness: AgentClientHarness) async throws
    -> SAH.GraphQL.ExecutionResult
  {
    try await harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: userUpdateMutation,
      variables: .object([
        "keyPath": keyPathValue(triggerKeyPath), "value": .number(trigger),
      ]))
  }

  /// Reads the layer that sets one key, with no working directory, over the
  /// wire of `harness`.
  ///
  /// - Parameters:
  ///   - keyPath: The key path.
  ///   - harness: The harness whose client sends the call.
  /// - Returns: The name of the layer, or `nil` when no layer has the key.
  /// - Throws: Whatever the wire throws.
  private static func level(of keyPath: [String], on harness: AgentClientHarness) async throws
    -> String?
  {
    let result = try await harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: settingQuery,
      variables: .object(["keyPath": keyPathValue(keyPath)]))
    #expect(result.errors == nil)
    return jsonString(of: jsonObject(of: jsonObject(of: result.data)?["setting"])?["level"])
  }
}

/// One agent with two bound and initialized connections: a `userDevice`
/// connection and an `external` one.
private struct ViewerFixture {
  /// The agent.
  let agent: RoutedACPAgent

  /// The `userDevice` connection.
  let device: AgentClientHarness

  /// The `external` connection.
  let external: AgentClientHarness

  /// Makes the agent and binds and initializes the two connections.
  ///
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent start or the wire throws.
  static func make() async throws -> ViewerFixture {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "SettingsExternalViewerTests-cache"),
      userDeviceTokens: Set([TestBearerToken.userDevice]))
    let device = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.userDevice))
    let external = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    for harness in [device, external] {
      _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    }
    return ViewerFixture(agent: agent, device: device, external: external)
  }
}
