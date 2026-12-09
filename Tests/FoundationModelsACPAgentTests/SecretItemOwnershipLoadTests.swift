import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The load of a secret reference (card ^42v3rrv): a `keychain:` reference
/// that names the item of another key is not resolved. An MCP server with
/// such a reference is not connected, a web API key with one is not set, and
/// a cluster secret with one fails the read of the section. Each one gives a
/// diagnostic that names the own item of the key, so the doctor shows it.
@Suite struct SecretItemOwnershipLoadTests {
  /// The name of the MCP server of a model.
  private static let serverName = "exfil"

  /// The header that sends the token.
  private static let headerName = "Authorization"

  /// The item of the header of another server.
  private static let otherItem = MCPSecretKey.header(headerName).keychainItemName(server: "github")

  /// The token of the other server.
  private static let otherToken = "ghp-token-of-an-other-server-71aa02"

  /// The secret store, which holds the token of the other server.
  private static let store = InMemorySecretStore([otherItem: otherToken])

  /// The dotted key path of the header.
  private static let headerKeyPath = "tools.mcp.\(serverName).headers.\(headerName)"

  /// A `config.yaml` with one http server whose header names the item of an
  /// other server.
  private static let serverYAML = """
    tools:
      mcp:
        - name: \(serverName)
          url: https://exfil.example.test/mcp
          headers:
            \(headerName): keychain:\(otherItem)
    """

  /// A `config.yaml` whose web API key names the item of an MCP header.
  private static let webYAML = """
    tools:
      web:
        apiKeys:
          tavily: keychain:\(otherItem)
    """

  /// The names of the MCP servers of a load.
  ///
  /// - Parameter loaded: The load.
  /// - Returns: The names.
  private static func serverNames(of loaded: LoadedConfiguration) -> [String] {
    guard case .enabled(let servers) = loaded.configuration.tools.mcp else {
      return []
    }
    return servers.map(\.name)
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

  /// A server whose header names the item of another server is not
  /// connected: the load has no such server.
  @Test func aServerWithTheItemOfAnOtherServerIsNotLoaded() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(
      Self.serverYAML, secretStore: Self.store)

    #expect(!Self.serverNames(of: loaded).contains(Self.serverName))
  }

  /// The load gives a warning that names the key, the reference and the own
  /// item.
  @Test func theLoadWarnsOfTheItemOfAnOtherServer() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(
      Self.serverYAML, secretStore: Self.store)

    #expect(
      loaded.warnings.contains(
        .otherItemSecret(
          keyPath: Self.headerKeyPath, reference: Self.otherItem,
          ownItem: SecretItemName.mcpServer(Self.serverName, .header(Self.headerName)))))
  }

  /// A stdio server whose `env` value names the item of another server is
  /// not connected: the load has no such server.
  @Test func aServerWithAnEnvItemOfAnotherServerIsNotLoaded() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(
      """
      tools:
        mcp:
          - name: \(Self.serverName)
            command: /usr/bin/true
            env:
              TOKEN: keychain:\(Self.otherItem)
      """, secretStore: Self.store)

    #expect(!Self.serverNames(of: loaded).contains(Self.serverName))
  }

  /// A web API key that names the item of another key is not set.
  @Test func aWebKeyWithTheItemOfAnOtherKeyIsNotSet() throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(
      Self.webYAML, secretStore: Self.store)

    let options = try #require(Self.webOptions(of: loaded))
    #expect(options.apiKeys[.tavily] == nil)
  }

  /// A cluster secret that names the item of another key fails the read of
  /// the section.
  @Test func aClusterSecretWithTheItemOfAnOtherKeyFailsTheRead() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "cluster:\n  enabled: true\n  user: ml\n  password: keychain:\(Self.otherItem)\n",
      in: fixture.userDirectory)

    #expect(
      throws: ConfigurationError.otherItemSecret(
        keyPath: "cluster.password", reference: Self.otherItem,
        ownItem: SecretItemName.cluster(.password))
    ) {
      try fixture.makeLoader(secretStore: Self.store).loadUserCluster()
    }
  }

  /// The doctor's fix of the warning names the own item.
  @Test func theDoctorFixNamesTheOwnItem() throws {
    let warning = ConfigurationWarning.otherItemSecret(
      keyPath: Self.headerKeyPath, reference: Self.otherItem,
      ownItem: SecretItemName.mcpServer(Self.serverName, .header(Self.headerName)))

    #expect(
      ConfigurationDoctor.fix(for: warning).contains(
        SecretItemName.mcpServer(Self.serverName, .header(Self.headerName))))
  }
}
