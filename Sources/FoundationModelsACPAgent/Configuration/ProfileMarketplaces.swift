import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills

/// One step of the first clone of the marketplaces that give the default
/// profiles (``ProfileMarketplaces/cloneMissing(cwd:reporting:)``).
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
/// the first clone there is no profile in the layer: the host calls
/// ``cloneMissing(cwd:reporting:)`` before its first model choice.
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
  /// - Parameter sources: The marketplace list.
  /// - Returns: The folders. A folder can be missing on the disk.
  public func folders(of sources: [MarketplaceSource]) -> [URL] {
    guard !sources.isEmpty else {
      return []
    }
    return makeStore(of: sources).marketplaceLayers().reversed().map {
      Self.root(of: $0).appendingPathComponent(ProfileFile.folderName, isDirectory: true)
    }
  }

  /// The prefix of the URL of a local folder marketplace.
  private static let fileScheme = "file://"

  /// The root folder of one marketplace: the folder that holds its
  /// `profiles` folder.
  ///
  /// A git marketplace is a snapshot in the cache, and the root of its
  /// layer is the root of the snapshot. A local folder marketplace is read
  /// directly, and the root of its layer is its `skills` folder (or the
  /// folder that the `path` field names), thus the root of the marketplace
  /// is the folder that its `file://` URL names.
  ///
  /// - Parameter layer: The layer of the marketplace.
  /// - Returns: The folder.
  private static func root(of layer: MarketplaceLayer) -> URL {
    let url = layer.provenance.url
    guard layer.isWatchable, url.hasPrefix(fileScheme) else {
      return layer.layer.root
    }
    return URL(fileURLWithPath: String(url.dropFirst(fileScheme.count)), isDirectory: true)
  }

  /// Clones each git marketplace of the list of a working directory that
  /// has no snapshot on this machine yet, and waits for the end.
  ///
  /// The first launch has no clone, thus no profile: the first model
  /// choice calls this first. A marketplace that has a snapshot needs no
  /// wait, thus a later launch makes no network request here; the skills
  /// of each session keep the snapshot up to date. A clone that fails
  /// keeps no snapshot, and the choice then has no default profile.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the list, or `nil` for the list of
  ///     the user level.
  ///   - progress: Gets each step of the clone. A log record tells of each
  ///     step too.
  public func cloneMissing(
    cwd: URL?, reporting progress: @Sendable (ProfileMarketplaceProgress) -> Void = { _ in }
  ) async {
    let sources = sources(cwd: cwd)
    let missing = MarketplaceStore.listings(
      of: sources, cacheDirectory: settingsFolders.home.skillsMarketplaceCacheDirectory
    ).filter { $0.key != nil && !$0.isLocalFolder && $0.currentSha == nil }
    guard !missing.isEmpty else {
      return
    }
    Self.report(.cloning(ids: missing.map(\.id)), to: progress)
    for event in await makeStore(of: sources).update() {
      Self.report(.finished(event), to: progress)
    }
  }

  /// The first model choice of a host: the first clone of the missing
  /// marketplaces (``cloneMissing(cwd:reporting:)``), then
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
    await cloneMissing(cwd: cwd, reporting: progress)
    return await fallbackName(cwd: cwd, using: source)
  }

  /// The choice of ``DefaultProfiles/fallbackName(using:from:)`` over the
  /// profiles of the layers (``ProfileLayers/list(cwd:)``), with no clone.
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
