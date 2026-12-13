import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The settings Trash of the MCP servers (card ^qjhygat): the storage over the settings keeps
/// the records of the Trash in `tools.mcpTrash`, beside `tools.mcp`, and the registry of
/// Multitool moves a server to the Trash, puts it back and empties the Trash through it.
///
/// The header of the server is a `keychain:<name>` reference. A trash, a restore and an empty
/// of the Trash keep the reference as it is, and they never touch the Keychain item.
@Suite struct MCPServerSettingsTrashTests {
  /// The name of the server that goes to the Trash.
  private static let name = "remote"

  /// The header of the secret of the server.
  private static let header = "Authorization"

  /// The reference of the header of the server.
  private static let reference = "keychain:mcp.remote.header.Authorization"

  /// The time of the trash in each test.
  private static let trashTime = Date(timeIntervalSince1970: 1_800_000_000)

  /// The settings store and a registry over the user level, with one http
  /// server whose header is a `keychain:` reference.
  private struct Fixture {
    /// The settings of the fixture.
    let settings: SettingsGraphFixture

    /// The registry over the storage of the user level.
    let registry: MCPServerRegistry

    /// Makes the stores and the registry, and adds the server.
    ///
    /// - Parameters:
    ///   - label: The label of the folders.
    /// - Throws: The error of the add.
    init(_ label: String) async throws {
      settings = try SettingsGraphFixture(label: "mcp-trash-\(label)")
      registry = MCPServerRegistry(
        storage: SettingsMCPServerStorage(store: settings.store), reservedNames: [])
      _ = try await registry.add(
        MCPServerEntry(
          name: MCPServerSettingsTrashTests.name,
          transport: .http(
            url: "https://example.com/mcp",
            headers: [MCPServerSettingsTrashTests.header: MCPServerSettingsTrashTests.reference])))
    }

    /// Moves the server to the Trash.
    ///
    /// - Returns: The record of the Trash.
    /// - Throws: The error of the registry.
    @discardableResult
    func trash() async throws -> TrashedItem<MCPServerEntry> {
      try await registry.trash(
        named: MCPServerSettingsTrashTests.name, at: MCPServerSettingsTrashTests.trashTime)
    }
  }

  /// A trash takes the server out of the live list.
  @Test func aTrashTakesTheServerOutOfTheList() async throws {
    let fixture = try await Fixture("trash")

    try await fixture.trash()

    #expect(try await fixture.registry.list().isEmpty)
  }

  /// A trash keeps the reference of the header in the record.
  @Test func aTrashKeepsTheReferenceInTheRecord() async throws {
    let fixture = try await Fixture("keep")

    let record = try await fixture.trash()

    #expect(record.item.transport == .http(url: "https://example.com/mcp", headers: [Self.header: Self.reference]))
  }

  /// Put Back gives the server back with the same reference.
  @Test func aRestoreGivesTheReferenceBack() async throws {
    let fixture = try await Fixture("restore")
    let record = try await fixture.trash()

    let restored = try await fixture.registry.restore(named: Self.name, trashID: record.trashID)

    #expect(restored.transport == .http(url: "https://example.com/mcp", headers: [Self.header: Self.reference]))
  }

  /// The Trash survives a reload: a new store over the same files reads the record from
  /// `tools.mcpTrash`.
  @Test func theTrashSurvivesAReload() async throws {
    let fixture = try await Fixture("reload")
    let record = try await fixture.trash()

    let reloaded = SettingsStore(
      settingsFolders: fixture.settings.settingsFolders, secretStore: InMemorySecretStore())
    let records = try await SettingsMCPServerStorage(store: reloaded).loadTrash()

    #expect(records.map(\.trashID) == [record.trashID])
  }
}
