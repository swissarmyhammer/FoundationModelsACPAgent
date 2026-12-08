import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The settings Trash of the marketplace list (card ^xpkx32w): the storage
/// over the settings keeps the records of the Trash in
/// `tools.marketplacesTrash`, beside `tools.marketplaces`, and the registry of
/// Marketplaces moves a marketplace to the Trash, puts it back and empties the
/// Trash through it.
@Suite struct MarketplaceSettingsTrashTests {
  /// The marketplace that goes to the Trash.
  private static let trashed = MarketplaceSource("https://example.com/trashed.git")

  /// The marketplace that stays in the list.
  private static let kept = MarketplaceSource("https://example.com/kept.git")

  /// The time of the trash in each test.
  private static let trashTime = Date(timeIntervalSince1970: 1_800_000_000)

  /// The settings store and a registry over its user level, with the list
  /// [``kept``, ``trashed``].
  private struct Fixture {
    /// The settings store.
    let settings: SettingsStoreTests.Fixture

    /// The registry over the storage of the user level.
    let registry: MarketplaceRegistry

    /// Makes the store, writes the list, and makes the registry.
    ///
    /// - Parameter label: The label of the folders.
    /// - Throws: The error of the write.
    init(_ label: String) async throws {
      settings = try SettingsStoreTests.Fixture(label: "marketplace-trash-\(label)")
      try await SettingsMarketplaceSourceStorage(store: settings.store)
        .saveSources([MarketplaceSettingsTrashTests.kept, MarketplaceSettingsTrashTests.trashed])
      registry = MarketplaceRegistry(
        storage: SettingsMarketplaceSourceStorage(store: settings.store))
    }

    /// The id that the registry gives to ``trashed``.
    var trashedID: String {
      get async throws {
        let entries = try await registry.marketplaces()
        return try #require(entries.first { $0.source == MarketplaceSettingsTrashTests.trashed }).id
      }
    }

    /// Moves ``trashed`` to the Trash.
    ///
    /// - Returns: The record of the Trash.
    /// - Throws: The error of the registry.
    func trash() async throws -> MarketplaceTrashEntry {
      try await registry.trash(id: try await trashedID, at: MarketplaceSettingsTrashTests.trashTime)
    }
  }

  /// A trash takes the marketplace out of the list.
  @Test func aTrashTakesTheMarketplaceOutOfTheList() async throws {
    let fixture = try await Fixture("trash")

    _ = try await fixture.trash()

    #expect(try await fixture.registry.marketplaces().map(\.source) == [Self.kept])
  }

  /// A trash keeps one record of the marketplace in the Trash.
  @Test func aTrashKeepsARecordInTheTrash() async throws {
    let fixture = try await Fixture("record")

    _ = try await fixture.trash()
    let records = try await fixture.registry.trashedMarketplaces()

    #expect(records.map(\.entry.source) == [Self.trashed])
  }

  /// Put Back gives the marketplace back to the list at its place.
  @Test func aRestorePutsTheMarketplaceBackAtItsPlace() async throws {
    let fixture = try await Fixture("restore")
    let record = try await fixture.trash()

    _ = try await fixture.registry.restore(id: record.entry.id, trashID: record.trashID)

    let sources = try await fixture.registry.marketplaces().map(\.source)
    #expect(sources == [Self.kept, Self.trashed])
  }

  /// Empty Trash removes the record for good, and the list stays.
  @Test func anEmptyTrashRemovesTheRecord() async throws {
    let fixture = try await Fixture("empty")
    _ = try await fixture.trash()

    _ = try await fixture.registry.emptyTrash()

    #expect(try await fixture.registry.trashedMarketplaces().isEmpty)
  }

  /// The Trash survives a reload: a new store over the same files reads the
  /// record from `tools.marketplacesTrash`.
  @Test func theTrashSurvivesAReload() async throws {
    let fixture = try await Fixture("reload")
    let record = try await fixture.trash()

    let reloaded = SettingsStore(
      settingsFolders: fixture.settings.settingsFolders, secretStore: InMemorySecretStore())
    let records = try await SettingsMarketplaceSourceStorage(store: reloaded).loadTrash()

    #expect(records.map(\.trashID) == [record.trashID])
  }
}
