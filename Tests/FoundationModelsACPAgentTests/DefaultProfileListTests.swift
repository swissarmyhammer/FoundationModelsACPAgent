import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Marketplace
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The default profiles that the agent reads from its marketplace, and the
/// choice of the fallback profile (D203, D226).
///
/// The marketplace states its default profiles in the `defaultProfiles`
/// list of the front matter of its `MARKETPLACE.md`, from the largest to the
/// smallest. The agent has no compiled list. The choice is the first profile
/// of the list whose fit says that it fits, and the last profile of the
/// list when no fit can be read. With no list, there is no choice: the load
/// gives the warning ``ConfigurationWarning/noDefaultProfile(name:choices:)``.
@Suite(.closesHarnesses) struct DefaultProfileListTests {
  /// The default profiles of the fixture marketplace, from the largest to
  /// the smallest.
  private static let names = ProfileMarketplaceFixture.profileNames

  /// The largest default profile of the fixture marketplace.
  private static let largeName = "large"

  /// The default profile between `large` and `small`.
  private static let mediumName = "medium"

  /// The smallest default profile of the fixture marketplace.
  private static let smallName = "small"

  /// A name that the list of a marketplace has and that no profile file of
  /// the marketplace has.
  private static let unknownName = "huge"

  /// The profiles of the fixture marketplace.
  private static let profiles = try! ProfileMarketplaceFixture.profiles()

  /// The choices of a load whose user layer has the profiles of the fixture, under the list that
  /// the agent ships, before the first clone of its marketplace.
  ///
  /// - Parameters:
  ///   - fixture: The folders of the load.
  ///   - userSetsProfile: `true` when the file of the user sets `profile`.
  /// - Returns: The choices.
  private static func choicesOfTheUserLayer(
    of fixture: ConfigurationLoaderTests.Fixture, userSetsProfile: Bool = false
  ) -> ProfileChoices {
    let userFile = ConfigurationLoaderTests.configPath(in: fixture.userDirectory)
    return ProfileChoices(
      defaultMarketplace: ToolsConfiguration.defaultMarketplaceURL, defaults: .notCloned,
      found: ProfileMarketplaceFixture.profileNames,
      marketplacesFile: ProfileChoices.File(path: userFile, setsKey: false),
      profileFile: ProfileChoices.File(path: userFile, setsKey: userSetsProfile))
  }

  /// The dotfolder name of the agents of this suite.
  private static let agentName = "default-profile-choice"

  /// The dotfolder name of the settings folders of the read tests.
  private static let dotfolderName = "default-profile-list"

  /// Makes settings folders whose defaults layer names the fixture
  /// marketplace (the marketplace that the host ships), and whose user
  /// layer holds `userYAML`.
  ///
  /// - Parameters:
  ///   - userYAML: The user-layer `config.yaml`, or `nil` for no file.
  ///   - listing: The listing of the default profiles.
  /// - Returns: The settings folders.
  /// - Throws: The error of a write, or `DotfolderNameError`.
  private static func settingsFolders(
    userYAML: String? = nil, listing: any DefaultProfileListing = FakeDefaultProfileListing.fixture
  ) throws -> SettingsFolders {
    let user = makeResolvedDirectory(label: "DefaultProfileList-user")
    if let userYAML {
      try ConfigFileFixture.write(userYAML, in: user)
    }
    return SettingsFolders(
      name: try DotfolderName(dotfolderName),
      home: AgentHomeFixture.make(label: "DefaultProfileList", synced: user),
      environment: try ProfileMarketplaceFixture.makeDefaultsEnvironment(name: dotfolderName),
      defaultProfileListing: listing)
  }

  /// A listing that records the sources of each read, and gives the list of
  /// the fixture.
  private final class RecordingListing: DefaultProfileListing, Sendable {
    /// The sources of each read.
    let reads = Mutex<[[MarketplaceSource]]>([])

    func defaultProfiles(of sources: [MarketplaceSource], projectRoot: URL?) throws
      -> [ProfileMarketplaceFile]
    {
      reads.withLock { $0.append(sources) }
      return try FakeDefaultProfileListing.fixture.defaultProfiles(of: sources, projectRoot: projectRoot)
    }
  }

  /// A marketplace other than the fixture: a local folder with no files.
  private static var otherMarketplace: MarketplaceSource {
    MarketplaceSource("file://" + makeResolvedDirectory(label: "DefaultProfileList-other").path)
  }

  /// The choice over the fixture list and the fixture profiles.
  ///
  /// - Parameter source: The fit source, or `nil`.
  /// - Returns: The choice.
  private static func choice(using source: (any ProfileFitEstimating)?) async -> String? {
    await SettingsProfileMarketplaces.fallbackName(among: names, using: source, from: profiles)
  }

  // MARK: - The rule over a list

  /// The choice is the first profile of the list that fits.
  @Test func theFirstProfileThatFitsIsTheChoice() async {
    let name = await Self.choice(using: ProfileFitStub(fitting: [Self.mediumName, Self.smallName]))

    #expect(name == Self.mediumName)
  }

  /// Where each profile fits, the choice is the first of the list.
  @Test func whereEachFitsTheFirstIsTheChoice() async {
    let name = await Self.choice(using: ProfileFitStub.allFit)

    #expect(name == Self.largeName)
  }

  /// Where no profile fits, the choice is the last of the list (D203 (d)).
  @Test func whereNoneFitsTheLastIsTheChoice() async {
    let name = await Self.choice(using: ProfileFitStub.noneFit)

    #expect(name == Self.smallName)
  }

  /// With no fit source, the choice is the last of the list (D203 (d)).
  @Test func withNoFitSourceTheLastIsTheChoice() async {
    let name = await Self.choice(using: nil)

    #expect(name == Self.smallName)
  }

  /// In a cancelled task, the choice is the last of the list, also when
  /// each profile fits (D203 (d)).
  @Test func aCancelledChoiceIsTheLast() async {
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await Self.choice(using: ProfileFitStub.allFit)
    }

    #expect(await task.value == Self.smallName)
  }

  /// A profile whose name is not in the list is not a choice.
  @Test func aProfileThatIsNotInTheListIsNotAChoice() async {
    let custom = ProfileDefinition(name: "custom", standard: [StubProfileConfiguration.standardModel])

    let name = await SettingsProfileMarketplaces.fallbackName(
      among: Self.names, using: ProfileFitStub(fitting: ["custom"]), from: [custom])

    #expect(name == Self.smallName)
  }

  /// With no list, there is no choice, also when each profile fits.
  @Test func withNoListThereIsNoChoice() async {
    let name = await SettingsProfileMarketplaces.fallbackName(
      among: [], using: ProfileFitStub.allFit, from: Self.profiles)

    #expect(name == nil)
  }

  // MARK: - The read of the list

  /// The list is the list that the listing gives for the default
  /// marketplace, in its order.
  @Test func theListIsTheListOfTheDefaultMarketplaceInItsOrder() throws {
    let folders = try Self.settingsFolders()

    let names = ProfileLayers(settingsFolders: folders).defaultNames(cwd: nil)

    #expect(names == Self.names)
  }

  /// The listing of the production host reads the `defaultProfiles` list of
  /// the `MARKETPLACE.md` of the default marketplace through
  /// FoundationModelsMarketplaces.
  @Test func theProductionListingReadsTheListOfTheMarketplace() throws {
    let user = makeResolvedDirectory(label: "DefaultProfileList-production-user")
    let folders = SettingsFolders(
      name: try DotfolderName(Self.dotfolderName),
      home: AgentHomeFixture.make(label: "DefaultProfileList-production", synced: user),
      environment: try ProfileMarketplaceFixture.makeDefaultsEnvironment(name: Self.dotfolderName))

    let names = ProfileLayers(settingsFolders: folders).defaultNames(cwd: nil)

    #expect(names == Self.names)
  }

  /// The listing reads one marketplace only: the first marketplace that the
  /// host ships, also when the merged list has an other marketplace.
  @Test func theListingReadsOnlyTheDefaultMarketplace() throws {
    let listing = RecordingListing()
    let other = Self.otherMarketplace
    let folders = try Self.settingsFolders(
      userYAML:
        "tools:\n  marketplaces: [{url: \"\(other.url)\"}, {url: \"\(ProfileMarketplaceFixture.source.url)\"}]\n",
      listing: listing)

    _ = ProfileLayers(settingsFolders: folders).defaultNames(cwd: nil)

    #expect(listing.reads.withLock { $0.map { $0.map(\.url) } } == [[ProfileMarketplaceFixture.source.url]])
  }

  /// The choice reads the list of the default marketplace.
  @Test func theChoiceReadsTheListOfTheDefaultMarketplace() async throws {
    let folders = try Self.settingsFolders()

    let name = await SettingsProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub(fitting: [Self.mediumName, Self.smallName]))

    #expect(name == Self.mediumName)
  }

  /// A default marketplace that states no list gives no choice: the listing
  /// gives none before the first clone, after a first clone that failed (no
  /// network), and for a `MARKETPLACE.md` with no `defaultProfiles` key.
  @Test func aMarketplaceThatStatesNoListGivesNoChoice() async throws {
    let folders = try Self.settingsFolders(listing: FakeDefaultProfileListing([]))

    let name = await SettingsProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == nil)
  }

  /// An empty marketplace list gives no list, thus no choice.
  @Test func anEmptyMarketplaceListGivesNoChoice() async throws {
    let folders = try Self.settingsFolders(userYAML: "tools:\n  marketplaces: []\n")

    let name = await SettingsProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == nil)
  }

  /// A merged list that does not hold the default marketplace gives no
  /// choice, also when an other marketplace is there.
  @Test func aListWithNoDefaultMarketplaceGivesNoChoice() async throws {
    let folders = try Self.settingsFolders(
      userYAML: "tools:\n  marketplaces: [{url: \"\(Self.otherMarketplace.url)\"}]\n")

    let name = await SettingsProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == nil)
  }

  /// A default marketplace that is off gives no choice.
  @Test func aDefaultMarketplaceThatIsOffGivesNoChoice() async throws {
    let folders = try Self.settingsFolders(
      userYAML:
        "tools:\n  marketplaces: [{url: \"\(ProfileMarketplaceFixture.source.url)\", enabled: false}]\n")

    let name = await SettingsProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == nil)
  }

  /// A list that names a profile with no file is an error of the listing.
  @Test func aListWithAnUnknownProfileIsAnError() throws {
    let folders = try Self.settingsFolders(
      listing: FakeDefaultProfileListing([Self.unknownName, Self.smallName], unknownId: Self.unknownName))
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: folders)

    #expect(throws: FakeDefaultProfileListing.UnknownProfile(id: Self.unknownName)) {
      try marketplaces.defaultProfileNames(of: marketplaces.sources(cwd: nil), projectRoot: nil)
    }
  }

  /// A list that names a profile with no file gives no choice: the agent
  /// does not fall back to an other profile of the list.
  @Test func aListWithAnUnknownProfileGivesNoChoice() async throws {
    let folders = try Self.settingsFolders(
      listing: FakeDefaultProfileListing([Self.unknownName, Self.smallName], unknownId: Self.unknownName))

    let name = await SettingsProfileMarketplaces(settingsFolders: folders).fallbackName(
      cwd: nil, using: ProfileFitStub.allFit)

    #expect(name == nil)
  }

  // MARK: - The advice of a marketplace that is there

  /// The folders of a host whose shipped marketplace (the fixture, a local folder that is on this
  /// Mac) is listed and on, and the path of the `config.yaml` of its user.
  ///
  /// - Parameter listing: The listing of the default profiles.
  /// - Returns: The choices of the user level, and the path.
  /// - Throws: The error of a write, or `DotfolderNameError`.
  private static func choicesOfAListedMarketplace(listing: any DefaultProfileListing) throws
    -> (choices: ProfileChoices, userFile: String)
  {
    let folders = try settingsFolders(listing: listing)
    let userFile = ConfigurationLoaderTests.configPath(in: folders.userConfigurationLayer.root)
    return (ProfileLayers(settingsFolders: folders).choices(cwd: nil), userFile)
  }

  /// The marketplace is listed, on and on this Mac, and its `MARKETPLACE.md` states no default
  /// profiles: no step with the marketplace helps, so the advice is the selection of a profile
  /// only, in the file of the user.
  @Test func aClonedMarketplaceWithNoDefaultsAdvisesOnlyTheSelection() throws {
    let (choices, userFile) = try Self.choicesOfAListedMarketplace(listing: FakeDefaultProfileListing([]))

    #expect(choices.defaults == .noneStated)
    #expect(
      choices.cause == "only the marketplace \"\(ProfileMarketplaceFixture.source.url)\" gives default "
        + "profiles, and its MARKETPLACE.md states no \"defaultProfiles\" list")
    #expect(choices.advice == "set \"profile\" in \"\(userFile)\" to one of: large, medium, small")
    #expect(
      ConfigurationDoctor.fix(for: .noDefaultProfile(name: nil, choices: choices)) == choices.advice)
  }

  /// The `defaultProfiles` list of the marketplace names a profile with no file: the cause quotes
  /// the error of the list, and the advice is the selection of a profile only.
  @Test func aDefaultsListThatCannotBeUsedQuotesItsErrorAndAdvisesOnlyTheSelection() throws {
    let (choices, userFile) = try Self.choicesOfAListedMarketplace(
      listing: FakeDefaultProfileListing([Self.unknownName, Self.smallName], unknownId: Self.unknownName))

    let error = String(describing: FakeDefaultProfileListing.UnknownProfile(id: Self.unknownName))
    #expect(choices.defaults == .unusable(message: error))
    #expect(
      choices.cause == "only the marketplace \"\(ProfileMarketplaceFixture.source.url)\" gives default "
        + "profiles, and its \"defaultProfiles\" list cannot be used: \(error)")
    #expect(choices.advice == "set \"profile\" in \"\(userFile)\" to one of: large, medium, small")
  }

  /// LISTED BUT NOT CLONED YET (a first start, or no network): the list that the agent ships is
  /// in effect and right, so the fix changes no list. Its first step is a start with the network
  /// on, and the step that saves a profile names the file of the user by its path.
  @Test func aShippedMarketplaceWithNoCloneAdvisesAStartWithTheNetworkOn() throws {
    let fixture = ConfigurationLoaderTests.Fixture(userProfiles: false)
    let userFile = ConfigurationLoaderTests.configPath(in: fixture.userDirectory)

    let warning = try #require(try fixture.makeLoader(fallbackProfileName: nil).load().warnings.first)

    #expect(
      warning.description == "config.yaml: no profile is selected, and there is no default profile; "
        + "only the marketplace \"\(ToolsConfiguration.defaultMarketplaceURL)\" gives default "
        + "profiles, and this Mac has no copy of it yet")
    #expect(
      ConfigurationDoctor.fix(for: warning) == "start the agent with the network on: it clones the "
        + "marketplace \"\(ToolsConfiguration.defaultMarketplaceURL)\" at its start; or save a "
        + "profile with \"acp-agent profiles save <name> <file>\" (<file> is a YAML profile with a "
        + "\"standard\" list), then set \"profile: <name>\" in \"\(userFile)\"")
  }

  /// The marketplace states its default profiles now, and the agent can load each one: the host
  /// chose its profile before the marketplace was there, so the first step is a new start.
  @Test func aMarketplaceThatStatesItsDefaultsNowAdvisesANewStart() throws {
    let (choices, userFile) = try Self.choicesOfAListedMarketplace(listing: FakeDefaultProfileListing.fixture)

    #expect(choices.defaults == .stated(names: ProfileMarketplaceFixture.profileNames))
    #expect(
      choices.cause == "the marketplace \"\(ProfileMarketplaceFixture.source.url)\" states the default "
        + "profiles large, medium, small now")
    #expect(
      choices.advice == "start the agent again: it then chooses one of the default profiles; or set "
        + "\"profile\" in \"\(userFile)\" to one of: large, medium, small")
  }

  /// The marketplace states a default profile that this agent cannot load: a new start does not
  /// help, so the cause names the profile and the advice is the selection of a profile only.
  @Test func aStatedDefaultThatTheAgentCannotLoadAdvisesOnlyTheSelection() {
    let choices = ProfileChoices(
      defaultMarketplace: ToolsConfiguration.defaultMarketplaceURL,
      defaults: .stated(names: ["large", "small"]), found: ["small"])

    #expect(
      choices.cause == "the marketplace \"\(ToolsConfiguration.defaultMarketplaceURL)\" states the "
        + "default profiles large, small now, and this agent cannot load large")
    #expect(choices.advice == "set \"profile\" in config.yaml to one of: small")
  }

  /// A host that ships no marketplace has no default profile, and no profile is found: the one
  /// step is the full command that saves a profile, then the key that selects it.
  @Test func aHostWithNoShippedMarketplaceAdvisesTheFullSaveCommand() {
    let choices = ProfileChoices(defaultMarketplace: nil, defaults: .noMarketplaceShipped, found: [])

    #expect(choices.cause == "this agent ships no marketplace of default profiles")
    #expect(
      choices.advice == "save a profile with \"acp-agent profiles save <name> <file>\" (<file> is a "
        + "YAML profile with a \"standard\" list), then set \"profile: <name>\" in config.yaml")
  }

  // MARK: - The load

  /// A load with no choice and no `profile` key gives the warning
  /// `noDefaultProfile`.
  @Test func aLoadWithNoChoiceGivesTheNoDefaultProfileWarning() throws {
    let fixture = ConfigurationLoaderTests.Fixture()

    let loaded = try fixture.makeLoader(fallbackProfileName: nil).load()

    #expect(
      loaded.warnings == [.noDefaultProfile(name: nil, choices: Self.choicesOfTheUserLayer(of: fixture))])
  }

  /// A load with no choice and no `profile` key has no profile.
  @Test func aLoadWithNoChoiceHasNoProfile() throws {
    let fixture = ConfigurationLoaderTests.Fixture()

    let loaded = try fixture.makeLoader(fallbackProfileName: nil).load()

    #expect(loaded.configuration.profile.isUnavailable)
  }

  /// A load with no choice of a name that no layer has gives the warning
  /// `noDefaultProfile` with that name.
  @Test func aLoadWithNoChoiceOfAnUnknownNameNamesIt() throws {
    let fixture = ConfigurationLoaderTests.Fixture()
    fixture.writeConfig(
      "profile: \(ConfigurationLoaderTests.unknownProfileName)\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader(fallbackProfileName: nil).load()

    #expect(loaded.warnings == [
      .noDefaultProfile(
        name: ConfigurationLoaderTests.unknownProfileName,
        choices: Self.choicesOfTheUserLayer(of: fixture, userSetsProfile: true))
    ])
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
    fixture.writeConfig("profile: \(Self.smallName)\n", in: fixture.userDirectory)

    let loaded = try fixture.makeLoader(fallbackProfileName: Self.mediumName).load()

    #expect(loaded.configuration.profile.definition?.name == Self.smallName)
  }

  /// The merge of the settings store where no level sets `profile` uses
  /// the profile of the choice of the store.
  @Test func theSettingsStoreUsesItsChoice() async throws {
    let settingsFolders = try SettingsFoldersFixture.make(label: "DefaultProfileChoice-store")
    let store = SettingsStore(
      settingsFolders: settingsFolders, secretStore: InMemorySecretStore(),
      fallbackProfileName: Self.mediumName)

    let merged = try await store.merged(
      for: makeResolvedDirectory(label: "DefaultProfileChoice-store-cwd"))

    #expect(merged.configuration.profile.definition?.name == Self.mediumName)
    await store.stopWatching()
  }

  /// A store with no choice has no fallback profile.
  @Test func aStoreWithNoChoiceHasNoFallbackProfile() throws {
    let settingsFolders = try SettingsFoldersFixture.make(label: "DefaultProfileChoice-nochoice")

    let store = SettingsStore(settingsFolders: settingsFolders, secretStore: InMemorySecretStore())

    #expect(store.fallbackProfileName == nil)
  }

  // MARK: - The composition

  /// The composition with a fit source where only `small` fits starts
  /// with `small`.
  @Test func theCompositionStartsWithTheChoice() async throws {
    let composed = try await composeStubAgent(
      name: Self.agentName, label: "DefaultProfileChoice-compose",
      profileFitSource: ProfileFitStub(fitting: [Self.smallName]))

    #expect(composed.configuration.profile.name == Self.smallName)
  }

  /// The composition gives its choice to the settings store, thus each
  /// session loads with the same choice.
  @Test func theCompositionGivesTheChoiceToTheSessions() async throws {
    let composed = try await composeStubAgent(
      name: Self.agentName, label: "DefaultProfileChoice-compose-store",
      profileFitSource: ProfileFitStub(fitting: [Self.smallName]))

    #expect(composed.agent.settingsStore.fallbackProfileName == Self.smallName)
  }

  /// An agent with no choice of its host chooses with its router: the stub
  /// machine fits `large`.
  @Test func anAgentChoosesWithItsRouter() async throws {
    let agent = try await makeStubAgent(
      name: Self.agentName,
      cacheDirectory: makeResolvedDirectory(label: "DefaultProfileChoice-agent-cache"))

    #expect(agent.settingsStore.fallbackProfileName == Self.largeName)
  }
}
