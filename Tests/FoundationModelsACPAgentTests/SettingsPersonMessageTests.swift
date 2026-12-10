import Foundation
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The refusals of the secrets and of the MCP Trash on the `settings` endpoint give a message
/// for a person (card ^vvk4y3h): one sentence that tells what happened, with no key path and no
/// Keychain item name. The text for a model is the correction of the error, which names the key
/// paths.
@Suite struct SettingsPersonMessageTests {
  /// The viewer of a call of a person: the app of the user through the endpoint.
  private static let person = GraphQLViewer(clientId: "app-of-the-user")

  /// The name of the MCP server of the tests.
  private static let serverName = "github"

  /// The header of the server that holds the token.
  private static let headerName = "Authorization"

  /// The key path of the MCP server list.
  private static let mcpKeyPath = ["tools", "mcp"]

  /// The key path of the Trash of the MCP servers.
  private static let mcpTrashKeyPath = ["tools", "mcpTrash"]

  /// An item name that two keys name in the shared item tests.
  private static let sharedItem = "shared-token"

  /// The dotted key path of the Tavily key.
  private static let tavilyKeyPath = "tools.web.apiKeys.tavily"

  /// The dotted key path of the header of the MCP server.
  private static let headerKeyPath = "tools.mcp.github.headers.Authorization"

  /// The texts that tell a key path or a Keychain item name, which a person does not read.
  private static let keyAndItemTexts = ["tools.", ConfiguredSecret.referencePrefix]

  /// Tells if the first message of a response names no key path and no Keychain item.
  ///
  /// - Parameter reply: The response.
  /// - Returns: `true` when the first message holds no text of ``keyAndItemTexts``.
  private static func messageNamesNoKeyOrItem(_ reply: GraphQLReply) -> Bool {
    let message = reply.messages.first ?? ""
    return !keyAndItemTexts.contains { message.contains($0) }
  }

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

  /// Sets one value at the user level through the endpoint for a person.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - value: The new value.
  ///   - keyPath: The key path.
  /// - Returns: The response.
  /// - Throws: The fault of the endpoint, or a failed requirement when the response is not a
  ///   JSON object.
  private static func personSet(_ fixture: SettingsGraphFixture, _ value: Map, at keyPath: [String])
    async throws -> GraphQLReply
  {
    var variables = SettingsGraphFixture.variables(keyPath: keyPath, cwd: nil)
    variables["value"] = value
    variables["level"] = .string(SettingsGraphFixture.userLevel)
    return try GraphQLReply(
      await fixture.graph.execute(
        query: SettingsGraphFixture.setMutation, variables: variables, operationName: nil,
        viewer: person))
  }

  // MARK: - SECRET_NEEDS_REFERENCE

  /// A person writes a literal value to a secret key.
  ///
  /// - Returns: The response.
  /// - Throws: What ``personSet(_:_:at:)`` throws.
  private static func literalSecretReply() async throws -> GraphQLReply {
    let fixture = try SettingsGraphFixture(label: "person-message-literal")
    return try await personSet(
      fixture, .string("literal-tavily-key-3c8e"), at: SettingsGraphFixture.tavilyKeyPath)
  }

  /// A literal value of a secret key gives `SECRET_NEEDS_REFERENCE`.
  @Test func aLiteralSecretGivesItsCode() async throws {
    #expect(try await Self.literalSecretReply().codes.first == "SECRET_NEEDS_REFERENCE")
  }

  /// A literal value of a secret key gives the message for a person.
  @Test func aLiteralSecretGivesThePersonMessage() async throws {
    #expect(
      try await Self.literalSecretReply().messages.first
        == "This secret must be a reference to a Keychain item.")
  }

  /// The message of a literal secret names no key path and no Keychain item.
  @Test func aLiteralSecretMessageNamesNoKeyOrItem() async throws {
    #expect(Self.messageNamesNoKeyOrItem(try await Self.literalSecretReply()))
  }

  /// The correction of a literal secret names the key path.
  @Test func aLiteralSecretCorrectionNamesTheKeyPath() async throws {
    #expect(
      try await Self.literalSecretReply().corrections.first?.contains(Self.tavilyKeyPath) == true)
  }

  // MARK: - SECRET_NOT_OWN_ITEM

  /// A person writes a reference to the own item of an MCP server to a web API key.
  ///
  /// - Returns: The response.
  /// - Throws: What ``personSet(_:_:at:)`` throws.
  private static func notOwnItemReply() async throws -> GraphQLReply {
    let fixture = try SettingsGraphFixture(label: "person-message-not-own")
    let item = SecretItemName.mcpServer(serverName, .header(headerName))
    return try await personSet(
      fixture, .string(reference(item)), at: SettingsGraphFixture.tavilyKeyPath)
  }

  /// A reference to the own item of another key gives `SECRET_NOT_OWN_ITEM`.
  @Test func theOwnItemOfAnotherKeyGivesItsCode() async throws {
    #expect(try await Self.notOwnItemReply().codes.first == "SECRET_NOT_OWN_ITEM")
  }

  /// A reference to the own item of another key gives the message for a person.
  @Test func theOwnItemOfAnotherKeyGivesThePersonMessage() async throws {
    #expect(
      try await Self.notOwnItemReply().messages.first
        == "This secret names the Keychain item of another setting.")
  }

  /// The message of a reference to the own item of another key names no key path and no
  /// Keychain item.
  @Test func theOwnItemOfAnotherKeyMessageNamesNoKeyOrItem() async throws {
    #expect(Self.messageNamesNoKeyOrItem(try await Self.notOwnItemReply()))
  }

  /// The correction of a reference to the own item of another key names the key path.
  @Test func theOwnItemOfAnotherKeyCorrectionNamesTheKeyPath() async throws {
    #expect(
      try await Self.notOwnItemReply().corrections.first?.contains(Self.tavilyKeyPath) == true)
  }

  // MARK: - SECRET_SHARED_ITEM

  /// A person writes a header reference to an item that the Tavily key names already.
  ///
  /// - Returns: The response.
  /// - Throws: What ``personSet(_:_:at:)`` throws, or the error of the first write.
  private static func sharedItemReply() async throws -> GraphQLReply {
    let fixture = try SettingsGraphFixture(label: "person-message-shared")
    try await fixture.store.set(
      .string(reference(sharedItem)), at: SettingsGraphFixture.tavilyKeyPath, level: .user,
      byChildRun: false)
    return try await personSet(
      fixture, httpServers(header: reference(sharedItem)), at: mcpKeyPath)
  }

  /// A reference to an item that another key names gives `SECRET_SHARED_ITEM`.
  @Test func anItemOfTwoKeysGivesItsCode() async throws {
    #expect(try await Self.sharedItemReply().codes.first == "SECRET_SHARED_ITEM")
  }

  /// A reference to an item that another key names gives the message for a person.
  @Test func anItemOfTwoKeysGivesThePersonMessage() async throws {
    #expect(
      try await Self.sharedItemReply().messages.first
        == "Two settings name the same Keychain item.")
  }

  /// The message of a reference to an item that another key names names no key path and no
  /// Keychain item.
  @Test func anItemOfTwoKeysMessageNamesNoKeyOrItem() async throws {
    #expect(Self.messageNamesNoKeyOrItem(try await Self.sharedItemReply()))
  }

  /// The correction of a reference to an item that another key names names the two keys.
  @Test func anItemOfTwoKeysCorrectionNamesTheTwoKeyPaths() async throws {
    let correction = try await Self.sharedItemReply().corrections.first ?? ""
    #expect([Self.headerKeyPath, Self.tavilyKeyPath].allSatisfy { correction.contains($0) })
  }

  // MARK: - MCP_TRASH_READ_ONLY

  /// A person writes the Trash of the MCP servers through the settings.
  ///
  /// - Returns: The response.
  /// - Throws: What ``personSet(_:_:at:)`` throws.
  private static func trashWriteReply() async throws -> GraphQLReply {
    let fixture = try SettingsGraphFixture(label: "person-message-trash")
    return try await personSet(fixture, .array([]), at: mcpTrashKeyPath)
  }

  /// A write of the MCP Trash gives `MCP_TRASH_READ_ONLY`.
  @Test func aWriteOfTheMCPTrashGivesItsCode() async throws {
    #expect(try await Self.trashWriteReply().codes.first == "MCP_TRASH_READ_ONLY")
  }

  /// A write of the MCP Trash gives the message for a person.
  @Test func aWriteOfTheMCPTrashGivesThePersonMessage() async throws {
    #expect(
      try await Self.trashWriteReply().messages.first
        == "The MCP Trash changes only through the MCP servers.")
  }

  /// The message of a write of the MCP Trash names no key path.
  @Test func aWriteOfTheMCPTrashMessageNamesNoKeyOrItem() async throws {
    #expect(Self.messageNamesNoKeyOrItem(try await Self.trashWriteReply()))
  }

  /// The correction of a write of the MCP Trash names the key path.
  @Test func aWriteOfTheMCPTrashCorrectionNamesTheKeyPath() async throws {
    #expect(
      try await Self.trashWriteReply().corrections.first?.contains("tools.mcpTrash") == true)
  }
}
