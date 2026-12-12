import Foundation
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsRouterTestSupport

/// The composition of a live agent for the live-model suites: the real
/// models load through `LiveModelLoader`, and the decoding is greedy.
///
/// The caller closes the harness at the end of its run, and keeps no
/// reference to it after that. The agent then goes, and the model pool of the
/// process evicts its models (``ProcessModelPool``).
enum LiveAgent {
  /// Writes `userConfigYAML` into a fresh user layer, composes the agent
  /// over a live router, and wires a recording harness to it.
  ///
  /// The agent resolves its profile here, thus the real models load here.
  /// When `userConfigYAML` sets no profile, the profile is the choice of
  /// the shipped agent: ``SettingsProfileMarketplaces/firstModelChoice(cwd:using:launch:stores:)``
  /// with the router of the agent as the fit source. The default profiles
  /// come from the local fixture marketplace (``ProfileMarketplaceFixture``),
  /// which a defaults layer names, thus the choice needs no network. A
  /// `userConfigYAML` that sets its own marketplace list names the fixture
  /// too.
  /// Greedy decoding makes a run repeatable: the same model and the same
  /// code give the same tool calls in every run.
  ///
  /// - Parameters:
  ///   - label: The directory label of the calling suite, so a leftover
  ///     directory says where it came from.
  ///   - userConfigYAML: The user-layer `config.yaml` of the agent.
  /// - Returns: The wired harness. No `initialize` went over it yet.
  /// - Throws: Whatever the write, the configuration load or the agent
  ///   throws.
  static func makeHarness(label: String, userConfigYAML: String) async throws -> AgentClientHarness
  {
    // Under `swift test`, mlx-swift does not find its shader library
    // beside the test binary. Router's bootstrap symlinks it once per
    // process, and it must run before the first model load.
    _ = MetalLibraryTestBootstrap.ensureColocatedMetallib
    let userDirectory = makeResolvedDirectory(label: "\(label)-user")
    try userConfigYAML.write(
      to: userDirectory.appendingPathComponent(ConfigurationLoader.configFileName),
      atomically: true, encoding: .utf8)
    let home = AgentHomeFixture.make(label: label, synced: userDirectory)
    let environment = try StubAgentDefaultsLayer.makeEnvironment(
      name: AgentClientHarness.dotfolderName, base: [:],
      configYAML: ProfileMarketplaceFixture.toolsYAML())
    let settingsFolders = SettingsFolders(
      name: try DotfolderName(AgentClientHarness.dotfolderName), home: home,
      environment: environment)
    let hooks = AgentHooks(dataDirectory: home.hooksDirectory)
    let router = Router(
      recordingsDir: makeResolvedDirectory(label: "\(label)-recordings"),
      loader: LiveModelLoader(),
      samplingMode: .greedy,
      hooks: hooks.routerSetup,
      folderWatcher: HostFolderWatcher.shared)
    // The shipped agent makes this choice before the load
    // (`ComposedAgent`): the first default profile of the marketplace that
    // fits this Mac. A configuration that sets no profile thus
    // loads the same profile here as in the shipped agent. The launch sync
    // `MarketplaceLaunchSync()` is the default of `ComposedAgent`.
    let launchStores = LaunchStores(
      settingsFolders: settingsFolders, watchService: HostDotfolderWatch.shared)
    let fallbackProfileName = await SettingsProfileMarketplaces(settingsFolders: settingsFolders)
      .firstModelChoice(
        cwd: userDirectory, using: router, launch: MarketplaceLaunchSync(),
        stores: launchStores.marketplaceStores)
    let configuration = try ConfigurationLoader(
      settingsFolders: settingsFolders,
      workingDirectory: userDirectory,
      fallbackProfileName: fallbackProfileName
    ).load().configuration
    let agent = try await RoutedACPAgent(
      name: DotfolderName(AgentClientHarness.dotfolderName),
      router: router,
      hooks: hooks,
      configuration: configuration,
      home: home, mode: .open,
      environment: environment,
      fallbackProfile: .chosen(fallbackProfileName),
      launchStores: launchStores)
    return await AgentClientHarness.makeRecording(agent: agent)
  }
}
