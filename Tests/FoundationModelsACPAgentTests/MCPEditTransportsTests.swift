import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The transports of an MCP server after an edit (card ^zwscner): a connect gets a secret only
/// through the guards of a load, and only for the address of the load.
@Suite struct MCPEditTransportsTests {
  /// The address of the server of the user level.
  private static let url = "https://mcp.example.test/one"

  /// Another address, for example after a model's edit of the url.
  private static let otherURL = "https://other.example.test/two"

  /// The own item of the `Authorization` header of the server.
  private static let item = SecretItemName.mcpServer("remote", .header("Authorization"))

  /// The value of the item.
  private static let value = "mcp-edit-transport-secret-5d1"

  /// A literal header of the entry, which is not a secret.
  private static let literalValue = "mcp-edit-transport-literal"

  /// The user `config.yaml`: one http server with a header reference and a literal header.
  private static let userYAML = """
    tools:
      mcp:
        - name: remote
          url: \(url)
          headers:
            Authorization: keychain:\(item)
            X-Mode: \(literalValue)
    """

  /// A store over a custom home whose user level holds ``userYAML``.
  ///
  /// - Parameter label: The prefix that names the test.
  /// - Returns: The store.
  /// - Throws: When the folders or the file cannot be made.
  private static func makeStore(label: String) throws -> SettingsStore {
    let settingsFolders = try SettingsFoldersFixture.make(label: "MCPEditTransportsTests-\(label)")
    let cwd = makeResolvedDirectory(label: "MCPEditTransportsTests-\(label)-cwd")
    let userRoot = try #require(
      SettingsFoldersFixture.layerRoot(of: .user, in: settingsFolders, workingDirectory: cwd))
    try ConfigFileFixture.write(userYAML, in: userRoot)
    return SettingsStore(
      settingsFolders: settingsFolders, secretStore: InMemorySecretStore([item: value]))
  }

  /// The entry of the server at `url`, with the stored forms of its headers.
  ///
  /// - Parameter url: The address of the entry.
  /// - Returns: The entry.
  private static func entry(url: String) -> MCPServerEntry {
    MCPServerEntry(
      name: "remote",
      transport: .http(
        url: url, headers: ["Authorization": "keychain:\(item)", "X-Mode": literalValue]),
      enabled: true)
  }

  /// The headers that a connect of a server sends.
  ///
  /// - Parameter server: The server.
  /// - Returns: The header values.
  private static func sentHeaders(of server: MCPServerConfiguration) -> [String: String] {
    guard case .http(_, let headers) = server.transport else { return [:] }
    return headers.resolvedValues
  }

  /// An entry with the address of the load connects with the secret of the load.
  @Test func theAddressOfTheLoadGetsTheSecret() async throws {
    let store = try Self.makeStore(label: "same")

    let server = await MCPEditTransports.resolvedServer(of: Self.entry(url: Self.url), settings: store)

    #expect(Self.sentHeaders(of: server) == ["Authorization": Self.value, "X-Mode": Self.literalValue])
  }

  /// An entry with another address connects with no secret: only its literal values.
  @Test func anotherAddressGetsNoSecret() async throws {
    let store = try Self.makeStore(label: "other")

    let server = await MCPEditTransports.resolvedServer(
      of: Self.entry(url: Self.otherURL), settings: store)

    #expect(Self.sentHeaders(of: server) == ["X-Mode": Self.literalValue])
  }
}
