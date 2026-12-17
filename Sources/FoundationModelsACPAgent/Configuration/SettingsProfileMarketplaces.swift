import CGitConfigIsolation
import Foundation
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsRouter
import FoundationModelsSkills
import Marketplace

/// The marketplace layer of the profiles of the settings (D226): the `profiles` folder at the
/// root of each marketplace of the merged `tools.marketplaces` list. The settings give the list;
/// the `Marketplace` module gives the layer itself (`ProfileMarketplaces`) and the steps of a sync
/// (`ProfileMarketplaceProgress`).
///
/// The default profiles are files of the skills marketplace, not files of
/// the library. The marketplace of a git URL is a clone in the skills
/// marketplace cache of the home (``AgentHome/skillsMarketplaceCacheDirectory``),
/// the same cache that the skills of each session read. A local folder
/// marketplace (`file://` with no `.git`) is read directly. The layer is
/// read-only.
///
/// A read reads the cache on the disk and makes no network request. Before
/// the first clone there is no profile in the layer, and a snapshot that an
/// older writer wrote has no `profiles` folder: the host calls
/// ``firstModelChoice(cwd:using:launch:stores:)``, which syncs the list before its profile read.
public struct SettingsProfileMarketplaces: Sendable {
  /// The settings folders of the host: they give the stack of the list,
  /// the cache folder and the environment of the store.
  public let settingsFolders: SettingsFolders

  /// Makes the layer over the folders of a host.
  ///
  /// - Parameter settingsFolders: The settings folders of the host.
  public init(settingsFolders: SettingsFolders) {
    self.settingsFolders = settingsFolders
  }

  /// The merged `tools.marketplaces` list of a working directory.
  ///
  /// - Parameter cwd: The working directory, or `nil` for the list of the
  ///   user level.
  /// - Returns: The list, or none when the configuration does not load. A
  ///   log record tells of such a failure; the load of the configuration
  ///   reports the error itself.
  public func sources(cwd: URL?) -> [MarketplaceSource] {
    list(cwd: cwd).sources
  }

  /// The list of ``sources(cwd:)``, the folder of its project, and the time
  /// limit of a fetch in the configuration of the working directory.
  ///
  /// The cache has its own data for each project list. Thus a read of the cache
  /// needs the folder, but only when the project layer holds the list.
  ///
  /// - Parameter cwd: The working directory, or `nil` for the list of the user
  ///   level.
  /// - Returns: The list, `cwd` when the project layer holds the list, or
  ///   `nil` for the list of the user, and the time limit. A configuration
  ///   that does not load gives the default limit.
  func list(cwd: URL?) -> (
    sources: [MarketplaceSource], projectRoot: URL?, fetchTimeout: Duration
  ) {
    let loader = ConfigurationLoader(
      settingsFolders: settingsFolders,
      workingDirectory: cwd ?? SettingsStore.placeholderDirectory)
    do {
      let list = try loader.marketplaceList()
      return (list.sources, list.isOfProject ? cwd : nil, list.fetchTimeout)
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "The marketplace list does not load. The profiles have no marketplace layer.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return ([], nil, .seconds(ToolsConfiguration.defaultMarketplaceFetchTimeoutSeconds))
    }
  }

  /// The `profiles` folder of each marketplace of a list that has a layer
  /// on this machine, the marketplace with the highest precedence (the
  /// last of the list) first. The read makes no network request.
  ///
  /// Each folder is the `MarketplaceLayer.profilesDirectory`: the
  /// `profiles` folder of the snapshot of a git marketplace, or the
  /// `profiles` folder at the root of a local folder marketplace (in the
  /// folder that its `path` names, when it has a `path`). The folder is not
  /// always in the layer root: a local folder marketplace with no `path` has
  /// the layer root `<folder>/skills`, but its profiles in
  /// `<folder>/profiles`.
  ///
  /// A later sync can delete a folder, thus read the folders again for each use.
  ///
  /// - Parameters:
  ///   - sources: The marketplace list.
  ///   - projectRoot: The folder of the project when `sources` is a project list,
  ///     or `nil` (the default) for the list of the user.
  /// - Returns: The folders. A folder can be missing on the disk.
  public func folders(of sources: [MarketplaceSource], projectRoot: URL? = nil) -> [URL] {
    layers(of: sources, projectRoot: projectRoot).map(\.profilesDirectory)
  }

  /// The layer of each marketplace of a list that has a layer on this
  /// machine, in the order of ``folders(of:)``. The read makes no network
  /// request.
  ///
  /// The `provenance.id` of a layer is the id of the marketplace: the alias
  /// of its source, or else the repository name. It is the same value as the
  /// `MarketplaceEntry.id` of the marketplace registry.
  ///
  /// The call holds no snapshot, thus a later sync can delete one. Read the
  /// layers again for each use.
  ///
  /// - Parameters:
  ///   - sources: The marketplace list.
  ///   - projectRoot: The folder of the project when `sources` is a project list,
  ///     or `nil` for the list of the user.
  /// - Returns: The layers.
  func layers(of sources: [MarketplaceSource], projectRoot: URL?) -> [MarketplaceLayer] {
    MarketplaceStore.layers(
      of: sources, layout: SkillMarketplaceLayout.skills,
      policy: Self.policy(fetchTimeout: list(cwd: projectRoot).fetchTimeout),
      projectRoot: projectRoot,
      cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      environment: settingsFolders.environment
    ).reversed()
  }

  /// What each marketplace store and each read of the cache permits.
  ///
  /// - Parameter fetchTimeout: The time limit of a fetch
  ///   (`tools.marketplaceFetchTimeoutSeconds`). The library names no number.
  static func policy(fetchTimeout: Duration) -> MarketplacePolicy {
    MarketplacePolicy(fetchTimeout: fetchTimeout)
  }

  /// Syncs the marketplaces of the list of a working directory at the launch of the host,
  /// in the launch order that the user decided (2026-12-07: "Wait, show progress, let me
  /// skip"):
  /// 1. `prepareSnapshots()` of the store: the work on the disk, with no network. It writes
  ///    again each snapshot that an older writer wrote. Such a snapshot has no `profiles`
  ///    folder until then.
  /// 2. `updateAutomatically(reporting:)` of the store: the launch waits for the sync of
  ///    each git marketplace, and `launch` gets each step. A person can skip the wait with
  ///    ``MarketplaceLaunchSync/skip()``. The pass then continues in the background, and the
  ///    host goes on with the installed snapshot.
  ///
  /// Then the caller reads the profiles. An error does not stop the host: the log and
  /// ``MarketplaceLaunchSync/state`` tell it, and the profiles are those that the disk has.
  ///
  /// The sync runs over the store of the agent (``MarketplaceStoreTable/launchStore(of:)``): the
  /// store of the user list for no working directory, else the store of the folder, which the
  /// sessions of the folder also use. Each store of the process reads no git config file of the
  /// user or of the system (``gitConfigIsolation``). In the App Sandbox such a read failed each
  /// remote read, thus no clone moved to its remote head.
  ///
  /// The skills of each session write the same cache folders. Each write of a marketplace
  /// folder holds the writer lock of the store on that folder, also across processes, thus
  /// two stores never write one folder at the same time. A store that finds the lock held
  /// does not wait: that pass fails, and the folder keeps its last good snapshot.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of the user level.
  ///   - launch: The launch sync of the host. It gets each step.
  ///   - stores: The marketplace stores of the agent. The shutdown of the table ends a sync
  ///     that continues after a skip.
  func syncAtLaunch(
    cwd: URL?, launch: MarketplaceLaunchSync, stores: MarketplaceStoreTable
  ) async {
    let (sources, projectRoot, _) = list(cwd: cwd)
    guard !sources.isEmpty else {
      return
    }
    let ids = listings(of: sources.filter(\.enabled), projectRoot: projectRoot)
      .filter { $0.key != nil && !$0.isLocalFolder }
      .map(\.id)
    await launch.run(over: await stores.launchStore(of: cwd), syncing: ids)
  }

  /// The listing of each marketplace of a list in the cache of the home.
  ///
  /// - Parameters:
  ///   - sources: The list.
  ///   - projectRoot: The folder of the project when `sources` is a project list,
  ///     or `nil` for the list of the user.
  /// - Returns: The listings, in list order.
  private func listings(of sources: [MarketplaceSource], projectRoot: URL?) -> [MarketplaceListing] {
    MarketplaceStore.listings(
      of: sources, cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      projectRoot: projectRoot)
  }

  /// The first model choice of a host: the sync of the marketplaces at launch
  /// (``syncAtLaunch(cwd:launch:stores:)``), then the profile read of
  /// ``defaultProfileChoice(cwd:using:)``.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of
  ///     the user level.
  ///   - source: The source of the fit of a profile.
  ///   - launch: The launch sync of the host. It gets each step of the sync, and a person
  ///     can skip the wait through it.
  ///   - stores: The marketplace stores of the agent, which the sync runs over
  ///     (``LaunchStores/marketplaceStores``).
  /// - Returns: The choice: a default profile, none when the marketplaces
  ///   state no default profile (for example when the first clone failed),
  ///   or none because this Mac is not supported
  ///   (``DefaultProfileChoice/notSupported(_:)``). A host shows the message
  ///   of that case in place of a local model.
  public func firstModelChoice(
    cwd: URL?, using source: any ProfileFitEstimating, launch: MarketplaceLaunchSync,
    stores: MarketplaceStoreTable
  ) async -> DefaultProfileChoice {
    await syncAtLaunch(cwd: cwd, launch: launch, stores: stores)
    return await defaultProfileChoice(cwd: cwd, using: source)
  }

  /// The choice of ``defaultProfileChoice(among:using:from:)`` over the default
  /// profiles that the default marketplace states (``ProfileLayers/defaultNames(cwd:)``)
  /// and the profiles of the layers (``ProfileLayers/list(cwd:)``), with no
  /// start of the marketplaces.
  /// Each default name is the file of the first layer that has it, thus
  /// the fit reads the profile that the load then reads: the marketplace
  /// file, unless a file of the user or of the project has the same name.
  ///
  /// A command that only reads the settings, such as `doctor` or
  /// `config show`, calls this, and makes no network request.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of
  ///     the user level.
  ///   - source: The source of the fit of a profile.
  /// - Returns: The choice.
  public func defaultProfileChoice(cwd: URL?, using source: any ProfileFitEstimating) async
    -> DefaultProfileChoice
  {
    let layers = ProfileLayers(settingsFolders: settingsFolders)
    return await Self.defaultProfileChoice(
      among: layers.defaultNames(cwd: cwd), using: source,
      from: layers.list(cwd: cwd).compactMap(\.profile))
  }

  /// The default profile of this Mac: the profile that a load uses when no
  /// layer sets `profile`, and when the `profile` name of the settings names
  /// no profile of a layer (decision D203).
  ///
  /// The choice is the first default profile of `names`, the largest first,
  /// whose fit says that it fits. The fit includes the minimum context window
  /// of Router (`ProfileFitEstimate.defaultMinimumContextTokens`).
  ///
  /// When none fits, there is no default profile, and the agent starts no
  /// local model: it does not run the smallest profile under the minimum
  /// window. The choice is then
  /// ``DefaultProfileChoice/notSupported(_:)``, with the memory that this Mac
  /// has and the memory that the smallest default profile needs, both from
  /// the fit of that profile. A person can still select a profile by its
  /// name, and then runs it at the window that fits, with a notice
  /// (`ContextFit`).
  ///
  /// "Does not fit" is a verdict only when the fit of the smallest default
  /// profile gives the bytes that it needs. When that fit cannot be read (the
  /// estimate cannot size a model, for example with no network and no cache,
  /// the profile has no file in `profiles`, or the task is cancelled), nobody
  /// knows whether this Mac is supported, and the choice is the smallest
  /// default profile: its load then tells what fails (D203 (d)). With no
  /// name, there is no choice: the agent has no compiled profile (D226).
  ///
  /// This is the one choice of the default profile. The read of a fit is
  /// async and a load is not, thus a caller makes the choice before the load
  /// and gives it to the loader (``ConfigurationLoader/defaultProfile``) or
  /// to the settings store (``SettingsStore/defaultProfile``).
  ///
  /// - Parameters:
  ///   - names: The default profiles, from the largest to the smallest
  ///     (``ProfileLayers/defaultNames(cwd:)``).
  ///   - source: The source of the fit of a profile.
  ///   - profiles: The available profiles (``ProfileLayers/list(cwd:)``).
  ///     A profile whose name is not in `names` is not a choice.
  /// - Returns: The choice.
  static func defaultProfileChoice(
    among names: [String], using source: any ProfileFitEstimating,
    from profiles: [ProfileDefinition]
  ) async -> DefaultProfileChoice {
    guard let smallest = names.last else {
      return .noDefaultProfile
    }
    var smallestReport: ProfileFitReport?
    for name in names {
      guard let profile = profiles.first(where: { $0.name == name }) else {
        continue
      }
      let report = await source.fitReport(of: profile)
      if Task.isCancelled {
        return .profile(smallest)
      }
      if report.fits {
        return .profile(name)
      }
      if name == smallest {
        smallestReport = report
      }
    }
    guard let smallestReport, let reason = MacNotSupported(smallestReport, of: smallest) else {
      return .profile(smallest)
    }
    return .notSupported(reason)
  }

  /// The default profiles of the host, from the largest to the smallest: the
  /// `defaultProfiles` list of the default marketplace, the first marketplace
  /// of the list that the host ships (``ConfigurationLoader/shippedMarketplaceSources()``).
  /// The list of an other marketplace is not read. The call gives the
  /// listing of ``SettingsFolders/defaultProfileListing`` that one source
  /// only, as the merged list holds it.
  ///
  /// - Parameters:
  ///   - sources: The merged marketplace list.
  ///   - projectRoot: The folder of the project when `sources` is a project
  ///     list, or `nil` for the list of the user.
  /// - Returns: The names. None when the host ships no marketplace, when the
  ///   merged list does not hold the default marketplace (for example
  ///   `marketplaces: []`), when the default marketplace is off, or when it
  ///   states no list (for example before the first clone).
  /// - Throws: The error of the listing when the list names a profile that
  ///   has no file. The agent then has no default profile.
  func defaultProfileNames(of sources: [MarketplaceSource], projectRoot: URL?) throws -> [String] {
    guard let shipped = shippedDefaultMarketplace(),
      let source = sources.first(where: { $0.url == shipped.url }), source.enabled
    else {
      return []
    }
    return try settingsFolders.defaultProfileListing.defaultProfiles(
      of: [source], projectRoot: projectRoot
    ).map(\.id)
  }

  /// Why the default marketplace gives no default profile, or the default
  /// profiles that it states now: the cases of
  /// ``defaultProfileNames(of:projectRoot:)``, each with its own name, for the
  /// text of a load with no profile (``ProfileChoices``). The read makes no
  /// network request, and it does not change which profiles are the defaults.
  ///
  /// - Parameters:
  ///   - sources: The merged marketplace list.
  ///   - projectRoot: The folder of the project when `sources` is a project
  ///     list, or `nil` for the list of the user.
  /// - Returns: The case.
  func defaults(of sources: [MarketplaceSource], projectRoot: URL?) -> ProfileChoices.Defaults {
    guard let shipped = shippedDefaultMarketplace() else {
      return .noMarketplaceShipped
    }
    guard let source = sources.first(where: { $0.url == shipped.url }) else {
      return .notListed
    }
    guard source.enabled else {
      return .turnedOff
    }
    do {
      let names = try defaultProfileNames(of: sources, projectRoot: projectRoot)
      guard names.isEmpty else {
        return .stated(names: names)
      }
    } catch {
      return .unusable(
        message: (error as? MarketplaceDefaultProfilesError)?.message ?? String(describing: error))
    }
    return hasCopy(of: source, projectRoot: projectRoot) ? .noneStated : .notCloned
  }

  /// Tells if this Mac has the content of a marketplace: the snapshot of a
  /// clone, or the folder of a local folder marketplace.
  ///
  /// - Parameters:
  ///   - source: The marketplace.
  ///   - projectRoot: The folder of the project when the marketplace is of a
  ///     project list, or `nil`.
  /// - Returns: `true` when the root of the marketplace is a folder on the disk.
  private func hasCopy(of source: MarketplaceSource, projectRoot: URL?) -> Bool {
    guard let root = layers(of: [source], projectRoot: projectRoot).first?.marketplaceRoot else {
      return false
    }
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory)
      && isDirectory.boolValue
  }

  /// The `config.yaml` that a change of the marketplace list, and of the
  /// `profile` key, must go to for a working directory
  /// (``ConfigurationLoader/fileInEffect(of:)``).
  ///
  /// - Parameter cwd: The working directory, or `nil` for the user level.
  /// - Returns: The two files; `nil` for each when the files of the
  ///   configuration do not read. The load reports that error itself.
  func filesInEffect(cwd: URL?) -> (marketplaces: ProfileChoices.File?, profile: ProfileChoices.File?) {
    let loader = ConfigurationLoader(
      settingsFolders: settingsFolders,
      workingDirectory: cwd ?? SettingsStore.placeholderDirectory)
    return (
      try? loader.fileInEffect(of: MarketplacesSettingKey.keyPath),
      try? loader.fileInEffect(of: ProfileConfiguration.keyPath)
    )
  }

  /// The default marketplace of the host: the first marketplace of the list
  /// that the host ships.
  ///
  /// - Returns: The marketplace, or `nil` when the host ships no marketplace
  ///   or the list does not load. A log record tells of such a failure.
  func shippedDefaultMarketplace() -> MarketplaceSource? {
    let loader = ConfigurationLoader(
      settingsFolders: settingsFolders, workingDirectory: SettingsStore.placeholderDirectory)
    do {
      return try loader.shippedMarketplaceSources().first
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "The shipped marketplace list does not load. The agent has no default profile.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return nil
    }
  }

  /// Makes the marketplace store that follows the list of a registry, with the skills
  /// layout and the default policy.
  ///
  /// - Parameters:
  ///   - registry: The registry that has the list.
  ///   - cacheDirectory: The skills marketplace cache.
  ///   - environment: The environment that names the read-only seed folder.
  ///   - stack: The dotfolder stack whose highest user layer holds the facts file of the
  ///     marketplaces, which keeps the tags and the `enabled` of a marketplace of a list that the
  ///     user cannot write (``factsStack(of:)``), or a stack with no layer for a store that keeps
  ///     no facts.
  ///   - transport: The git transport. The default is ``makeTransport()``. A test gives a
  ///     remote that does not answer.
  /// - Returns: The store. The init reads nothing and does no fetch.
  static func makeLiveStore(
    over registry: MarketplaceRegistry, cacheDirectory: URL, environment: [String: String],
    stack: any DotfolderStacking, fetchTimeout: Duration,
    transport: any GitTransport = makeTransport()
  ) -> LiveMarketplaceStore {
    _ = gitConfigIsolation
    return LiveMarketplaceStore(
      registry: registry, layout: SkillMarketplaceLayout.skills, cacheDirectory: cacheDirectory,
      policy: policy(fetchTimeout: fetchTimeout), transport: transport, environment: environment, stack: stack)
  }

  /// The dotfolder stack whose one layer holds the facts file of the marketplaces: the user layer
  /// of the configuration (``SettingsFolders/userConfigurationLayer``). The file is
  /// `marketplaces.facts.yaml` in its root (Marketplaces 9d4cee1), and the endpoint of each
  /// session watches it through this layer.
  ///
  /// - Parameter settingsFolders: The settings folders of the host.
  /// - Returns: The stack.
  static func factsStack(of settingsFolders: SettingsFolders) -> DotfolderStack {
    DotfolderStack(layers: [settingsFolders.userConfigurationLayer])
  }

  /// Makes the git transport of each marketplace store of the host: libgit2 with the
  /// cancellable socket stream of the Marketplace module.
  ///
  /// With this stream, a cancel, a skip of the launch sync (``MarketplaceLaunchSync/skip()``)
  /// and a `stop()` of a store end a call to a server that keeps the connection open and
  /// sends nothing. The registration is for the whole process, and the last one wins. The host
  /// registers no socket stream of its own, thus the stream stays in use.
  /// `LibGit2Transport.isCancellableStreamRegistered` tells it, and the doctor shows it
  /// (``MarketplacesDoctor``).
  ///
  /// - Returns: The transport.
  static func makeTransport() -> LibGit2Transport {
    LibGit2Transport(stream: .cancellableStream)
  }

  /// The status of the isolation of libgit2 from the git config files of
  /// the user and of the system (`fmacp_git_isolate_config`): 0, or a
  /// negative libgit2 error code. The first store of the process sets it,
  /// before its first git call, and the setting stays for the life of the
  /// process.
  ///
  /// A marketplace needs no setting of a git config file. In the App
  /// Sandbox, libgit2 looks for the global config in the home of the passwd
  /// entry, and the sandbox cannot read it there: each remote read then
  /// fails with `GIT_ENOTFOUND`, and no clone moves to its remote head.
  static let gitConfigIsolation: Int32 = {
    let status = fmacp_git_isolate_config()
    if status < 0 {
      ACPAgentTelemetry.logger(.configuration).warning(
        "libgit2 did not take the empty git config search path. A git config file can stop the marketplace sync.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(status)"])
    }
    return status
  }()
}
