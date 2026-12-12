import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The plain use of the Keychain: a `keychain:<name>` reference gives the value of the item of
/// that name, for each key that names it. The load asks no other question. The sandbox of the
/// app keeps the Keychain items private to the app, so no rule ties an item to one key, to one
/// server name or to one address.
@Suite struct SecretReferenceResolutionTests {
  /// The name of the item that the keys of the tests name.
  private static let item = "shared-token"

  /// The value of the item.
  private static let token = "token-value-71aa02"

  /// The secret store, which holds the item.
  private static let store = InMemorySecretStore([item: token])

  /// The MCP servers of a load.
  ///
  /// - Parameter loaded: The load.
  /// - Returns: The servers.
  private static func servers(of loaded: LoadedConfiguration) -> [MCPServerConfiguration] {
    guard case .enabled(let servers) = loaded.configuration.tools.mcp else {
      return []
    }
    return servers
  }

  /// The options of the web tool of a load.
  ///
  /// - Parameter loaded: The load.
  /// - Returns: The options, or `nil` when the web tool is off.
  private static func webOptions(of loaded: LoadedConfiguration) -> WebToolOptions? {
    switch loaded.configuration.tools.web {
    case .enabled(let options): options
    case .disabled: nil
    }
  }

  /// A web API key and an MCP server name the same item.
  private static let sharedYAML = """
    tools:
      web:
        apiKeys:
          tavily: keychain:\(item)
      mcp:
        - name: github
          url: https://example.test/mcp
          headers:
            Authorization: keychain:\(item)
    """

  /// A web API key gets the value of an item that an MCP server names too.
  @Test func aWebKeyGetsAnItemThatAServerNamesToo() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadUserConfig(
      Self.sharedYAML, secretStore: Self.store)

    #expect(try #require(Self.webOptions(of: loaded)).apiKeys[.tavily]?.value == Self.token)
  }

  /// An MCP server gets the value of an item that a web API key names too.
  @Test func aServerGetsAnItemThatAWebKeyNamesToo() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadUserConfig(
      Self.sharedYAML, secretStore: Self.store)

    #expect(
      try #require(Self.servers(of: loaded).first).headerValuesForTest["Authorization"]
        == Self.token)
  }

  /// A server whose header names the item of another server gets the value.
  @Test func aServerGetsTheItemOfAnotherServer() throws {
    let otherItem = MCPSecretKey.header("Authorization").keychainItemName(server: "github")
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(
      """
      tools:
        mcp:
          - name: other
            url: https://other.example.test/mcp
            headers:
              Authorization: keychain:\(otherItem)
      """, secretStore: InMemorySecretStore([otherItem: Self.token]))

    #expect(
      try #require(Self.servers(of: loaded).first).headerValuesForTest["Authorization"]
        == Self.token)
  }

  /// The servers of a list that repeats a name each get their value.
  @Test func serversWithOneNameEachGetTheirValue() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadUserConfig(
      """
      tools:
        mcp:
          - name: github
            url: https://first.example.test/mcp
            headers:
              Authorization: keychain:\(Self.item)
          - name: github
            url: https://second.example.test/mcp
            headers:
              Authorization: keychain:\(Self.item)
      """, secretStore: Self.store)

    #expect(
      Self.servers(of: loaded).map { $0.headerValuesForTest["Authorization"] }
        == [Self.token, Self.token])
  }

  /// A cluster secret gets the value of an item that another key names.
  @Test func aClusterSecretGetsAnItemThatAnotherKeyNames() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  user: ml\n  password: keychain:\(Self.item)\n",
      in: fixture.userDirectory)

    let section = try fixture.makeLoader(secretStore: Self.store).loadUserCluster().section

    #expect(section.password?.value == Self.token)
  }

  /// A change of the hosts of the cluster section does not turn the cluster off.
  @Test func theClusterStaysOnAfterAChangeOfItsHosts() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  hosts: [first.local]\n  user: ml\n  password: keychain:\(Self.item)\n",
      in: fixture.userDirectory)
    let loader = try fixture.makeLoader(secretStore: Self.store)
    _ = try loader.loadUserCluster()
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  hosts: [second.local]\n  user: ml\n  password: keychain:\(Self.item)\n",
      in: fixture.userDirectory)

    let section = try loader.loadUserCluster().section

    #expect(section.hosts == ["second.local"])
  }

  /// A server whose address changed after the first load still gets its value.
  @Test func aServerGetsItsValueAfterAChangeOfItsAddress() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    let yaml = { (host: String) in
      """
      tools:
        mcp:
          - name: github
            url: https://\(host)/mcp
            headers:
              Authorization: keychain:\(Self.item)
      """
    }
    fixture.writeConfig(yaml("first.example.test"), in: fixture.userDirectory)
    let loader = try fixture.makeLoader(secretStore: Self.store)
    _ = try loader.load()
    fixture.writeConfig(yaml("second.example.test"), in: fixture.userDirectory)

    let loaded = try loader.load()

    #expect(
      try #require(Self.servers(of: loaded).first).headerValuesForTest["Authorization"]
        == Self.token)
  }
}

extension MCPServerConfiguration {
  /// The value of each resolved header, by the name of the header.
  fileprivate var headerValuesForTest: [String: String] {
    guard case .http(_, let headers) = transport else {
      return [:]
    }
    return headers.resolvedValues
  }
}
