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
/// A secret of a trashed server moves to an item of its trash id
/// (`mcp.trash.<trashID>.header.<n>`), so a new live server of the same name never reads it,
/// and a restore moves it back.
@Suite struct MCPServerSettingsTrashTests {
  /// The name of the server that goes to the Trash.
  private static let name = "remote"

  /// The header of the secret of the server.
  private static let header = "Authorization"

  /// The value of the secret.
  private static let secret = "t1"

  /// The item of the secret under the live name of the server.
  private static let liveItem = "mcp.remote.header.Authorization"

  /// The time of the trash in each test.
  private static let trashTime = Date(timeIntervalSince1970: 1_800_000_000)

  /// The settings store, the secret store and a registry over the user level, with one http
  /// server whose header is a secret.
  private struct Fixture {
    /// The settings of the fixture.
    let settings: SettingsGraphFixture

    /// The secret store.
    let secrets: InMemoryWritableSecretStore

    /// The registry over the storage of the user level.
    let registry: MCPServerRegistry

    /// Makes the stores and the registry, and adds the server.
    ///
    /// - Parameters:
    ///   - label: The label of the folders.
    ///   - isChildRun: Tells the storage if a call runs in a child agent run.
    /// - Throws: The error of the add.
    init(_ label: String, isChildRun: @escaping @Sendable () -> Bool = { false }) async throws {
      settings = try SettingsGraphFixture(label: "mcp-trash-\(label)")
      secrets = InMemoryWritableSecretStore()
      registry = MCPServerRegistry(
        storage: SettingsMCPServerStorage(
          store: settings.store, secrets: secrets, isChildRun: isChildRun),
        reservedNames: [], secrets: AgentMCPServerSecrets(writer: secrets))
      _ = try await registry.add(
        MCPServerEntry(
          name: MCPServerSettingsTrashTests.name,
          transport: .http(url: "https://example.com/mcp", headers: [:])),
        secrets: [.header(MCPServerSettingsTrashTests.header): MCPServerSettingsTrashTests.secret])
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

    /// The item of the secret of a record of the Trash.
    ///
    /// - Parameter record: The record.
    /// - Returns: The item name.
    static func trashItem(of record: TrashedItem<MCPServerEntry>) -> String {
      "mcp.trash.\(record.trashID).header.\(MCPServerSettingsTrashTests.header)"
    }
  }

  /// A trash takes the server out of the live list.
  @Test func aTrashTakesTheServerOutOfTheList() async throws {
    let fixture = try await Fixture("trash")

    try await fixture.trash()

    #expect(try await fixture.registry.list().isEmpty)
  }

  /// A trash keeps the secret of the server, under an item of its trash id.
  @Test func aTrashKeepsTheSecretUnderItsTrashID() async throws {
    let fixture = try await Fixture("keep")

    let record = try await fixture.trash()

    #expect(try fixture.secrets.value(forReference: Fixture.trashItem(of: record)) == Self.secret)
  }

  /// After a trash, no secret stays readable under the live name of the server.
  @Test func aTrashLeavesNoSecretUnderTheLiveName() async throws {
    let fixture = try await Fixture("live-name")

    try await fixture.trash()

    #expect(try fixture.secrets.value(forReference: Self.liveItem) == nil)
  }

  /// A new live server of the same name does not read the secret of the trashed server.
  @Test func aNewServerOfTheSameNameDoesNotSeeTheTrashedSecret() async throws {
    let fixture = try await Fixture("same-name")
    try await fixture.trash()

    let reference = MCPSecretKey.header(Self.header).keychainReference(server: Self.name)
    _ = try await fixture.registry.add(
      MCPServerEntry(
        name: Self.name,
        transport: .http(url: "https://example.com/other", headers: [Self.header: reference])))

    #expect(try fixture.secrets.value(forReference: Self.liveItem) == nil)
  }

  /// Put Back gives the secret back under the live name of the server.
  @Test func aRestoreGivesTheSecretBack() async throws {
    let fixture = try await Fixture("restore")
    let record = try await fixture.trash()

    _ = try await fixture.registry.restore(named: Self.name, trashID: record.trashID)

    #expect(try fixture.secrets.value(forReference: Self.liveItem) == Self.secret)
  }

  /// Empty Trash deletes the secret of the record.
  @Test func anEmptyTrashDeletesTheSecret() async throws {
    let fixture = try await Fixture("empty")
    let record = try await fixture.trash()

    try await fixture.registry.emptyTrash()

    #expect(try fixture.secrets.value(forReference: Fixture.trashItem(of: record)) == nil)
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

  /// A child agent run cannot move a server to the Trash: the MCP servers are configuration
  /// of the user.
  @Test func aChildRunCannotTrashAServer() async throws {
    let fixture = try await Fixture("child", isChildRun: { true })

    await #expect(throws: MCPServerChangeRefusal.childRun) {
      try await fixture.trash()
    }
  }
}
