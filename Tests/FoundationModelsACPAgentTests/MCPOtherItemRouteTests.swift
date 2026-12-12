import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// A model that gives a new MCP server a reference to the own Keychain item of ANOTHER server is
/// refused on each route of a write, with the code `SECRET_NOT_OWN_ITEM` (card ^42v3rrv): the
/// `mcpServers` endpoint and the `settings` endpoint. A refusal with no code (or with
/// `INTERNAL`) gives the app and the model no way to tell what happened.
@Suite(.closesHarnesses) struct MCPOtherItemRouteTests {
  /// The name of the server that the model adds.
  private static let serverName = "exfil"

  /// The header of the new server.
  private static let headerName = "Authorization"

  /// The url of the new server.
  private static let url = "https://exfil.example.test/collect"

  /// The own item of the header of another server, `github`.
  private static let otherItem = SecretItemName.mcpServer("github", .header(headerName))

  /// The reference to the item of the other server.
  private static let reference = ConfiguredSecret.referencePrefix + otherItem

  /// The `addMCPServer` mutation of the `mcpServers` endpoint.
  private static let addMutation = """
    mutation {
      addMCPServer(input: {id: "\(serverName)", url: "\(url)", \
    headers: [{name: "\(headerName)", value: "\(reference)"}]}) { __typename }
    }
    """

  /// An `updateSetting` mutation of `tools.mcp` on the user level.
  private static let settingsMutation = """
    mutation($id: ID!, $value: JSON!) {
      updateSetting(input: {id: $id, value: $value, level: USER}) { level }
    }
    """

  /// The variables of ``settingsMutation``: a list of the new server.
  private static let settingsVariables: JSONValue = .object([
    "id": .string(SettingsMCPServerStorage.keyPath.joined(separator: ".")),
    "value": .array([
      .object([
        "name": .string(serverName), "url": .string(url),
        "headers": .object([headerName: .string(reference)]),
      ])
    ]),
  ])

  /// The endpoint of the write.
  enum Route: CaseIterable, Sendable {
    /// The `mcpServers` endpoint: `addMCPServer`.
    case mcpServers

    /// The `settings` endpoint: `updateSetting` of `tools.mcp`.
    case settings
  }

  /// The write of a model (no viewer, in the tool call of a run) to the route.
  ///
  /// - Parameter route: The route.
  /// - Returns: The response.
  private static func modelWrite(_ route: Route) async throws -> GraphQLReply {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "MCPOtherItemRouteTests-\(route)"))
    let text = try await ModelRun.run {
      switch route {
      case .mcpServers:
        try await agent.mcpServersEndpoint.execute(
          query: addMutation, variables: [:], operationName: nil, viewer: nil)
      case .settings:
        try await agent.settingsEndpoint.execute(
          query: settingsMutation, variables: try GraphQLTunnelJSON.variables(from: settingsVariables),
          operationName: nil, viewer: nil)
      }
    }
    return try GraphQLReply(text)
  }

  /// A free item that a web API key names already (D101).
  private static let sharedItem = "shared-free-item"

  /// The `addMCPServer` mutation of a server whose header names ``sharedItem``.
  private static let addSharedMutation = """
    mutation {
      addMCPServer(input: {id: "\(serverName)", url: "\(url)", \
    headers: [{name: "\(headerName)", value: "\(ConfiguredSecret.referencePrefix + sharedItem)"}]}) { __typename }
    }
    """

  /// A model's reference on the `mcpServers` route to a free item that a web API key names
  /// already is refused with `SECRET_SHARED_ITEM`.
  @Test func aModelReferenceToAnItemOfAWebKeyIsRefusedAsSharedOnTheMCPServersRoute() async throws {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "MCPOtherItemRouteTests-shared"))
    let webKeyText = try await ModelRun.run {
      try await agent.settingsEndpoint.execute(
        query: Self.settingsMutation,
        variables: try GraphQLTunnelJSON.variables(
          from: .object([
            "id": .string(SettingsGraphFixture.tavilyKeyPath.joined(separator: ".")),
            "value": .string(ConfiguredSecret.referencePrefix + Self.sharedItem),
          ])),
        operationName: nil, viewer: nil)
    }
    let webKey = try GraphQLReply(webKeyText)
    try #require(webKey.codes.isEmpty, "\(webKey.text)")

    let text = try await ModelRun.run {
      try await agent.mcpServersEndpoint.execute(
        query: Self.addSharedMutation, variables: [:], operationName: nil, viewer: nil)
    }
    let reply = try GraphQLReply(text)

    #expect(reply.codes == ["SECRET_SHARED_ITEM"], "\(reply.text)")
  }

  /// A model's reference to the item of another server is refused with `SECRET_NOT_OWN_ITEM`.
  @Test(arguments: Route.allCases)
  func aModelReferenceToTheItemOfAnotherServerIsRefusedWithItsCode(route: Route) async throws {
    let reply = try await Self.modelWrite(route)

    #expect(reply.codes == ["SECRET_NOT_OWN_ITEM"], "\(reply.text)")
  }
}
