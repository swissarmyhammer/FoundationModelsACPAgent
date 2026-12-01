import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills

/// One step of the first clone of the marketplaces that give the default
/// profiles (``ProfileMarketplaces/startAtLaunch(cwd:reporting:)``).
public enum ProfileMarketplaceProgress: Sendable, Hashable {
  /// The first clone starts. The value is the display id of each
  /// marketplace that has no snapshot on this machine yet.
  case cloning(ids: [String])

  /// The store is done with one marketplace: it installed a snapshot
  /// (`updated`), or it could not (`failed`).
  case finished(MarketplaceEvent)
}

/// The marketplace layer of the profiles (D226): the `profiles` folder at
/// the root of each marketplace of the merged `tools.skills.marketplaces`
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
/// older writer of Extras wrote has no `profiles` folder: the host calls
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

  /// The merged `tools.skills.marketplaces` list of a working directory.
  ///
  /// - Parameter cwd: The working directory, or `nil` for the list of the
  ///   user level.
  /// - Returns: The list, or none when the configuration does not load. A
  ///   log record tells of such a failure; the load of the configuration
  ///   reports the error itself.
  public func sources(cwd: URL?) -> [MarketplaceSource] {
    let loader = ConfigurationLoader(
      settingsFolders: settingsFolders,
      workingDirectory: cwd ?? SettingsStore.placeholderDirectory)
    do {
      return try loader.marketplaceSources()
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "The marketplace list does not load. The profiles have no marketplace layer.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return []
    }
  }

  /// The `profiles` folder of each marketplace of a list that has a layer
  /// on this machine, the marketplace with the highest precedence (the
  /// last of the list) first. The read makes no network request.
  ///
  /// Each folder is the `MarketplaceLayer.profilesDirectory` of Extras: the
  /// `profiles` folder of the snapshot of a git marketplace, or the
  /// `profiles` folder at the root of a local folder marketplace (in the
  /// folder that its `path` names, when it has a `path`). The folder is not
  /// always in the layer root: a local folder marketplace with no `path` has
  /// the layer root `<folder>/skills`, but its profiles in
  /// `<folder>/profiles`.
  ///
  /// - Parameter sources: The marketplace list.
  /// - Returns: The folders. A folder can be missing on the disk.
  public func folders(of sources: [MarketplaceSource]) -> [URL] {
    guard !sources.isEmpty else {
      return []
    }
    return makeStore(of: sources).marketplaceLayers().reversed().map(\.profilesDirectory)
  }

  /// Starts the marketplace store of the list of a working directory one
  /// time at launch, and waits for the end.
  ///
  /// The call has three parts:
  /// 1. It clones each git marketplace that has no snapshot on this
  ///    machine yet. The first launch has no clone, thus no profile, and
  ///    `progress` gets each step of this clone. A clone that fails keeps no
  ///    snapshot, and the choice then has no default profile.
  /// 2. `MarketplaceStore.start()` writes again each snapshot that an older
  ///    writer of Extras wrote, from the cached repository, with no network.
  ///    Such a snapshot has no `profiles` folder until then.
  /// 3. `MarketplaceStore.start()` runs its update pass: it fetches each
  ///    marketplace whose remote head differs from its snapshot. With no
  ///    network the pass fails, and the store keeps the last good snapshot.
  ///
  /// Then the call stops the store. The skills of each session keep the
  /// snapshots up to date after the launch.
  ///
  /// The skills of each session write the same cache folders. Each write of
  /// a marketplace folder holds the writer lock of Extras on that folder,
  /// also across processes, thus two stores never write one folder at the
  /// same time. A store that finds the lock held does not wait: that pass
  /// fails, and the folder keeps its last good snapshot. The first model
  /// choice runs before the first session of the host, thus in this
  /// process no session store writes at the same time.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of
  ///     the user level.
  ///   - progress: Gets each step of the first clone. A log record tells of
  ///     each step too.
  public func startAtLaunch(
    cwd: URL?, reporting progress: @Sendable (ProfileMarketplaceProgress) -> Void = { _ in }
  ) async {
    let sources = sources(cwd: cwd)
    guard !sources.isEmpty else {
      return
    }
    let store = makeStore(of: sources)
    await cloneMissing(of: sources, with: store, reporting: progress)
    await store.start()
    await store.stop()
  }

  /// Clones each git marketplace of a list that has no snapshot on this
  /// machine yet, and waits for the end.
  ///
  /// - Parameters:
  ///   - sources: The list.
  ///   - store: The store of the list.
  ///   - progress: Gets each step of the clone.
  private func cloneMissing(
    of sources: [MarketplaceSource], with store: MarketplaceStore,
    reporting progress: @Sendable (ProfileMarketplaceProgress) -> Void
  ) async {
    let missing = MarketplaceStore.listings(
      of: sources, cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory
    ).filter { $0.key != nil && !$0.isLocalFolder && $0.currentSha == nil }
    guard !missing.isEmpty else {
      return
    }
    Self.report(.cloning(ids: missing.map(\.id)), to: progress)
    for marketplace in missing {
      for event in await store.update(marketplace.id) {
        Self.report(.finished(event), to: progress)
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

  /// Makes the store of a list over the cache of the home: the store that
  /// the skills of each session make too (``makeStore(of:cacheDirectory:environment:)``).
  ///
  /// - Parameter sources: The list.
  /// - Returns: The store. The init reads the cache on the disk and does
  ///   no fetch.
  private func makeStore(of sources: [MarketplaceSource]) -> MarketplaceStore {
    Self.makeStore(
      of: sources, cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory,
      environment: settingsFolders.environment)
  }

  /// Makes the marketplace store of a list: the skills layout, the default
  /// policy and the libgit2 transport. The skills of each session and the
  /// profiles read the marketplaces through a store of this one shape, thus
  /// both read the same cache folders.
  ///
  /// - Parameters:
  ///   - sources: The list.
  ///   - cacheDirectory: The skills marketplace cache.
  ///   - environment: The environment that names the read-only seed folder.
  /// - Returns: The store.
  static func makeStore(
    of sources: [MarketplaceSource], cacheDirectory: URL, environment: [String: String]
  ) -> MarketplaceStore {
    MarketplaceStore(
      sources: sources, layout: SkillMarketplaceLayout.skills, cacheDirectory: cacheDirectory,
      policy: MarketplacePolicy(), transport: LibGit2Transport(), environment: environment)
  }

  /// Gives one step of the clone to the progress and to the log.
  ///
  /// - Parameters:
  ///   - step: The step.
  ///   - progress: The progress.
  private static func report(
    _ step: ProfileMarketplaceProgress, to progress: @Sendable (ProfileMarketplaceProgress) -> Void
  ) {
    ACPAgentTelemetry.logger(.configuration).info(
      "The first clone of the profile marketplaces made a step.",
      metadata: [ACPAgentTelemetry.LogMetadataKey.eventKind: "\(step)"])
    progress(step)
  }
}
