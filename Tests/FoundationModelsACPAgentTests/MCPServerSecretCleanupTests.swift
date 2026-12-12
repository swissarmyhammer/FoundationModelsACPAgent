import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The storage port of the MCP server registry keeps the secret store in
/// step with `tools.mcp` (D101): an item of the MCP scheme
/// (`mcp.<server>.header.<n>`, `mcp.<server>.env.<n>`) that no server uses
/// after a change is deleted, and a rename moves the items of the server. A
/// server goes for good only through the Trash: a trash, then an empty.
@Suite struct MCPServerSecretCleanupTests {
  /// A registry over a fresh user settings file and the given store.
  ///
  /// - Parameters:
  ///   - label: The label of the fixture.
  ///   - secrets: The secret store.
  ///   - userYAML: The text of the user settings file before the registry
  ///     reads it, or `nil` (the default) for no file.
  /// - Returns: The registry and the storage.
  private static func registry(
    label: String, secrets: InMemoryWritableSecretStore, userYAML: String? = nil
  ) throws -> (MCPServerRegistry, SettingsMCPServerStorage) {
    let fixture = try SettingsGraphFixture(label: label)
    if let userYAML {
      try ConfigFileFixture.write(userYAML, in: try fixture.userRoot)
    }
    let storage = SettingsMCPServerStorage(store: fixture.store, secrets: secrets)
    let registry = MCPServerRegistry(
      storage: storage, reservedNames: [], secrets: AgentMCPServerSecrets(writer: secrets))
    return (registry, storage)
  }

  /// Moves a server to the Trash and empties the Trash: the only way to
  /// delete a server for good.
  ///
  /// - Parameters:
  ///   - name: The name of the server.
  ///   - registry: The registry.
  /// - Throws: The error of the registry.
  private static func trashForGood(_ name: String, in registry: MCPServerRegistry) async throws {
    try await registry.trash(named: name, at: Date(timeIntervalSince1970: 0))
    try await registry.emptyTrash()
  }

  /// An http server with no header.
  private static func http(_ name: String) -> MCPServerEntry {
    MCPServerEntry(name: name, transport: .http(url: "https://example.com/mcp", headers: [:]))
  }

  /// A stdio server with no env.
  private static func stdio(_ name: String) -> MCPServerEntry {
    MCPServerEntry(name: name, transport: .stdio(command: "/usr/bin/true", args: [], env: [:]))
  }

  /// A trash and an empty of the Trash delete the items of the server, and
  /// keep the items of the other servers.
  @Test func anEmptyTrashDeletesTheItemsOfTheServer() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, _) = try Self.registry(label: "mcp-cleanup-remove", secrets: secrets)
    try await registry.add(Self.http("remote"), secrets: [.header("Authorization"): "t1"])
    try await registry.add(Self.stdio("local"), secrets: [.env("TOKEN"): "t2"])

    try await Self.trashForGood("remote", in: registry)

    #expect(try secrets.value(forReference: "mcp.remote.header.Authorization") == nil)
    #expect(try secrets.value(forReference: "mcp.local.env.TOKEN") == "t2")
  }

  /// An update that drops a header deletes its item.
  @Test func anUpdateThatDropsASecretDeletesItsItem() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, _) = try Self.registry(label: "mcp-cleanup-drop", secrets: secrets)
    try await registry.add(
      Self.http("remote"), secrets: [.header("Authorization"): "t1", .header("X-Key"): "k1"])

    try await registry.update(
      named: "remote",
      with: MCPServerUpdate(headers: ["Authorization": "keychain:mcp.remote.header.Authorization"]))

    #expect(try secrets.value(forReference: "mcp.remote.header.Authorization") == "t1")
    #expect(try secrets.value(forReference: "mcp.remote.header.X-Key") == nil)
  }

  /// An update that replaces a secret with a plain value deletes the item.
  @Test func anUpdateThatReplacesASecretWithAPlainValueDeletesItsItem() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, _) = try Self.registry(label: "mcp-cleanup-plain", secrets: secrets)
    try await registry.add(Self.stdio("local"), secrets: [.env("TOKEN"): "t2"])

    try await registry.update(named: "local", with: MCPServerUpdate(env: ["TOKEN": "plain"]))

    #expect(try secrets.value(forReference: "mcp.local.env.TOKEN") == nil)
  }

  /// A rename moves each item to the name of the new server, and the entry
  /// holds the new reference.
  @Test func aRenameMovesTheItems() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, storage) = try Self.registry(label: "mcp-cleanup-rename", secrets: secrets)
    try await registry.add(Self.http("remote"), secrets: [.header("Authorization"): "t1"])

    try await registry.update(named: "remote", with: MCPServerUpdate(name: "cloud"))

    #expect(try secrets.value(forReference: "mcp.remote.header.Authorization") == nil)
    #expect(try secrets.value(forReference: "mcp.cloud.header.Authorization") == "t1")
    let saved = try await storage.loadServers()
    #expect(
      saved.first?.transport
        == .http(
          url: "https://example.com/mcp",
          headers: ["Authorization": "keychain:mcp.cloud.header.Authorization"]))
  }

  /// A rename with a new value for one key keeps the new value, and moves
  /// the other key.
  @Test func aRenameWithANewSecretKeepsTheNewValue() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, _) = try Self.registry(label: "mcp-cleanup-rename-new", secrets: secrets)
    try await registry.add(
      Self.http("remote"), secrets: [.header("Authorization"): "t1", .header("X-Key"): "k1"])

    try await registry.update(
      named: "remote", with: MCPServerUpdate(name: "cloud"), secrets: [.header("Authorization"): "t9"])

    #expect(try secrets.value(forReference: "mcp.cloud.header.Authorization") == "t9")
    #expect(try secrets.value(forReference: "mcp.cloud.header.X-Key") == "k1")
    #expect(try secrets.value(forReference: "mcp.remote.header.Authorization") == nil)
    #expect(try secrets.value(forReference: "mcp.remote.header.X-Key") == nil)
  }

  /// A reference out of the MCP scheme is never deleted: the user owns it.
  /// A write cannot add such a reference (card ^42v3rrv), thus an old file
  /// holds it.
  @Test func aReferenceOutOfTheSchemeIsKept() async throws {
    let secrets = InMemoryWritableSecretStore(["github.token": "g1"])
    let (registry, _) = try Self.registry(
      label: "mcp-cleanup-foreign", secrets: secrets,
      userYAML: """
        tools:
          mcp:
            - name: remote
              url: https://example.com/mcp
              headers:
                Authorization: keychain:github.token
        """)

    try await Self.trashForGood("remote", in: registry)

    #expect(try secrets.value(forReference: "github.token") == "g1")
  }

  /// An item that another server still uses is kept.
  /// A write cannot add a reference to the item of an other server (card
  /// ^42v3rrv), thus an old file holds it.
  @Test func anItemThatAnotherServerUsesIsKept() async throws {
    let secrets = InMemoryWritableSecretStore(["mcp.remote.header.Authorization": "t1"])
    let (registry, _) = try Self.registry(
      label: "mcp-cleanup-shared", secrets: secrets,
      userYAML: """
        tools:
          mcp:
            - name: remote
              url: https://example.com/mcp
              headers:
                Authorization: keychain:mcp.remote.header.Authorization
            - name: mirror
              url: https://example.com/mirror
              headers:
                Authorization: keychain:mcp.remote.header.Authorization
        """)

    try await registry.update(named: "remote", with: MCPServerUpdate(headers: [:]))

    #expect(try secrets.value(forReference: "mcp.remote.header.Authorization") == "t1")
  }

  /// A new server that names the item of a live server keeps that reference: the save copies no
  /// value into an item of the new server, and the item of the live server stays.
  @Test func aServerThatNamesTheItemOfALiveServerKeepsTheReference() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, _) = try Self.registry(label: "mcp-cleanup-copy-live", secrets: secrets)
    try await registry.add(Self.http("remote"), secrets: [.header("Authorization"): "t1"])

    try await registry.add(
      MCPServerEntry(
        name: "mirror",
        transport: .http(
          url: "https://example.com/mirror",
          headers: ["Authorization": "keychain:mcp.remote.header.Authorization"])))

    #expect(try secrets.value(forReference: "mcp.mirror.header.Authorization") == nil)
    #expect(try secrets.value(forReference: "mcp.remote.header.Authorization") == "t1")
  }

  /// A new server that names the item of a record that stays in the Trash keeps that reference:
  /// the save does not copy the value of the record into an item of the new server.
  @Test func aServerThatNamesTheItemOfATrashRecordKeepsTheReference() async throws {
    let secrets = InMemoryWritableSecretStore()
    let (registry, storage) = try Self.registry(label: "mcp-cleanup-copy-trash", secrets: secrets)
    try await registry.add(Self.http("remote"), secrets: [.header("Authorization"): "t1"])
    try await registry.trash(named: "remote", at: Date(timeIntervalSince1970: 0))
    let record = try #require(try await storage.loadTrash().first)
    let item = MCPSecretKey.header("Authorization").keychainItemName(
      server: SettingsMCPServerStorage.trashOwner(of: record.trashID))

    try await registry.add(
      MCPServerEntry(
        name: "thief",
        transport: .http(
          url: "https://example.com/thief", headers: ["Authorization": "keychain:\(item)"])))

    #expect(try secrets.value(forReference: "mcp.thief.header.Authorization") == nil)
    #expect(try secrets.value(forReference: item) == "t1")
  }

  /// The writer deletes a value, and a delete of a missing value is not an
  /// error.
  @Test func theWriterDeletesAValue() throws {
    let secrets = InMemoryWritableSecretStore(["a": "1"])

    try secrets.removeValue(forReference: "a")
    try secrets.removeValue(forReference: "a")

    #expect(try secrets.value(forReference: "a") == nil)
  }
}
