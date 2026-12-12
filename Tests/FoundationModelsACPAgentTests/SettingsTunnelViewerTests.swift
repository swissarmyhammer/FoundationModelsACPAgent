import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The group `settings` through the GraphQL tunnel: a connection reads and changes the
/// settings.
///
/// Each test binds a connection to one agent over the in-memory wire.
@Suite(.closesHarnesses) struct SettingsTunnelViewerTests {
  /// An update on the user level: the key path in the `id` variable gets the
  /// value in the `value` variable.
  private static let userUpdateMutation = """
    mutation($id: ID!, $value: JSON!) {
      settings { update(input: {id: $id, value: $value, level: USER}) { level } }
    }
    """

  /// A clear on the user level of the key path in the `id` variable.
  private static let userClearMutation = """
    mutation($id: ID!) {
      settings { clear(input: {id: $id, level: USER}) { level } }
    }
    """

  /// A query of the key path in the `id` variable, with no working
  /// directory: the user level over the builtin layers.
  private static let settingQuery = """
    query($id: ID!) { settings { show(id: $id) { level } } }
    """

  /// A document of each field of the group that reads the settings, with no
  /// variable and no working directory.
  static let readDocuments = [
    #"query { settings { show(id: "tools.mcp") { value level } } }"#,
    "query { settings { sections { items { name } } } }",
    "query { settings { diagnostics { items { level path } } } }",
    "query { settings { cursor } }",
    "query { settings { reasoningEffort { level } } }",
  ]

  /// The documents of ``readDocuments`` that a connection with
  /// no session gets an answer for: `reasoningEffort` is a fact of a
  /// session, and a call with no session gets `NO_SESSION`.
  static let deviceReadDocuments = readDocuments.filter { !$0.contains("reasoningEffort") }

  /// The key path of the MCP servers of the user.
  private static let mcpKeyPath = ["tools", "mcp"]

  /// The key path of the trigger of the compaction.
  private static let triggerKeyPath = ["compaction", "trigger"]

  /// The value of ``triggerKeyPath`` that a write sets.
  private static let trigger = 0.75

  /// The name of the level of the user, as the schema gives it.
  private static let userLevel = "USER"

  /// A list of one MCP server with a command: the value that a new session
  /// starts as a process.
  private static let mcpServers: JSONValue = .array([
    .object([
      "name": .string("device-probe"),
      "command": .string("/usr/bin/true"),
    ])
  ])

  /// A connection sets the MCP servers of the user.
  @Test
  func aUserDeviceUpdateOfTheMCPServersIsSaved() async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.device.execute(
      sessionId: nil, query: Self.userUpdateMutation,
      variables: .object([
        "id": Self.idValue(Self.mcpKeyPath), "value": Self.mcpServers,
      ]))

    #expect(result.errors == nil)
    #expect(try await Self.level(of: Self.mcpKeyPath, on: fixture.device) == Self.userLevel)
  }

  /// A connection keeps each read of the settings.
  @Test(arguments: deviceReadDocuments)
  func aUserDeviceReadOfEachFieldIsAnswered(document: String) async throws {
    let fixture = try await ViewerFixture.make()

    let result = try await fixture.device.execute(
      sessionId: nil, query: document)

    #expect(result.errors == nil)
  }

  /// A connection clears a key of the user.
  @Test
  func aUserDeviceClearIsSaved() async throws {
    let fixture = try await ViewerFixture.make()
    _ = try await Self.updateTrigger(on: fixture.device)

    let result = try await fixture.device.execute(
      sessionId: nil, query: Self.userClearMutation,
      variables: .object(["id": Self.idValue(Self.triggerKeyPath)]))

    #expect(result.errors == nil)
    #expect(try await Self.level(of: Self.triggerKeyPath, on: fixture.device) != Self.userLevel)
  }

  // MARK: - Helpers

  /// The id of a setting, its dotted key path, as the JSON value of a variable.
  ///
  /// - Parameter keyPath: The keys of the path.
  /// - Returns: The JSON text of the id.
  private static func idValue(_ keyPath: [String]) -> JSONValue {
    .string(keyPath.joined(separator: "."))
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
      sessionId: nil, query: userUpdateMutation,
      variables: .object([
        "id": idValue(triggerKeyPath), "value": .number(trigger),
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
      sessionId: nil, query: settingQuery,
      variables: .object(["id": idValue(keyPath)]))
    #expect(result.errors == nil)
    return jsonString(
      of: jsonObject(of: result.groupData(SettingsGraph.endpointName)?["show"])?["level"])
  }
}

/// One agent with one bound and initialized connection.
private struct ViewerFixture {
  /// The agent.
  let agent: RoutedACPAgent

  /// The connection.
  let device: AgentClientHarness

  /// Makes the agent and binds and initializes the connection.
  ///
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent start or the wire throws.
  static func make() async throws -> ViewerFixture {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "SettingsTunnelViewerTests-cache"))
    let device = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.client))
    _ = try await device.connection.initialize(AgentClientHarness.makeInitializeRequest())
    return ViewerFixture(agent: agent, device: device)
  }
}
