import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Marketplace

/// The stores that the launch of a host needs before the first model choice, and that the agent
/// then keeps: the settings store, the marketplace registry over it, and the marketplace stores.
///
/// The first model choice syncs the marketplaces of the launch, and the sync runs over the
/// marketplace store of the agent (``MarketplaceStoreTable``), which reads the settings store. The
/// settings store needs the result of the choice. This type breaks the circle: the host makes it
/// first, runs the launch sync over ``marketplaceStores``, and then gives the choice to
/// ``settingsStore`` (``SettingsStore/chooseFallbackProfileName(_:)``). Thus the launch sync and the
/// sessions of the agent use one store for each list, and the agent makes no second one.
public struct LaunchStores: Sendable {
  /// The settings store of the agent. It has no fallback profile until the host gives the
  /// choice.
  public let settingsStore: SettingsStore

  /// The one marketplace registry of the agent, over ``settingsStore``.
  public let marketplaceRegistry: MarketplaceRegistry

  /// The marketplace stores of the agent: the store of the USER list over
  /// ``marketplaceRegistry``, and one store for each working directory.
  public let marketplaceStores: MarketplaceStoreTable

  /// Makes the stores of a host, with the git transport of the host
  /// (``SettingsProfileMarketplaces/makeTransport()``).
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host. Their home gives the marketplace
  ///     cache, and their environment names the read-only seed folder.
  ///   - secretStore: The store that gives the value of each secret reference, or `nil` for the
  ///     login Keychain under the dotfolder name.
  ///   - watchService: The dotfolder watch service of the host, or `nil` for no watch. It must be
  ///     the service that the agent gets (``RoutedACPAgent/init``): the settings store and each
  ///     endpoint watch their files through it.
  public init(
    settingsFolders: SettingsFolders,
    secretStore: (any SecretStore)? = nil,
    watchService: DotfolderWatchService?
  ) {
    self.init(
      settingsFolders: settingsFolders, secretStore: secretStore, watchService: watchService,
      transport: SettingsProfileMarketplaces.makeTransport())
  }

  /// Makes the stores of a host over a git transport.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host.
  ///   - secretStore: The store that gives the value of each secret reference, or `nil`.
  ///   - watchService: The dotfolder watch service of the host, or `nil` for no watch.
  ///   - transport: The git transport of the marketplace stores. A test gives a remote that does
  ///     not answer.
  init(
    settingsFolders: SettingsFolders, secretStore: (any SecretStore)?,
    watchService: DotfolderWatchService?, transport: any GitTransport
  ) {
    // The launch sync reads the list of the user level before any session. No watch of that read
    // starts until a session follows the settings: an agent start has one stream start (card
    // ^khw8n3t).
    let settingsStore = SettingsStore(
      settingsFolders: settingsFolders, secretStore: secretStore, watchService: watchService,
      defersWatches: true)
    let registry = MarketplaceRegistry(
      storage: SettingsMarketplaceSourceStorage(store: settingsStore))
    // The facts file of the user is in the user layer of the configuration, and the endpoint of
    // each session watches it through the dotfolder watch service of the host. A host with no
    // watch (a test) gives a stack with no layer: then the store keeps no facts and no endpoint
    // watches, and the service of the process stands in only for the required argument.
    let userStore = SettingsProfileMarketplaces.makeLiveStore(
      over: registry, cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      environment: settingsFolders.environment,
      stack: watchService == nil
        ? DotfolderStack(layers: []) : SettingsProfileMarketplaces.factsStack(of: settingsFolders),
      // The one store of the user list lives as long as the agent, so it takes the limit of the
      // user level at the start.
      fetchTimeout: SettingsProfileMarketplaces(settingsFolders: settingsFolders)
        .list(cwd: nil).fetchTimeout,
      transport: transport)
    self.settingsStore = settingsStore
    self.marketplaceRegistry = registry
    self.marketplaceStores = MarketplaceStoreTable(
      settings: settingsStore, user: userStore,
      watchService: watchService ?? HostDotfolderWatch.shared)
  }

  /// Ends the stores of the launch: the marketplace stores with their syncs, and the watch of the
  /// settings store. A host that opens the stores for the first model choice and then does not
  /// start an agent calls it, so the stores do not live until the process ends. A host that gives
  /// the stores to the agent does not call it: the shutdown of the agent ends them.
  ///
  /// The call is safe to make twice, and after the shutdown of the agent: a store that has ended
  /// does nothing.
  public func close() async {
    await marketplaceStores.stop()
    await settingsStore.stopWatching()
  }
}
