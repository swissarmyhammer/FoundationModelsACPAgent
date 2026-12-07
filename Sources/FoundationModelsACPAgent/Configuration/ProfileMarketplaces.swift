import CGitConfigIsolation
import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills

/// One step of the sync of the marketplaces that give the default profiles
/// at launch (``ProfileMarketplaces/startAtLaunch(cwd:reporting:)``).
public enum ProfileMarketplaceProgress: Sendable, Hashable {
  /// The first clone starts. The value is the display id of each
  /// marketplace that has no snapshot on this machine yet.
  case cloning(ids: [String])

  /// The store is done with one marketplace: it installed a snapshot
  /// (`updated`), or it could not (`failed`). A `failed` event of the update
  /// pass tells that the launch uses the snapshot that the machine has, which
  /// is not current, or no snapshot.
  case finished(MarketplaceEvent)
}

/// The marketplace layer of the profiles (D226): the `profiles` folder at
/// the root of each marketplace of the merged `tools.marketplaces`
/// list.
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
/// ``startAtLaunch(cwd:reporting:)`` before its first model choice.
public struct ProfileMarketplaces: Sendable {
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

  /// The list of ``sources(cwd:)``, and the folder of its project.
  ///
  /// The cache has its own data for each project list. Thus a read of the cache
  /// needs the folder, but only when the project layer holds the list.
  ///
  /// - Parameter cwd: The working directory, or `nil` for the list of the user
  ///   level.
  /// - Returns: The list, and `cwd` when the project layer holds the list, or
  ///   `nil` for the list of the user.
  func list(cwd: URL?) -> (sources: [MarketplaceSource], projectRoot: URL?) {
    let loader = ConfigurationLoader(
      settingsFolders: settingsFolders,
      workingDirectory: cwd ?? SettingsStore.placeholderDirectory)
    do {
      let list = try loader.marketplaceList()
      return (list.sources, list.isOfProject ? cwd : nil)
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "The marketplace list does not load. The profiles have no marketplace layer.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return ([], nil)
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
      of: sources, layout: SkillMarketplaceLayout.skills, policy: Self.policy, projectRoot: projectRoot,
      cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      environment: settingsFolders.environment
    ).reversed()
  }

  /// What each marketplace store and each read of the cache permits.
  private static var policy: MarketplacePolicy {
    MarketplacePolicy()
  }

  /// Syncs each marketplace of the list of a working directory to its remote
  /// head one time at launch, and waits for the end.
  ///
  /// A project list syncs through a `FolderMarketplaceStore`
  /// (``startProjectList(of:projectRoot:reporting:)``), because a
  /// `MarketplaceStore` writes to the data of the USER list in the cache.
  ///
  /// The router reads the profiles after this call, thus the profiles are
  /// the profiles of the remote head when the network lets the store read
  /// it. The call has three parts:
  /// 1. `progress` gets ``ProfileMarketplaceProgress/cloning(ids:)`` with
  ///    each git marketplace that has no snapshot on this machine yet. The
  ///    first launch has no clone, thus no profile.
  /// 2. `MarketplaceStore.update()` brings each git marketplace to its
  ///    remote head: the first clone, and the fetch of a clone whose remote
  ///    head differs from its snapshot. `progress` gets each event as
  ///    ``ProfileMarketplaceProgress/finished(_:)``. A marketplace that is
  ///    already at its head gives no event. A failed update keeps the
  ///    snapshot that the machine has, which is not current, or no snapshot
  ///    after a failed first clone. A log record tells of each failure with
  ///    its error text, thus the host can tell why a profile is missing.
  /// 3. `MarketplaceStore.start()` writes again each snapshot that an older
  ///    writer wrote, from the cached repository, with no network.
  ///    Such a snapshot has no `profiles` folder until then. Its pass reads
  ///    the remote head again and fetches nothing after a good update.
  ///
  /// Then the call stops the store. The skills of each session keep the
  /// snapshots up to date after the launch.
  ///
  /// Each store of the process reads no git config file of the user or of
  /// the system (``gitConfigIsolation``). In the App Sandbox such a read
  /// failed each remote read, thus no clone moved to its remote head.
  ///
  /// The skills of each session write the same cache folders. Each write of
  /// a marketplace folder holds the writer lock of the store on that folder,
  /// also across processes, thus two stores never write one folder at the
  /// same time. A store that finds the lock held does not wait: that pass
  /// fails, and the folder keeps its last good snapshot. The first model
  /// choice runs before the first session of the host, thus in this
  /// process no session store writes at the same time.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of
  ///     the user level.
  ///   - progress: Gets the marketplaces of the first clone and each event
  ///     of the update. A log record tells of each step too.
  public func startAtLaunch(
    cwd: URL?, reporting progress: @Sendable (ProfileMarketplaceProgress) -> Void = { _ in }
  ) async {
    let (sources, projectRoot) = list(cwd: cwd)
    guard !sources.isEmpty else {
      return
    }
    let missing = listings(of: sources, projectRoot: projectRoot)
      .filter { $0.key != nil && !$0.isLocalFolder && $0.currentSha == nil }
    if !missing.isEmpty {
      Self.report(.cloning(ids: missing.map(\.id)), to: progress)
    }
    if let projectRoot {
      await startProjectList(of: sources, projectRoot: projectRoot, reporting: progress)
      return
    }
    let store = makeStore(of: sources)
    for event in await store.update() {
      Self.report(.finished(event), to: progress)
    }
    await store.start()
    await store.stop()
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

  /// Does the automatic pass of a project list one time, and waits for the end.
  ///
  /// A `FolderMarketplaceStore` gives no events. Thus the call compares the
  /// listings before and after the pass: a marketplace with an error gives
  /// `failed`, and a marketplace with a new commit gives `updated`.
  ///
  /// - Parameters:
  ///   - sources: The project list, which is not empty.
  ///   - projectRoot: The folder of the project.
  ///   - progress: Gets each event.
  private func startProjectList(
    of sources: [MarketplaceSource], projectRoot: URL,
    reporting progress: @Sendable (ProfileMarketplaceProgress) -> Void
  ) async {
    let before = listings(of: sources, projectRoot: projectRoot)
    let lease = MarketplaceLease(
      of: sources, workingDirectory: projectRoot,
      cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      environment: settingsFolders.environment)
    await lease.start()
    await lease.stop()
    for (old, new) in zip(before, listings(of: sources, projectRoot: projectRoot)) {
      if let error = new.lastError {
        Self.report(
          .finished(.failed(id: new.id, error: error, keptVersion: new.currentSha)), to: progress)
      } else if let sha = new.currentSha, sha != old.currentSha {
        Self.report(.finished(.updated(id: new.id, from: old.currentSha, to: sha)), to: progress)
      }
    }
  }

  /// The first model choice of a host: the start of the marketplaces at
  /// launch (``startAtLaunch(cwd:reporting:)``), then
  /// ``fallbackName(cwd:using:)``.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of
  ///     the user level.
  ///   - source: The source of the fit of a profile, or `nil` when no fit
  ///     can be read.
  ///   - progress: Gets each step of the first clone.
  /// - Returns: The name of a default profile.
  public func firstModelChoice(
    cwd: URL?, using source: (any ProfileFitEstimating)?,
    reporting progress: @Sendable (ProfileMarketplaceProgress) -> Void = { _ in }
  ) async -> String {
    await startAtLaunch(cwd: cwd, reporting: progress)
    return await fallbackName(cwd: cwd, using: source)
  }

  /// The choice of ``DefaultProfiles/fallbackName(using:from:)`` over the
  /// profiles of the layers (``ProfileLayers/list(cwd:)``), with no start of
  /// the marketplaces.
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
  ///   - source: The source of the fit of a profile, or `nil` when no fit
  ///     can be read.
  /// - Returns: The name of a default profile.
  public func fallbackName(cwd: URL?, using source: (any ProfileFitEstimating)?) async -> String {
    await DefaultProfiles.fallbackName(
      using: source,
      from: ProfileLayers(settingsFolders: settingsFolders).list(cwd: cwd).compactMap(\.profile))
  }

  /// Makes the store of a list over the cache of the home, with the skills
  /// layout, the default policy and the libgit2 transport. Its data in the
  /// cache is the data of the USER list, thus only the USER list can sync with it.
  ///
  /// - Parameter sources: The list.
  /// - Returns: The store. The init reads the cache on the disk and does
  ///   no fetch.
  private func makeStore(of sources: [MarketplaceSource]) -> MarketplaceStore {
    _ = Self.gitConfigIsolation
    return MarketplaceStore(
      sources: sources, layout: SkillMarketplaceLayout.skills,
      cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      policy: Self.policy, transport: LibGit2Transport(),
      environment: settingsFolders.environment)
  }

  /// Makes the marketplace store that follows the list of a registry, with the
  /// layout, the policy and the transport of
  /// ``makeStore(of:)``.
  ///
  /// - Parameters:
  ///   - registry: The registry that has the list.
  ///   - cacheDirectory: The skills marketplace cache.
  ///   - environment: The environment that names the read-only seed folder.
  ///   - transport: The git transport. A test gives a remote that does not answer.
  /// - Returns: The store. The init reads nothing and does no fetch.
  static func makeLiveStore(
    over registry: MarketplaceRegistry, cacheDirectory: URL, environment: [String: String],
    transport: any GitTransport = LibGit2Transport()
  ) -> LiveMarketplaceStore {
    _ = gitConfigIsolation
    return LiveMarketplaceStore(
      registry: registry, layout: SkillMarketplaceLayout.skills, cacheDirectory: cacheDirectory,
      policy: policy, transport: transport, environment: environment)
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

  /// Gives one step of the sync to the progress and to the log. A failure is
  /// a warning, with its error text and the snapshot that the launch keeps.
  ///
  /// - Parameters:
  ///   - step: The step.
  ///   - progress: The progress.
  private static func report(
    _ step: ProfileMarketplaceProgress, to progress: @Sendable (ProfileMarketplaceProgress) -> Void
  ) {
    // A marketplace event carries no URL and no credential, thus the log
    // shows it whole: the id, the error text and the kept version.
    let logger = ACPAgentTelemetry.logger(.configuration)
    if case .finished(.failed) = step {
      logger.warning(
        "A profile marketplace is not current. The launch uses the snapshot that the machine has.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(step)"])
    } else {
      logger.info(
        "The sync of the profile marketplaces made a step.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(step)"])
    }
    progress(step)
  }
}
