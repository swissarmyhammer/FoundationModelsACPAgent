import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The choice of the default profile (D203): the largest default profile of
/// the marketplace layer whose fit says that it fits, else `small`. The same
/// choice is the fallback of a `profile` name that no layer has.
@Suite(.closesHarnesses) struct DefaultProfileChoiceTests {
  /// The name of the default profile `medium`.
  private static let mediumName = "medium"

  /// The default profiles of the fixture marketplace.
  private static let profiles = try! ProfileMarketplaceFixture.profiles()

  /// The dotfolder name of the agents of this suite.
  private static let agentName = "default-profile-choice"

  /// Where only `small` fits, the choice is `small`.
  @Test func onlySmallFitsSelectsSmall() async {
    let name = await DefaultProfiles.fallbackName(
      using: ProfileFitStub(fitting: [DefaultProfiles.smallestName]), from: Self.profiles)

    #expect(name == DefaultProfiles.smallestName)
  }

  /// Where `medium` and `small` fit, the choice is `medium`.
  @Test func mediumAndSmallFitSelectsMedium() async {
    let name = await DefaultProfiles.fallbackName(
      using: ProfileFitStub(fitting: [Self.mediumName, DefaultProfiles.smallestName]), from: Self.profiles)

    #expect(name == Self.mediumName)
  }

  /// Where each profile fits, the choice is the first name, `large`.
  @Test func eachFitSelectsTheLargest() async {
    let name = await DefaultProfiles.fallbackName(
      using: ProfileFitStub.allFit, from: Self.profiles)

    #expect(name == DefaultProfiles.names.first)
  }

  /// Where the source fails for each profile, the choice is `small`.
  @Test func aFailedSourceSelectsSmall() async {
    let name = await DefaultProfiles.fallbackName(
      using: ProfileFitStub.noneFit, from: Self.profiles)

    #expect(name == DefaultProfiles.smallestName)
  }

  /// With no source, no fit can be read, and the choice is `small`.
  @Test func noSourceSelectsSmall() async {
    let name = await DefaultProfiles.fallbackName(
      using: nil, from: Self.profiles)

    #expect(name == DefaultProfiles.smallestName)
  }

  /// With no default profile in the marketplace layer, the choice is
  /// `small`, also when each profile fits (D203 (d)).
  @Test func noMarketplaceProfileSelectsSmall() async {
    let name = await DefaultProfiles.fallbackName(using: ProfileFitStub.allFit, from: [])

    #expect(name == DefaultProfiles.smallestName)
  }

  /// A profile of the marketplace layer whose name is not a default name is
  /// not a choice.
  @Test func aProfileWithAnOtherNameIsNotAChoice() async {
    let name = await DefaultProfiles.fallbackName(
      using: ProfileFitStub.allFit, from: [ProfileDefinition(name: "custom", standard: [StubProfileConfiguration.standardModel])])

    #expect(name == DefaultProfiles.smallestName)
  }

  /// In a cancelled task, the choice is `small`, also when each profile
  /// fits.
  @Test func aCancelledChoiceSelectsSmall() async {
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await DefaultProfiles.fallbackName(
      using: ProfileFitStub.allFit, from: Self.profiles)
    }

    #expect(await task.value == DefaultProfiles.smallestName)
  }

  /// A load where no layer sets `profile` uses the profile of the choice,
  /// and the configuration names it.
  @Test func aLoadWithNoProfileKeyUsesTheChoice() throws {
    let fixture = ConfigurationLoaderTests.Fixture()

    let loaded = try fixture.makeLoader(fallbackProfileName: Self.mediumName).load()

    #expect(loaded.configuration.profile.name == Self.mediumName)
  }

  /// A load where no layer sets `profile` reads the profile file of the
  /// choice.
  @Test func aLoadWithNoProfileKeyReadsTheProfileOfTheChoice() throws {
    let fixture = ConfigurationLoaderTests.Fixture()

    let loaded = try fixture.makeLoader(fallbackProfileName: Self.mediumName).load()

    #expect(loaded.configuration.profile.definition?.name == Self.mediumName)
  }

  /// A load of a name that no layer has uses the profile of the choice.
  @Test func anUnknownNameUsesTheChoice() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "profile: \(ConfigurationLoaderTests.unknownProfileName)\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader(fallbackProfileName: Self.mediumName).load()

    #expect(loaded.configuration.profile.definition?.name == Self.mediumName)
  }

  /// A load where a layer sets `profile` keeps that profile.
  @Test func aProfileKeyWinsOverTheChoice() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig("profile: \(DefaultProfiles.smallestName)\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader(fallbackProfileName: Self.mediumName).load()

    #expect(loaded.configuration.profile.definition?.name == DefaultProfiles.smallestName)
  }

  /// The merge of the settings store where no level sets `profile` uses
  /// the profile of the choice of the store.
  @Test func theSettingsStoreUsesItsChoice() async throws {
    let settingsFolders = try SettingsFoldersFixture.make(label: "DefaultProfileChoice-store")
    let store = SettingsStore(
      settingsFolders: settingsFolders, secretStore: InMemorySecretStore(),
      fallbackProfileName: Self.mediumName)
    // No agent owns the store: the trait ends its watch of the user level after the test.
    HarnessRegistry.current?.endAfterTheTest(store)

    let merged = try await store.merged(
      for: makeResolvedDirectory(label: "DefaultProfileChoice-store-cwd"))

    #expect(merged.configuration.profile.definition?.name == Self.mediumName)
  }

  /// The composition with a fit source where only `small` fits starts
  /// with `small`.
  @Test func theCompositionStartsWithTheChoice() async throws {
    let composed = try await composeStubAgent(
      name: Self.agentName, label: "DefaultProfileChoice-compose",
      profileFitSource: ProfileFitStub(fitting: [DefaultProfiles.smallestName]))

    #expect(composed.configuration.profile.name == DefaultProfiles.smallestName)
  }

  /// The composition gives its choice to the settings store, thus each
  /// session loads with the same choice.
  @Test func theCompositionGivesTheChoiceToTheSessions() async throws {
    let composed = try await composeStubAgent(
      name: Self.agentName, label: "DefaultProfileChoice-compose-store",
      profileFitSource: ProfileFitStub(fitting: [DefaultProfiles.smallestName]))

    #expect(composed.agent.settingsStore.fallbackProfileName == DefaultProfiles.smallestName)
  }

  /// An agent with no choice of its host chooses with its router: the stub
  /// machine fits `large`.
  @Test func anAgentChoosesWithItsRouter() async throws {
    let agent = try await makeStubAgent(
      name: Self.agentName,
      cacheDirectory: makeResolvedDirectory(label: "DefaultProfileChoice-agent-cache"))

    #expect(agent.settingsStore.fallbackProfileName == DefaultProfiles.names.first)
  }

  /// A store with no choice uses `small`, the choice when no fit can be
  /// read.
  @Test func aStoreWithNoChoiceUsesSmall() throws {
    let settingsFolders = try SettingsFoldersFixture.make(label: "DefaultProfileChoice-nochoice")

    let store = SettingsStore(settingsFolders: settingsFolders, secretStore: InMemorySecretStore())

    #expect(store.fallbackProfileName == DefaultProfiles.smallestName)
  }
}
