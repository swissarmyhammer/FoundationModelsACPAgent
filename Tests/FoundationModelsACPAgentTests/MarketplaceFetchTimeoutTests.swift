import Foundation
import Testing

@testable import FoundationModelsACPAgent

/// The time limit of a fetch of a marketplace: the key
/// `tools.marketplaceFetchTimeoutSeconds`, with a default of 60 seconds. No
/// value turns the limit off.
@Suite(.closesHarnesses) struct MarketplaceFetchTimeoutTests {
  /// A configuration with no key has the default.
  @Test func theDefaultIsSixtySeconds() throws {
    let fixture = ConfigurationLoaderTests.Fixture()

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.configuration.tools.marketplaceFetchTimeoutSeconds == 60)
  }

  /// A layer changes the number, and the list of the marketplaces carries it
  /// to each store.
  @Test func aLayerChangesTheLimit() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "tools:\n  marketplaceFetchTimeoutSeconds: 5\n", in: fixture.userDirectory)

    let loader = try fixture.makeLoader()

    let loaded = try loader.load()
    #expect(loaded.configuration.tools.marketplaceFetchTimeoutSeconds == 5)
    let list = try loader.marketplaceList()
    #expect(list.fetchTimeout == .seconds(5))
  }

  /// A value that would turn the limit off, or that is no whole number, does
  /// not load.
  @Test(arguments: ["0", "-1", "null", "never", "1.5"])
  func aValueThatIsNotAPositiveWholeNumberIsRefused(value: String) throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "tools:\n  marketplaceFetchTimeoutSeconds: \(value)\n", in: fixture.userDirectory)

    if value == "null" {
      // A null reads as no value at this layer, so the default stays.
      let loaded = try fixture.makeLoader().load()
      #expect(loaded.configuration.tools.marketplaceFetchTimeoutSeconds == 60)
    } else {
      #expect(throws: (any Error).self) { try fixture.makeLoader().load() }
    }
  }
}
