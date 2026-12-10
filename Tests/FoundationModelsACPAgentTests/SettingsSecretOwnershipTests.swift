import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The secrets of the settings at a write (card ^42v3rrv): each `env` value
/// of an MCP server is a secret key (redacted on a read, a reference only on
/// a write), and a `keychain:` reference names only the Keychain item of its
/// own key (``SecretItemName``). A reference to the item of another key is
/// refused at each write of the store, from each caller.
@Suite struct SettingsSecretOwnershipTests {
  /// The name of the MCP server of the tests.
  private static let serverName = "github"

  /// The header of the server that holds the token.
  private static let headerName = "Authorization"

  /// The env variable of the server that holds the token.
  private static let envName = "GITHUB_TOKEN"

  /// A literal token in an `env` value.
  private static let literalToken = "ghp-literal-env-token-6f31c0"

  /// The item of the header of an OTHER server.
  private static let otherServerItem = MCPSecretKey.header(headerName).keychainItemName(
    server: "other")

  /// The key path of the MCP server list.
  private static let mcpKeyPath = ["tools", "mcp"]

  /// The key path of the `cluster` section.
  private static let clusterKeyPath = ["cluster"]

  /// The reference text of an item name.
  ///
  /// - Parameter item: The item name.
  /// - Returns: `keychain:<item>`.
  private static func reference(_ item: String) -> String {
    ConfiguredSecret.referencePrefix + item
  }

  /// A list of one http server with one header.
  ///
  /// - Parameter header: The value of the header.
  /// - Returns: The list.
  private static func httpServers(header: String) -> Map {
    .array([
      .dictionary([
        "name": .string(serverName), "url": .string("https://example.test/mcp"),
        "headers": .dictionary([headerName: .string(header)]),
      ])
    ])
  }

  /// A list of one stdio server with one env value.
  ///
  /// - Parameter env: The env value.
  /// - Returns: The list.
  private static func stdioServers(env: String) -> Map {
    .array([
      .dictionary([
        "name": .string(serverName), "command": .string("/usr/local/bin/github-mcp"),
        "args": .array([]), "env": .dictionary([envName: .string(env)]),
      ])
    ])
  }

  /// The YAML form of ``stdioServers(env:)`` for the store.
  ///
  /// - Parameter env: The env value.
  /// - Returns: The value.
  private static func stdioServersYAML(env: String) -> YAMLValue {
    YAMLValue(graphQLMap: stdioServers(env: env))
  }

  // MARK: - env is a secret key

  /// A read does not give a literal `env` value.
  @Test func aReadRedactsALiteralEnvValue() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-env-read")
    try await fixture.store.set(
      Self.stdioServersYAML(env: Self.literalToken), at: Self.mcpKeyPath, level: .user,
      byChildRun: false)

    let reply = try await fixture.setting(Self.mcpKeyPath, cwd: nil)

    #expect(!reply.text.contains(Self.literalToken), "\(reply.text)")
  }

  /// A write of a literal `env` value is refused.
  @Test func aWriteOfALiteralEnvValueIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-env-write")

    let reply = try await fixture.set(
      Self.stdioServers(env: Self.literalToken), at: Self.mcpKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(
      reply.codes == [SettingsGraphError.secretNeedsReference(keyPath: "").code], "\(reply.text)")
  }

  /// A write of an `env` value that names the item of its own key passes.
  @Test func aWriteOfTheOwnEnvItemPasses() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-env-own")
    let own = SecretItemName.mcpServer(Self.serverName, .env(Self.envName))

    let reply = try await fixture.set(
      Self.stdioServers(env: Self.reference(own)), at: Self.mcpKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  // MARK: - The own item at a write

  /// A header that names the item of another server is refused.
  @Test func aHeaderThatNamesTheItemOfAnOtherServerIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-other-header")

    let reply = try await fixture.set(
      Self.httpServers(header: Self.reference(Self.otherServerItem)), at: Self.mcpKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == [SettingsGraphError.secretNotOwnItemCode], "\(reply.text)")
  }

  /// A refused header does not change the store.
  @Test func aRefusedHeaderLeavesTheStore() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-other-header-store")

    _ = try await fixture.set(
      Self.httpServers(header: Self.reference(Self.otherServerItem)), at: Self.mcpKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(try await fixture.store.storedValue(at: Self.mcpKeyPath, level: .user) == nil)
  }

  /// A header that names the item of its own key passes.
  @Test func aHeaderThatNamesItsOwnItemPasses() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-own-header")
    let own = SecretItemName.mcpServer(Self.serverName, .header(Self.headerName))

    let reply = try await fixture.set(
      Self.httpServers(header: Self.reference(own)), at: Self.mcpKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// A person (a call with a viewer) writes a header that names its own
  /// item.
  @Test func aPersonWritesTheOwnItemOfAHeader() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-own-person")
    let own = SecretItemName.mcpServer(Self.serverName, .header(Self.headerName))
    var variables = SettingsGraphFixture.variables(keyPath: Self.mcpKeyPath, cwd: nil)
    variables["value"] = Self.httpServers(header: Self.reference(own))
    variables["level"] = .string(SettingsGraphFixture.userLevel)

    let reply = try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: GraphQLViewer(clientId: "secret-own-person", trust: .userDevice)))

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// A model (the settings tool of a session) writes a header that names
  /// its own item, and a header that names the item of another server is
  /// refused for it too.
  @Test func aModelWritesOnlyTheOwnItemOfAHeader() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-own-model")
    let tool = SettingsTool(endpoint: fixture.graph, fieldChecks: [])
    let own = SecretItemName.mcpServer(Self.serverName, .header(Self.headerName))

    let ownReply = try GraphQLReply(
      await tool.callAsModel(
        arguments: Self.userSetArguments(Self.httpServers(header: Self.reference(own)))))
    let otherReply = try GraphQLReply(
      await tool.callAsModel(
        arguments: Self.userSetArguments(
          Self.httpServers(header: Self.reference(Self.otherServerItem)))))

    #expect(ownReply.codes.isEmpty, "\(ownReply.text)")
    #expect(otherReply.codes == [SettingsGraphError.secretNotOwnItemCode], "\(otherReply.text)")
  }

  /// The arguments of a settings tool call that sets the MCP server list at
  /// the USER level.
  ///
  /// - Parameter servers: The list.
  /// - Returns: The arguments.
  private static func userSetArguments(_ servers: Map) -> GraphQLArguments {
    var variables = SettingsGraphFixture.variables(keyPath: mcpKeyPath, cwd: nil)
    variables["value"] = servers
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    return GraphQLArguments(query: SettingsGraphFixture.setMutation, variables: variables)
  }

  /// A web API key that names the item of an MCP header is refused.
  @Test func aWebKeyThatNamesAnOtherItemIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-other-web")

    let reply = try await fixture.set(
      .string(Self.reference(Self.otherServerItem)), at: SettingsGraphFixture.tavilyKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == [SettingsGraphError.secretNotOwnItemCode], "\(reply.text)")
  }

  /// A web API key that names its own item passes.
  @Test func aWebKeyThatNamesItsOwnItemPasses() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-own-web")

    let reply = try await fixture.set(
      .string(Self.reference(SecretItemName.webAPIKey(.tavily))),
      at: SettingsGraphFixture.tavilyKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// A cluster password that names the item of a web API key is refused.
  @Test func aClusterPasswordThatNamesAnOtherItemIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-other-cluster")

    let cluster: Map = .dictionary([
      "user": .string("ml"),
      "password": .string(Self.reference(SecretItemName.webAPIKey(.tavily))),
    ])

    let reply = try await fixture.set(
      cluster, at: Self.clusterKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == [SettingsGraphError.secretNotOwnItemCode], "\(reply.text)")
  }

  /// A write of the store from another caller than the endpoint is
  /// refused too.
  @Test func aStoreWriteThatNamesAnOtherItemIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-other-store")
    let servers = YAMLValue(
      graphQLMap: Self.httpServers(header: Self.reference(Self.otherServerItem)))

    await #expect(
      throws: SettingsStoreError.secretNotOwnItem(
        keyPath: "tools.mcp.\(Self.serverName).headers.\(Self.headerName)",
        reference: Self.otherServerItem,
        ownItem: SecretItemName.mcpServer(Self.serverName, .header(Self.headerName)))
    ) {
      try await fixture.store.set(servers, at: Self.mcpKeyPath, level: .user, byChildRun: false)
    }
  }

  /// A server whose name holds a `.` owns no item: its reference is refused,
  /// because another server can make the same item name.
  @Test func aServerWithADotInItsNameOwnsNoItem() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-dotted-server")
    let dotted = "\(Self.serverName).header.x"
    let servers: Map = .array([
      .dictionary([
        "name": .string(dotted), "url": .string("https://example.test/mcp"),
        "headers": .dictionary([
          "y": .string(Self.reference(SecretItemName.mcpServer(dotted, .header("y"))))
        ]),
      ])
    ])

    let reply = try await fixture.set(
      servers, at: Self.mcpKeyPath, level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == [SettingsGraphError.secretNotOwnItemCode], "\(reply.text)")
  }

  /// A reference to another item that the file holds already does not stop
  /// a write of another key: the check reads only what the write adds.
  @Test func anOldReferenceInTheFileDoesNotStopAnOtherWrite() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-old-reference")
    try ConfigFileFixture.write(
      "tools:\n  web:\n    apiKeys:\n      tavily: \(Self.reference(Self.otherServerItem))\n",
      in: try fixture.userRoot)

    let reply = try await fixture.set(
      .number(Number(0.7)), at: SettingsGraphFixture.triggerKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  // MARK: - Free item names (D101) and shared items

  /// A write of a free item name passes: a key can name an item that no
  /// other key owns or names.
  @Test func aWriteOfAFreeItemNamePasses() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-free-name")

    let reply = try await fixture.set(
      .string(Self.reference("tavily-api-key")), at: SettingsGraphFixture.tavilyKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// A write that names an item that another key names already is refused.
  @Test func aWriteOfAnItemThatAnotherKeyNamesIsRefused() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-shared-item")
    try await fixture.store.set(
      .string(Self.reference("shared-token")), at: SettingsGraphFixture.tavilyKeyPath,
      level: .user, byChildRun: false)

    let reply = try await fixture.set(
      Self.httpServers(header: Self.reference("shared-token")), at: Self.mcpKeyPath,
      level: SettingsGraphFixture.userLevel, cwd: nil)

    #expect(reply.codes == [SettingsGraphError.secretSharedItemCode], "\(reply.text)")
  }

  // MARK: - args

  /// An argument of an MCP server that holds a token.
  private static let tokenArgument = "--token=ghp-literal-argument-5e9a"

  /// A settings read of the endpoint does not give an argument of an MCP
  /// server: an argument can hold a token (D100 (d)).
  @Test func aReadOfTheEndpointRedactsTheArguments() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-args-endpoint")
    try await fixture.store.set(
      Self.argumentServers, at: Self.mcpKeyPath, level: .user, byChildRun: false)

    let reply = try await fixture.setting(Self.mcpKeyPath, cwd: nil)

    #expect(!reply.text.contains(Self.tokenArgument), "\(reply.text)")
  }

  /// A settings read of the tool does not give an argument of an MCP
  /// server.
  @Test func aReadOfTheToolRedactsTheArguments() async throws {
    let fixture = try SettingsGraphFixture(label: "secret-args-tool")
    try await fixture.store.set(
      Self.argumentServers, at: Self.mcpKeyPath, level: .user, byChildRun: false)

    let reply = try GraphQLReply(
      await SettingsTool(endpoint: fixture.graph, fieldChecks: []).call(
        arguments: GraphQLArguments(
          query: SettingsGraphFixture.settingQuery,
          variables: SettingsGraphFixture.variables(keyPath: Self.mcpKeyPath, cwd: nil))))

    #expect(!reply.text.contains(Self.tokenArgument), "\(reply.text)")
  }

  /// A server list with one stdio server whose `args` hold
  /// ``tokenArgument``.
  private static var argumentServers: YAMLValue {
    .array([
      .dictionary([
        "name": .string(serverName), "command": .string("/usr/local/bin/github-mcp"),
        "args": .array([.string(tokenArgument)]),
      ])
    ])
  }

  // MARK: - The names of the items

  /// The item of a web API key is the name that the app gives it:
  /// `web-<name>` in lowercase.
  @Test func theItemOfAWebKeyIsTheNameOfTheApp() {
    #expect(SecretItemName.webAPIKey(.searxngURL) == "web-searxngurl")
  }

  /// The item of a header of an MCP server is the item of Multitool.
  @Test func theItemOfAnMCPHeaderIsTheItemOfMultitool() {
    #expect(
      SecretItemName.mcpServer(Self.serverName, .header(Self.headerName))
        == "mcp.github.header.Authorization")
  }

  /// The item of a secret of the cluster is `cluster-<key>` in lowercase.
  @Test func theItemOfAClusterSecretIsClusterAndTheKey() {
    #expect(SecretItemName.cluster(.sshKeyPassphrase) == "cluster-sshkeypassphrase")
  }
}
