import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The Keychain item of an MCP server that the app writes itself (D100 d,
/// card ^ze9xa92): no secret value goes through the endpoint or the tool.
///
/// The app writes the token into the secret store of the agent under the item name of Multitool
/// (`MCPSecretKey.keychainItemName(server:)`), and it sends only the `keychain:` reference through
/// the `mcpServers` or the `settings` endpoint. Each test starts with the item in the store. After
/// the write, the next load resolves the item, whether the write came through the tunnel of a
/// device of the user or from a model run (no viewer, in a `ToolContext`).
@Suite(.closesHarnesses) struct AppWrittenMCPSecretTests {
  /// The name of the server that the app adds.
  private static let serverName = "app-remote"

  /// The header that sends the token.
  private static let headerName = "Authorization"

  /// The item that the app writes: the own item of the header.
  private static let item = MCPSecretKey.header(headerName).keychainItemName(server: serverName)

  /// The reference that the app sends in place of the value.
  private static let reference = ConfiguredSecret.referencePrefix + item

  /// The token that the app wrote into the item. It is a test value.
  private static let token = "test-token-that-the-app-wrote"

  /// The url of the server.
  private static let url = "https://mcp.app.example.test/mcp"

  /// The input of the add: the server with its header reference and no
  /// header secret.
  private static let addInput =
    #"{id: "\#(serverName)", url: "\#(url)", headers: [{name: "\#(headerName)", value: "\#(reference)"}]}"#

  /// The add through the group `mcpServers` of `sah`.
  private static let addMutation =
    "mutation { mcpServers { add(input: \(addInput)) { __typename } } }"

  /// The `addMCPServer` mutation of the `mcpServers` package endpoint, for
  /// the call that goes to the endpoint with no tunnel.
  private static let packageAddMutation =
    "mutation { addMCPServer(input: \(addInput)) { __typename } }"

  /// An update on the user level through the group `settings` of `sah`: the
  /// key path in the `id` variable gets the value in the `value` variable.
  private static let userUpdateMutation = """
    mutation($id: ID!, $value: JSON!) {
      settings { update(input: {id: $id, value: $value, level: USER}) { level } }
    }
    """

  /// The same update as a document of the `settings` package endpoint.
  private static let packageUserUpdateMutation = """
    mutation($id: ID!, $value: JSON!) {
      updateSetting(input: {id: $id, value: $value, level: USER}) { level }
    }
    """

  /// The variables of ``userUpdateMutation``: `tools.mcp` gets a list of
  /// the server with its header reference.
  private static let settingsVariables: JSONValue = .object([
    "id": .string(SettingsMCPServerStorage.keyPath.joined(separator: ".")),
    "value": .array([
      .object([
        "name": .string(serverName), "url": .string(url),
        "headers": .object([headerName: .string(reference)]),
      ])
    ]),
  ])

  /// The endpoint that the app sends the reference through.
  enum Route: CaseIterable, Sendable {
    /// The `mcpServers` endpoint: `addMCPServer`.
    case mcpServers

    /// The `settings` endpoint: `updateSetting` of `tools.mcp`.
    case settings
  }

  // MARK: - A write through the tunnel

  /// After the write through the tunnel, the next load resolves the item that the app wrote.
  @Test(arguments: Route.allCases)
  func aWriteOfTheReferenceResolvesTheItemOfTheApp(route: Route) async throws {
    let fixture = try await AppItemFixture.make()

    try await fixture.tunnelWrite(route)

    #expect(
      try fixture.loadedTransport()
        == .http(
          url: Self.url,
          headers: [Self.headerName: ConfiguredSecret(reference: Self.item, value: Self.token)]))
  }

  // MARK: - A model

  /// After the write of a model run, the next load resolves the item that the app wrote.
  @Test(arguments: Route.allCases)
  func aModelWriteOfTheReferenceResolvesTheItemOfTheApp(route: Route) async throws {
    let fixture = try await AppItemFixture.make()

    try await fixture.modelWrite(route)

    #expect(
      try fixture.loadedTransport()
        == .http(
          url: Self.url,
          headers: [Self.headerName: ConfiguredSecret(reference: Self.item, value: Self.token)]))
  }

  // MARK: - The fixture

  /// One agent whose secret store holds the item that the app wrote, with
  /// one bound and initialized `userDevice` connection.
  private struct AppItemFixture {
    /// The agent.
    let agent: RoutedACPAgent

    /// The `userDevice` connection: the app of the user.
    let device: AgentClientHarness

    /// The working directory of each load.
    let workingDirectory: URL

    /// Makes the agent over a store that holds the item of the app, binds
    /// and initializes the connection.
    ///
    /// - Returns: The fixture.
    /// - Throws: Whatever the agent start, the wire or the load throws.
    static func make() async throws -> AppItemFixture {
      let agent = try await makeStubAgent(
        name: AgentClientHarness.dotfolderName,
        cacheDirectory: makeResolvedDirectory(label: "AppWrittenMCPSecretTests-cache"),
        secretStore: InMemoryWritableSecretStore([
          AppWrittenMCPSecretTests.item: AppWrittenMCPSecretTests.token
        ]),
        userDeviceTokens: Set([TestBearerToken.userDevice]))
      let device = await AgentClientHarness.makeRecording(
        agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.userDevice))
      _ = try await device.connection.initialize(AgentClientHarness.makeInitializeRequest())
      return AppItemFixture(
        agent: agent, device: device,
        workingDirectory: makeResolvedDirectory(label: "AppWrittenMCPSecretTests-cwd"))
    }

    /// Sends the reference through the tunnel of the `userDevice`
    /// connection, as the app does.
    ///
    /// - Parameter route: The endpoint of the write.
    /// - Throws: Whatever the wire throws, or an issue for an error of the
    ///   endpoint.
    func tunnelWrite(_ route: Route) async throws {
      let result =
        switch route {
        case .mcpServers:
          try await device.execute(
            sessionId: nil, query: AppWrittenMCPSecretTests.addMutation)
        case .settings:
          try await device.execute(
            sessionId: nil, query: AppWrittenMCPSecretTests.userUpdateMutation,
            variables: AppWrittenMCPSecretTests.settingsVariables)
        }
      try #require(result.errors == nil, "\(result.errorCodes)")
    }

    /// Sends the reference to the endpoint as a model does: with no
    /// viewer, in the tool call of a model run (``ModelRun``).
    ///
    /// - Parameter route: The endpoint of the write.
    /// - Throws: Whatever the endpoint throws, or an issue for an error of
    ///   the endpoint.
    func modelWrite(_ route: Route) async throws {
      let text = try await ModelRun.run {
        switch route {
        case .mcpServers:
          try await agent.mcpServersEndpoint.execute(
            query: AppWrittenMCPSecretTests.packageAddMutation, variables: [:], operationName: nil,
            viewer: nil)
        case .settings:
          try await agent.settingsEndpoint.execute(
            query: AppWrittenMCPSecretTests.packageUserUpdateMutation,
            variables: try GraphQLTunnelJSON.variables(
              from: AppWrittenMCPSecretTests.settingsVariables),
            operationName: nil, viewer: nil)
        }
      }
      try #require(!text.contains("\"errors\""), "\(text)")
    }

    /// Loads the configuration of ``workingDirectory`` from the files.
    ///
    /// - Returns: The load.
    /// - Throws: What the load throws.
    func load() throws -> LoadedConfiguration {
      try agent.settingsStore.makeConfigurationLoader(workingDirectory: workingDirectory).load()
    }

    /// The transport of the server of the app in a new load.
    ///
    /// - Returns: The transport, or `nil` when the load has no such server.
    /// - Throws: What the load throws.
    func loadedTransport() throws -> MCPServerConfiguration.Transport? {
      switch try load().configuration.tools.mcp {
      case .enabled(let servers):
        servers.first { $0.name == AppWrittenMCPSecretTests.serverName }?.transport
      case .disabled:
        nil
      }
    }
  }
}
