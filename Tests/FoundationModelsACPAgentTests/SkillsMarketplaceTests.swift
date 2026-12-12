import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The tool catalog of this package. FoundationModelsAgents also has a type
/// named `ToolCatalog`, thus this suite names the type of this package
/// through this alias.
private typealias SurfaceCatalog = FoundationModelsACPAgent.ToolCatalog

/// The skills marketplaces of a session (task ^t87yzmg).
///
/// The default configuration reads the `main` branch of
/// `swissarmyhammer/skills` over HTTPS. A unit test must not use the
/// network, thus:
///
/// - the stub agent of each suite gets the local fixture marketplace of the
///   default profiles from its defaults layer (``ProfileMarketplaceFixture``),
///   a folder that the store reads directly, with no fetch;
/// - the marketplace proof uses a local git repository on its `main` branch,
///   through a `file://` URL, and a cache folder of the test.
@Suite(.closesHarnesses) struct SkillsMarketplaceTests {
  // MARK: - Constants

  /// The branch of the local marketplace repository: the branch of the
  /// default marketplace.
  static let marketplaceBranch = ToolsConfiguration.defaultMarketplaceRef

  /// The folder name of the local marketplace repository. A `file://` URL
  /// that ends in `.git` names a git repository, which the store fetches
  /// as it fetches a remote one.
  static let repositoryFolderName = "skills.git"

  /// The name of the skill of the local marketplace.
  static let skillName = "marketplace-skill"

  /// The name of the agent of the local marketplace.
  static let agentName = "marketplace-agent"

  /// The path of the skill document in the local marketplace.
  static let skillDocumentPath = "skills/\(skillName)/SKILL.md"

  /// The path of the agent document in the local marketplace: the layout
  /// `agents/<name>/AGENT.md`.
  static let agentDocumentPath = "agents/\(agentName)/AGENT.md"

  /// The name of the `agents` tool.
  static let agentsToolName = "agents"

  /// The scheme prefix of a marketplace URL that names a folder of this
  /// computer.
  static let fileURLPrefix = "file://"

  // MARK: - Fixtures

  /// The document of one skill or one agent: a frontmatter with a name and
  /// a description, and a body.
  ///
  /// - Parameter name: The name of the skill or of the agent.
  /// - Returns: The document text.
  static func document(named name: String) -> String {
    AgentFolderFixture.document(id: name, description: description(of: name))
  }

  /// The description of one skill or one agent of the test marketplace.
  ///
  /// - Parameter name: The name of the skill or of the agent.
  /// - Returns: The description text.
  static func description(of name: String) -> String {
    "The \(name) of the test marketplace."
  }

  /// Makes a local git repository on ``marketplaceBranch`` that holds one
  /// skill and one agent.
  ///
  /// - Returns: The work tree of the repository.
  /// - Throws: Whatever the folder creation, the file write or a git
  ///   command throws.
  static func makeMarketplaceRepository() async throws -> URL {
    let repository = makeResolvedDirectory(label: "SkillsMarketplaceTests-repo")
      .appendingPathComponent(repositoryFolderName, isDirectory: true)
    try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
    try await GitVerbSupport.makeRepository(in: repository, branch: marketplaceBranch)
    try await GitVerbSupport.commitFile(
      named: skillDocumentPath, text: document(named: skillName), message: "add the skill",
      in: repository)
    try await GitVerbSupport.commitFile(
      named: agentDocumentPath, text: document(named: agentName), message: "add the agent",
      in: repository)
    return repository
  }

  /// The `config.yaml` text whose one marketplace is `repository` on
  /// ``marketplaceBranch``.
  ///
  /// - Parameter repository: The work tree of the local marketplace
  ///   repository.
  /// - Returns: The configuration text.
  static func marketplaceConfiguration(repository: URL) -> String {
    """
    tools:
      marketplaces:
        - url: \(fileURLPrefix + repository.path)
          ref: \(marketplaceBranch)
    """
  }

  /// The `config.yaml` text of ``marketplaceConfiguration(repository:)`` with the fixture
  /// marketplace of the default profiles after `repository`.
  ///
  /// The list of a layer replaces the list of the layers below it, and the agent has no compiled
  /// profile. Thus a composition that chooses a default profile needs the fixture in this list too.
  ///
  /// - Parameter repository: The work tree of the local marketplace repository.
  /// - Returns: The configuration text.
  static func marketplaceConfigurationWithDefaultProfiles(repository: URL) -> String {
    marketplaceConfiguration(repository: repository)
      + "\n    - url: \"\(ProfileMarketplaceFixture.source.url)\"\n"
  }

  /// The dotfolder name of the settings folders of each context.
  static let dotfolderName = "skills-marketplace-test"

  /// The environment of a context that names `cache` in
  /// `SKILLS_MARKETPLACE_CACHE`, or the empty environment for no cache.
  /// The XDG folders are throwaway folders, so an XDG home over this
  /// environment reads no folder of the real home directory.
  ///
  /// - Parameter cache: The marketplace cache folder, or `nil`.
  /// - Returns: The environment.
  static func environment(cache: URL?) -> [String: String] {
    guard let cache else {
      return [:]
    }
    return [
      MarketplaceStore.cacheDirectoryVariable: cache.path,
      AgentHome.configHomeEnvironmentKey: makeResolvedDirectory(
        label: "SkillsMarketplaceTests-config"
      ).path,
      AgentHome.dataHomeEnvironmentKey: makeResolvedDirectory(label: "SkillsMarketplaceTests-data")
        .path,
    ]
  }

  /// Makes a catalog context whose one marketplace is `repository` on
  /// ``marketplaceBranch``.
  ///
  /// - Parameters:
  ///   - repository: The work tree of the local marketplace repository.
  ///   - home: The home of the settings folders of the context, which
  ///     gives the cache folder of the marketplace store.
  ///   - environment: The environment of the context.
  /// - Returns: The context.
  /// - Throws: Whatever the dotfolder name or the profile resolve throws.
  static func makeContext(
    repository: URL, home: AgentHome, environment: [String: String]
  ) async throws -> CatalogContext {
    var configuration = StubProfileConfiguration.configuration
    configuration.tools.codeContext = .disabled
    configuration.tools.marketplaces = [
      MarketplaceSource(fileURLPrefix + repository.path, ref: marketplaceBranch)
    ]
    return CatalogContext(
      workingDirectory: makeResolvedDirectory(label: "SkillsMarketplaceTests-work"),
      configuration: configuration,
      profile: try await makeStubProfile(
        cacheDirectory: makeResolvedDirectory(label: "SkillsMarketplaceTests-models")),
      settingsFolders: SettingsFolders(
        name: try DotfolderName(dotfolderName), home: home, environment: [:]), mode: .open,
      environment: environment, agentConflictVersions: InertConflictVersionSource(),
      personNoticeSink: DroppingPersonNoticeSink())
  }

  /// Makes the skills source of `context`, and reads the entry names of
  /// each cache folder after the store started.
  ///
  /// - Parameters:
  ///   - context: The catalog context of the session.
  ///   - folders: The cache folders to read after the start.
  /// - Returns: The entry names of each folder of `folders`, in order.
  /// - Throws: The read error of a folder.
  static func cacheContents(of context: CatalogContext, in folders: [URL]) async throws
    -> [[String]]
  {
    _ = await SurfaceCatalog.makeSkillsSource(context: context)
    return try folders.map { try FileManager.default.contentsOfDirectory(atPath: $0.path) }
  }

  // MARK: - No network in the unit tests

  /// A session of the stub agent reads no remote marketplace: the defaults
  /// layer of the stub agent sets the local fixture marketplace of the
  /// default profiles over the default list, thus the session start needs
  /// no network.
  @Test
  func aSessionOfTheStubAgentReadsNoRemoteMarketplace() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "SkillsMarketplaceTests-stub")
    let entry = try #require(await fixture.harness.agent.sessions[fixture.sessionId])

    #expect(entry.configuration.tools.marketplaces == [ProfileMarketplaceFixture.source])
    await fixture.close()
  }

  // MARK: - The marketplace on main

  /// A marketplace on the `main` branch of a local git repository gives
  /// its skill to the skills registry and its agent to the `agents` tool,
  /// through the one store of the session. With the XDG home, the store
  /// writes its cache into the folder that the environment of the context
  /// names.
  @Test
  func aMarketplaceOnMainGivesItsSkillAndItsAgentToTheSession() async throws {
    let repository = try await Self.makeMarketplaceRepository()
    let cache = makeResolvedDirectory(label: "SkillsMarketplaceTests-cache")
    let environment = Self.environment(cache: cache)
    let context = try await Self.makeContext(
      repository: repository,
      home: .makeXDG(name: try DotfolderName(Self.dotfolderName), environment: environment),
      environment: environment)

    let skills = await SurfaceCatalog.makeSkillsSource(context: context)
    let surface = try await SurfaceCatalog.sessionSurface(context: context, skills: skills)

    let agents = try #require(surface.tools.first { $0.name == Self.agentsToolName } as? AgentsTool)
    #expect(skills.marketplaces != nil)
    #expect(skills.registry.metadata().map(\.id).contains(Self.skillName))
    #expect(await agents.launchableAgents().map(\.name).contains(Self.agentName))
    #expect(!(try FileManager.default.contentsOfDirectory(atPath: cache.path)).isEmpty)
    await surface.shutdown()
  }

  // MARK: - The cache folder of a custom home

  /// The store writes its cache into the skills marketplace cache of a
  /// custom home (``AgentHome/skillsMarketplaceCacheDirectory``), when the
  /// environment names no cache folder.
  @Test
  func theStoreWritesItsCacheIntoTheFolderOfACustomHome() async throws {
    let repository = try await Self.makeMarketplaceRepository()
    let home = AgentHomeFixture.make(label: "SkillsMarketplaceTests-home")
    let context = try await Self.makeContext(
      repository: repository, home: home, environment: Self.environment(cache: nil))

    let contents = try await Self.cacheContents(
      of: context, in: [home.skillsMarketplaceCacheDirectory])

    #expect(contents.map(\.isEmpty) == [false])
  }

  /// The cache folder of a custom home wins over the folder that
  /// `SKILLS_MARKETPLACE_CACHE` of the environment names: the store writes
  /// its cache into the folder of the home, and the folder of the
  /// environment stays empty.
  @Test
  func theFolderOfACustomHomeWinsOverTheCacheFolderOfTheEnvironment() async throws {
    let repository = try await Self.makeMarketplaceRepository()
    let home = AgentHomeFixture.make(label: "SkillsMarketplaceTests-home")
    let environmentCache = makeResolvedDirectory(label: "SkillsMarketplaceTests-environment-cache")
    let context = try await Self.makeContext(
      repository: repository, home: home, environment: Self.environment(cache: environmentCache))

    let contents = try await Self.cacheContents(
      of: context, in: [home.skillsMarketplaceCacheDirectory, environmentCache])

    #expect(contents.map(\.isEmpty) == [false, true])
  }
}
