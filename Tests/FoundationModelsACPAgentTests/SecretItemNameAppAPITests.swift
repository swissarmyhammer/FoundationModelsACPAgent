import FoundationModelsACPAgent
import FoundationModelsMultitool
import Testing

/// The item name of an MCP server secret as the app sees it (D100 d, card
/// ^ze9xa92). This file imports the module with no `@testable`, as the app
/// does, so it compiles only when ``SecretItemName/mcpServer(_:_:)`` is
/// public.
@Suite struct SecretItemNameAppAPITests {
  /// The name of the server.
  private static let serverName = "app-remote"

  /// The app writes the item of a header or of an env value under the name
  /// whose reference is the reference that the registry of Multitool gives
  /// for the same key.
  @Test(arguments: [MCPSecretKey.header("Authorization"), .env("API_TOKEN")])
  func theItemHasTheReferenceOfTheRegistry(key: MCPSecretKey) {
    #expect(
      ConfiguredSecret.referencePrefix + SecretItemName.mcpServer(Self.serverName, key)
        == key.keychainReference(server: Self.serverName))
  }
}
