import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// `ConfigurationDoctor` (cli-plan.md §5.12, row 1): the configuration
/// loads, every loader warning is listed, and each layer path of §5.10 is
/// reported as it stands on disk.
///
/// Each test drives the component over a throwaway two-layer stack, so no
/// test reads the real home directory.
struct ConfigurationDoctorTests {
  // MARK: - Constants

  /// The permissions of a layer directory that cannot be read.
  private static let unreadablePermissions = NSNumber(value: 0o000)

  /// A top-level section no schema section is named after.
  private static let unknownSectionName = "surprise"

  /// A key the `compaction` section does not decode.
  private static let unknownKeyName = "loudness"

  /// The command a permission fix names.
  private static let permissionCommand = "chmod"

  /// The command a load failure names.
  private static let loadFixCommand = "config show"

  /// The reference name of the secret reference cases.
  private static let referenceName = "web-tavily"

  /// The value that the store of the secret reference cases holds.
  private static let referenceValue = "doctor-secret-value-5e2b17"

  /// The dotted key path of the Tavily key.
  private static let referenceKeyPath = "tools.web.apiKeys.tavily"

  /// A project `config.yaml` that sets the Tavily key as a reference.
  private static let referenceYAML =
    "tools:\n  web:\n    apiKeys:\n      tavily: keychain:\(referenceName)\n"

  /// A `config.yaml` with the marketplace list at the old name of its key.
  private static let oldMarketplacesYAML = "tools:\n  skills:\n    marketplaces: []\n"

  /// The text of the warning for a reference with no item.
  private static let noItemText = "has no item"

  /// The text of the warning for a reference whose lookup failed.
  private static let lookupFailedText = "could not read"

  /// The text of the fix for a reference with no item.
  private static let addItemFixText = "add an item"

  // MARK: - Helpers

  /// The component over `fixture`'s stack, with the one load it reports.
  ///
  /// - Parameters:
  ///   - fixture: The two-layer tree the component reads.
  ///   - secretStore: The store of the load. A test gives an in-memory
  ///     store, so no load touches the real Keychain.
  /// - Returns: The component.
  /// - Throws: `DotfolderNameError` when the dotfolder name is refused.
  private static func doctor(
    in fixture: ConfigCommandFixture, secretStore: any SecretStore
  ) throws -> ConfigurationDoctor {
    let loader = try AgentComposition.makeConfigurationLoader(
      workingDirectory: fixture.workspace, environment: fixture.environment,
      secretStore: secretStore, defaultProfile: .profile("small"))
    return ConfigurationDoctor(
      stack: loader.stack, outcome: ConfigurationLoadOutcome(of: loader))
  }

  /// The findings the component over `fixture` reports.
  ///
  /// - Parameters:
  ///   - fixture: The two-layer tree the component reads.
  ///   - secretStore: The store of the load. The default is an empty
  ///     in-memory store.
  /// - Returns: The findings, in the order the component reports them.
  /// - Throws: `DotfolderNameError` when the dotfolder name is refused.
  private static func checks(
    in fixture: ConfigCommandFixture, secretStore: any SecretStore = InMemorySecretStore()
  ) async throws -> [HealthCheck] {
    let component = try doctor(in: fixture, secretStore: secretStore)
    return await component.runHealthChecks()
  }

  // MARK: - The load

  /// A stack with no file in any layer passes every check: the builtin
  /// defaults are the whole configuration, and a missing layer directory
  /// is what a fresh install looks like.
  @Test func aStackWithNoFileGivesOnlyPassingChecks() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-empty")

    let checks = try await Self.checks(in: fixture)

    #expect(!checks.isEmpty)
    #expect(checks.allSatisfy { $0.status == .ok })
  }

  /// An unknown key inside a known section fails the load, so the
  /// component reports one `.error` that carries the reason and names
  /// `acp-agent config show`.
  @Test func anUnknownKeyInAKnownSectionGivesOneError() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-key")
    try fixture.writeProjectConfig("compaction:\n  \(Self.unknownKeyName): 0.5\n")

    let checks = try await Self.checks(in: fixture)

    let failure = try checks.singleFinding(.error)
    let fix = try #require(failure.fix)
    #expect(failure.message.contains(Self.unknownKeyName))
    #expect(fix.contains(Self.loadFixCommand))
  }

  // MARK: - The warnings

  /// An unknown top-level section is a warning the loader returns, so the
  /// component reports one `.warning` whose message names the section and
  /// whose fix names the section and the file.
  @Test func anUnknownSectionGivesOneWarningThatNamesIt() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-section")
    try fixture.writeProjectConfig("\(Self.unknownSectionName):\n  key: yes\n")

    let checks = try await Self.checks(in: fixture)

    let warning = try checks.singleFinding(.warning)
    let fix = try #require(warning.fix)
    #expect(warning.message.contains(Self.unknownSectionName))
    #expect(fix.contains(Self.unknownSectionName))
    #expect(fix.contains(ConfigurationLoader.configFileName))
    #expect(checks.findings(.error).isEmpty)
  }

  /// A `profile` that no layer has is one `.warning` whose fix names each
  /// available profile.
  @Test func anUnknownProfileNameGivesAWarningWhoseFixNamesTheProfiles() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-profile")
    try fixture.writeUserConfig("profile: nosuch\n")

    let checks = try await Self.checks(in: fixture)

    let fix = try #require(try checks.singleFinding(.warning).fix)
    #expect(ProfileMarketplaceFixture.profileNames.allSatisfy(fix.contains))
  }

  // MARK: - The advice of a load with no profile, one test for each case

  /// The URL of the marketplace that the agent ships.
  private static let shipped = ToolsConfiguration.defaultMarketplaceURL

  /// The words of the step that adds the shipped marketplace to the list of a file.
  ///
  /// - Parameter place: The words for the file.
  /// - Returns: The step.
  private static func addStep(in place: String) -> String {
    "add \"- url: \(shipped)\" to \"tools.marketplaces\" in \(place), then start the agent with the "
      + "network on"
  }

  /// The words of the step that saves a profile and selects it in a file.
  ///
  /// - Parameter place: The words for the file.
  /// - Returns: The step.
  private static func saveStep(in place: String) -> String {
    "save a profile with \"acp-agent profiles save <name> <file>\" (<file> is a YAML profile with a "
      + "\"standard\" list), then set \"profile: <name>\" in \(place)"
  }

  /// NOT LISTED, in the file of the user: a list that replaces the shipped marketplace has no
  /// default profile, also when its own marketplace holds profiles. The fix names the file of the
  /// user by its path, first the entry to add, then the `profile` key with each profile found.
  @Test func aListOfTheUserWithoutTheShippedMarketplaceNamesTheFileOfTheUser() async throws {
    let fixture = ConfigCommandFixture(
      label: "ConfigurationDoctorTests-replaced-list", userProfiles: false)
    try fixture.writeUserConfig(ProfileMarketplaceFixture.toolsYAML())
    let userFile = "\"\(ConfigCommandFixture.configURL(in: fixture.userDirectory).path)\""

    let finding = try await Self.noDefaultProfileFinding(in: fixture)

    #expect(
      finding.message == "config.yaml: no profile is selected, and there is no default profile; only "
        + "the marketplace \"\(Self.shipped)\" gives default profiles, and \"tools.marketplaces\" of "
        + "\(userFile) does not list it")
    #expect(
      finding.fix == Self.addStep(in: userFile)
        + "; or set \"profile\" in \(userFile) to one of: large, medium, small")
  }

  /// NOT LISTED, in the file of the project: the list of the project applies, not the list of
  /// the user, which holds the shipped marketplace. The fix names the file of the project as the
  /// file to change, and says that it overrides the file of the user.
  @Test func aListOfTheProjectOverridesTheListOfTheUserAndTheFixNamesTheProjectFile() async throws {
    let fixture = ConfigCommandFixture(
      label: "ConfigurationDoctorTests-project-list", userProfiles: false)
    try fixture.writeUserConfig("tools:\n  marketplaces:\n    - url: \(Self.shipped)\n")
    try fixture.writeProjectConfig("tools:\n  marketplaces: []\n")
    let userPath = ConfigCommandFixture.configURL(in: fixture.userDirectory).path
    let projectFile =
      "\"\(ConfigCommandFixture.configURL(in: fixture.projectDirectory).path)\" (the file of the "
      + "project: its \"tools.marketplaces\" applies, not the one of \"\(userPath)\")"

    let finding = try await Self.noDefaultProfileFinding(in: fixture)

    #expect(
      finding.message == "config.yaml: no profile is selected, and there is no default profile; only "
        + "the marketplace \"\(Self.shipped)\" gives default profiles, and \"tools.marketplaces\" of "
        + "\(projectFile) does not list it")
    #expect(
      finding.fix == Self.addStep(in: projectFile) + "; or " + Self.saveStep(in: "\"\(userPath)\""))
  }

  /// A `profile` of the project wins over the one of the user: the fix names the file of the
  /// project as the file of the `profile` key.
  @Test func aProfileKeyOfTheProjectMakesTheFixNameTheProjectFile() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-project-profile")
    try fixture.writeUserConfig("tools:\n  marketplaces: []\n")
    try fixture.writeProjectConfig("profile: nosuch\n")
    let userPath = ConfigCommandFixture.configURL(in: fixture.userDirectory).path
    let projectPath = ConfigCommandFixture.configURL(in: fixture.projectDirectory).path

    let finding = try await Self.noDefaultProfileFinding(in: fixture)

    #expect(
      finding.fix == Self.addStep(in: "\"\(userPath)\"")
        + "; or set \"profile\" in \"\(projectPath)\" (the file of the project: its \"profile\" "
        + "applies, not the one of \"\(userPath)\") to one of: large, medium, small")
  }

  /// LISTED BUT TURNED OFF: the fix removes `enabled: false` from the entry, in the file that
  /// holds the list. It does not tell a person to add a marketplace that the list has.
  @Test func aShippedMarketplaceThatIsTurnedOffGivesAFixThatTurnsItOn() async throws {
    let fixture = ConfigCommandFixture(
      label: "ConfigurationDoctorTests-turned-off", userProfiles: false)
    try fixture.writeUserConfig(
      "tools:\n  marketplaces:\n    - url: \(Self.shipped)\n      enabled: false\n")
    let userFile = "\"\(ConfigCommandFixture.configURL(in: fixture.userDirectory).path)\""

    let finding = try await Self.noDefaultProfileFinding(in: fixture)

    #expect(
      finding.message == "config.yaml: no profile is selected, and there is no default profile; only "
        + "the marketplace \"\(Self.shipped)\" gives default profiles, and \"tools.marketplaces\" of "
        + "\(userFile) turns it off")
    #expect(
      finding.fix == "remove \"enabled: false\" from the marketplace \"\(Self.shipped)\" in "
        + "\"tools.marketplaces\" of \(userFile), then start the agent with the network on; or "
        + Self.saveStep(in: userFile))
  }

  /// The error of an agent that does not start has the cause and the advice of the same source
  /// as the doctor, and it does not speak of a fallback profile when there is none.
  @Test func theErrorOfAnAgentWithNoProfileHasTheCauseAndTheAdviceOfTheDoctor() async throws {
    let fixture = ConfigCommandFixture(
      label: "ConfigurationDoctorTests-error", userProfiles: false)
    try fixture.writeUserConfig("tools:\n  marketplaces: []\n")

    let loaded = try Self.loaderWithNoDefaultProfile(in: fixture).load()
    let choices = try #require(loaded.configuration.profile.choices)
    let error = ProfileResolutionError.unavailable(name: nil, choices: choices)

    #expect(loaded.warnings == [.noDefaultProfile(name: nil, choices: choices)])
    #expect(
      error.description == "no profile is selected, and there is no default profile: "
        + "\(choices.cause); \(choices.advice)")
    #expect(!error.description.contains("fallback"))
    #expect(error.description.contains("add \"- url: \(Self.shipped)\""))
  }

  /// The second way of the fix works: the same list, with `profile` set to a profile that was
  /// found, loads that profile.
  @Test func aProfileSelectedByNameFromAReplacedListLoads() throws {
    let fixture = ConfigCommandFixture(
      label: "ConfigurationDoctorTests-selected", userProfiles: false)
    try fixture.writeUserConfig("profile: small\n" + ProfileMarketplaceFixture.toolsYAML())

    let loaded = try Self.loaderWithNoDefaultProfile(in: fixture).load()

    #expect(loaded.warnings.isEmpty)
    #expect(loaded.configuration.profile.definition?.name == "small")
  }

  /// The loader of a stack for a host that found no default profile.
  ///
  /// - Parameter fixture: The settings folders.
  /// - Returns: The loader.
  /// - Throws: `DotfolderNameError`.
  private static func loaderWithNoDefaultProfile(in fixture: ConfigCommandFixture) throws
    -> ConfigurationLoader
  {
    try AgentComposition.makeConfigurationLoader(
      workingDirectory: fixture.workspace, environment: fixture.environment,
      secretStore: InMemorySecretStore(), defaultProfile: .noDefaultProfile)
  }

  /// The one warning of the doctor for a host that found no default profile.
  ///
  /// - Parameter fixture: The settings folders.
  /// - Returns: The finding.
  /// - Throws: What the load or the search of the finding throws.
  private static func noDefaultProfileFinding(in fixture: ConfigCommandFixture) async throws
    -> HealthCheck
  {
    let loader = try loaderWithNoDefaultProfile(in: fixture)
    let checks = await ConfigurationDoctor(
      stack: loader.stack, outcome: ConfigurationLoadOutcome(of: loader)
    ).runHealthChecks()
    return try checks.singleFinding(.warning)
  }

  /// A stack whose list is empty, where no layer has a profile and the host named a fallback
  /// profile, is one `.warning` whose fix is the advice of the same case (D226).
  @Test func aStackWithNoProfileGivesAWarningWhoseFixNamesTheMarketplace() async throws {
    let fixture = ConfigCommandFixture(
      label: "ConfigurationDoctorTests-no-profile", userProfiles: false)
    try fixture.writeUserConfig("tools:\n  marketplaces: []\n")
    let userFile = "\"\(ConfigCommandFixture.configURL(in: fixture.userDirectory).path)\""

    let checks = try await Self.checks(in: fixture)

    let warning = try checks.singleFinding(.warning)
    #expect(
      warning.message == "config.yaml: no layer has the profile \"small\" or the fallback profile "
        + "\"small\"; only the marketplace \"\(Self.shipped)\" gives default profiles, and "
        + "\"tools.marketplaces\" of \(userFile) does not list it")
    #expect(warning.fix == Self.addStep(in: userFile) + "; or " + Self.saveStep(in: userFile))
  }

  /// A file with the key of the marketplaces and its old name is one
  /// `.warning` whose fix removes the old name.
  @Test func aFileWithTheTwoMarketplaceKeysGivesAWarningWhoseFixRemovesTheOldKey() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-two-keys")
    try fixture.writeUserConfig("tools:\n  marketplaces: []\n  skills:\n    marketplaces: []\n")

    let checks = try await Self.checks(in: fixture)

    let warning = try checks.singleFinding(.warning)
    #expect(warning.message.contains("user layer"))
    #expect(warning.fix == "remove \"tools.skills.marketplaces\" from config.yaml")
  }

  /// A file that has only the old name of the key of the marketplaces is one
  /// `.warning` that names the old key, the new key and the file. This is true
  /// for the user layer and for the project layer.
  @Test(arguments: [ConfigurationLayerName.user, .project])
  func aFileWithOnlyTheOldMarketplaceKeyGivesOneWarning(layer: ConfigurationLayerName) async throws
  {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-old-key")
    let folder = layer == .user ? fixture.userDirectory : fixture.projectDirectory
    try ConfigFileFixture.write(Self.oldMarketplacesYAML, in: folder)

    let checks = try await Self.checks(in: fixture)

    let path = ConfigCommandFixture.configURL(in: folder).path
    let warning = try checks.singleFinding(.warning)
    #expect(
      warning.message
        == "\(path): the key \"tools.skills.marketplaces\" is the old name of "
        + "\"tools.marketplaces\"; the old name still works")
    #expect(
      warning.fix
        == "move the list of \"tools.skills.marketplaces\" to \"tools.marketplaces\" in \(path)")
  }

  /// Each file gets its own finding and no file gets two: the user file has the
  /// two names of the key, and the project file has only the old name.
  @Test func eachFileWithTheOldMarketplaceKeyGivesOneWarning() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-old-key-each")
    try fixture.writeUserConfig("tools:\n  marketplaces: []\n  skills:\n    marketplaces: []\n")
    try fixture.writeProjectConfig(Self.oldMarketplacesYAML)

    let warnings = try await Self.checks(in: fixture).findings(.warning)

    #expect(warnings.count == 2)
    #expect(warnings.first?.message.contains("user layer") == true)
    #expect(
      warnings.last?.message.contains(
        ConfigCommandFixture.configURL(in: fixture.projectDirectory).path) == true)
  }

  // MARK: - The secret references

  /// A reference with no item is one `.warning` whose message names the
  /// reference and the key path, and whose fix names the reference.
  @Test func aReferenceWithNoItemGivesOneWarningThatNamesTheReference() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-reference-missing")
    try fixture.writeUserConfig(Self.referenceYAML)

    let checks = try await Self.checks(in: fixture)

    let warning = try checks.singleFinding(.warning)
    let fix = try #require(warning.fix)
    #expect(warning.message.contains(Self.referenceName))
    #expect(warning.message.contains(Self.referenceKeyPath))
    #expect(fix.contains(Self.referenceName))
  }

  /// A reference whose lookup throws is one `.warning` whose message says
  /// that the lookup failed, not that the item is missing. Its fix names
  /// the reference and does not tell the operator to add an item.
  @Test func aFailedLookupGivesOneWarningThatSaysTheLookupFailed() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-reference-unreadable")
    try fixture.writeUserConfig(Self.referenceYAML)

    let checks = try await Self.checks(in: fixture, secretStore: FailingSecretStore())

    let warning = try checks.singleFinding(.warning)
    let fix = try #require(warning.fix)
    #expect(warning.message.contains(Self.lookupFailedText))
    #expect(!warning.message.contains(Self.noItemText))
    #expect(warning.message.contains(Self.referenceName))
    #expect(warning.message.contains(Self.referenceKeyPath))
    #expect(fix.contains(Self.referenceName))
    #expect(!fix.contains(Self.addItemFixText))
  }

  /// A reference with an item passes, and no finding shows the value.
  @Test func aReferenceWithAnItemPassesAndNoFindingShowsTheValue() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-reference-found")
    try fixture.writeUserConfig(Self.referenceYAML)

    let checks = try await Self.checks(
      in: fixture, secretStore: InMemorySecretStore([Self.referenceName: Self.referenceValue]))

    #expect(checks.allSatisfy { $0.status == .ok })
    #expect(!checks.contains { $0.message.contains(Self.referenceValue) })
    #expect(!checks.contains { $0.fix?.contains(Self.referenceValue) == true })
  }

  // MARK: - The layer paths

  /// A layer directory that is on disk and can be read and written
  /// passes, and its finding names the path.
  @Test func aLayerOnDiskPassesAndNamesItsPath() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-onDisk")
    try FileManager.default.createDirectory(
      at: fixture.projectDirectory, withIntermediateDirectories: true)

    let checks = try await Self.checks(in: fixture)

    #expect(checks.allSatisfy { $0.status == .ok })
    #expect(checks.contains { $0.message.contains(fixture.projectDirectory.path) })
  }

  /// A layer directory that cannot be read is one `.error` whose fix is a
  /// `chmod` command that names the path.
  @Test func anUnreadableLayerGivesAnErrorWithAChmodFix() async throws {
    let fixture = ConfigCommandFixture(label: "ConfigurationDoctorTests-unreadable")
    try FileManager.default.createDirectory(
      at: fixture.projectDirectory, withIntermediateDirectories: true)
    try setPermissions(Self.unreadablePermissions, of: fixture.projectDirectory)

    let checks = try await Self.checks(in: fixture)
    try setPermissions(ownerOnlyPermissions, of: fixture.projectDirectory)

    let failure = try checks.singleFinding(.error)
    let fix = try #require(failure.fix)
    #expect(failure.message.contains(fixture.projectDirectory.path))
    #expect(fix.contains(Self.permissionCommand))
    #expect(fix.contains(fixture.projectDirectory.path))
  }
}
