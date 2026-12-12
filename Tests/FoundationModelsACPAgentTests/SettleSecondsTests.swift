import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The settle period of each session: the key `tools.settleSeconds`, with a
/// default of 6 seconds. No value turns the period off.
@Suite(.closesHarnesses) struct SettleSecondsTests {
  /// A configuration with no key has the default.
  @Test func theDefaultIsSixSeconds() throws {
    let fixture = ConfigurationLoaderTests.Fixture()

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.configuration.tools.settleSeconds == 6)
  }

  /// A layer changes the number.
  @Test func aLayerChangesThePeriod() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig("tools:\n  settleSeconds: 2\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.configuration.tools.settleSeconds == 2)
  }

  /// The project layer wins over the user layer.
  @Test func theProjectLayerWinsOverTheUserLayer() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig("tools:\n  settleSeconds: 2\n", in: fixture.userDirectory)
    fixture.writeConfig("tools:\n  settleSeconds: 9\n", in: fixture.projectDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.configuration.tools.settleSeconds == 9)
  }

  /// A value that would turn the period off, or that is no whole number,
  /// does not load.
  @Test(arguments: ["0", "-1", "never", "1.5"])
  func aValueThatIsNotAPositiveWholeNumberIsRefused(value: String) throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig("tools:\n  settleSeconds: \(value)\n", in: fixture.userDirectory)

    #expect(throws: (any Error).self) { try fixture.makeLoader().load() }
  }

  /// A null reads as no value at this layer, so the default stays.
  @Test func aNullKeepsTheDefault() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig("tools:\n  settleSeconds: null\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.configuration.tools.settleSeconds == 6)
  }

  /// The settle key is not an unknown tool section: the load gives no
  /// warning for it.
  @Test func theKeyGivesNoUnknownSectionWarning() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig("tools:\n  settleSeconds: 2\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader().load()

    #expect(loaded.warnings.isEmpty)
  }

  /// The agent gives the number of the configuration to the sessions it makes.
  @Test func theAgentTakesThePeriodOfItsConfiguration() async throws {
    var configuration = StubProfileConfiguration.configuration
    configuration.tools.settleSeconds = 3

    let agent = try await makeStubAgent(
      name: "settle-seconds",
      cacheDirectory: makeResolvedDirectory(label: "settle-seconds-cache"),
      userDirectory: makeResolvedDirectory(label: "settle-seconds-user"),
      configuration: configuration)

    #expect(agent.inlineSettleGrace == 3)
  }
}
