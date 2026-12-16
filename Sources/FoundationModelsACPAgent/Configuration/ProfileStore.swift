import Foundation
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills
import Synchronization

/// The layer of a profile file, highest precedence first.
public enum ProfileLayer: String, Codable, CaseIterable, Sendable {
  /// The project layer: `<cwd>/.<name>/profiles/`.
  case project

  /// The user layer: the `profiles` folder of the user layer of
  /// ``SettingsFolders``.
  case user

  /// The marketplace layer: the `profiles` folder of each marketplace of
  /// the `tools.marketplaces` list (``SettingsProfileMarketplaces``). It
  /// holds the default profiles that each marketplace states in its
  /// `MARKETPLACE.md` (``ProfileLayers/defaultNames(cwd:)``), and it is
  /// read-only.
  case marketplace

  /// The layer of a settings level.
  ///
  /// - Parameter level: The level.
  init(_ level: SettingsLevel) {
    switch level {
    case .user: self = .user
    case .session: self = .project
    }
  }
}

/// One profile of the list: the file of the first layer that has the name.
public struct ProfileEntry: Sendable {
  /// The name of the profile.
  public let name: String

  /// The layer of the file.
  public let layer: ProfileLayer

  /// The id of the marketplace that gives the file, as the marketplace
  /// registry has it (`MarketplaceEntry.id`), or `nil` for a file of the
  /// project layer or the user layer.
  public let marketplaceId: String?

  /// The path of the file.
  public let path: String

  /// The profile, or the error of the file.
  public let result: Result<ProfileDefinition, ProfileFileError>

  /// The `requires` value of the file: the lowest version of the agent
  /// that can load the profile, or `nil` when the file has no such key or
  /// does not decode.
  public let requires: AgentVersion?

  /// The profile, or `nil` when the file does not decode.
  public var profile: ProfileDefinition? {
    try? result.get()
  }

  /// The error of the file, or `nil` when it decodes.
  public var error: ProfileFileError? {
    guard case .failure(let error) = result else { return nil }
    return error
  }
}

/// A change of the file of a profile.
enum ProfileFileChange: Sendable {
  /// The full new text of the file. The file keeps the text as it is.
  case text(String)

  /// The keys to set. An update keeps each other key of the file, and writes
  /// the file again with no comment.
  case keys([String: YAMLValue])
}

/// A call of the profile store that it cannot do.
public enum ProfileStoreError: Error, Equatable, Sendable, CustomStringConvertible {
  /// No layer has a profile with the name. `available` is each name that a
  /// layer has.
  case unknownProfile(name: String, available: [String])

  /// The name is not a plain file name: it is empty, starts with a dot, or
  /// holds a `/`.
  case invalidName(String)

  /// The layer has no file of the profile, thus there is nothing to update
  /// or to delete.
  case noProfileFile(name: String, layer: ProfileLayer)

  /// The layer has a file of the profile, thus an add cannot make it.
  case profileExists(name: String, layer: ProfileLayer)

  /// The settings folders give no folder for the level.
  case noLayer(SettingsLevel)

  /// A human-readable reason that names the profile.
  public var description: String {
    switch self {
    case .unknownProfile(let name, let available):
      "no profile is named \"\(name)\"; the profiles are: \(available.joined(separator: ", "))"
    case .invalidName(let name):
      "\"\(name)\" is not a profile name: a name is a file name, with no \"/\" and no leading \".\""
    case .noProfileFile(let name, let layer):
      "the \(layer.rawValue) layer has no file of the profile \"\(name)\""
    case .profileExists(let name, let layer):
      "the \(layer.rawValue) layer has a file of the profile \"\(name)\""
    case .noLayer(let level):
      SettingsStoreError.noLayer(level).description
    }
  }
}

/// One change of the profile files that ``ProfileStore/changes()`` sends.
public struct ProfileChange: Equatable, Sendable {
  /// The level whose profiles changed.
  public let level: SettingsLevel

  /// The profile that a save or a delete changed, or `nil` when a file of
  /// the level changed from outside.
  public let name: String?

  /// Makes a change.
  ///
  /// - Parameters:
  ///   - level: The level whose profiles changed.
  ///   - name: The changed profile, or `nil` for an outside change.
  public init(level: SettingsLevel, name: String?) {
    self.level = level
    self.name = name
  }
}

/// The reads of the profile files: the project layer, the user layer, then
/// the marketplace layer. The first layer that has a name wins, as a whole
/// file, with no merge across layers.
///
/// The project folder and the user folder are the `profiles` folders of the
/// layers of the configuration stack of ``SettingsFolders``. The marketplace
/// layer is the `profiles` folder of each marketplace of the merged
/// `tools.marketplaces` list (``SettingsProfileMarketplaces``); a later
/// marketplace of the list wins over an earlier one. The marketplace layer
/// holds the default profiles, and the agent has no compiled profile (D226).
///
/// A file whose `requires` is higher than ``agentVersion`` is not listed,
/// and a lower layer with the name applies; ``unsupported(cwd:)`` gives
/// each such file. Each read reads the disk at the time of the call, thus
/// it needs no cache and no watch.
public struct ProfileLayers: Sendable {
  /// The folder of the profile files in a layer and in a marketplace.
  public static let folderName = ProfileFile.folderName

  /// The extension of a profile file.
  public static let fileExtension = ProfileFile.fileExtension

  /// The settings folders of the host.
  public let settingsFolders: SettingsFolders

  /// The version of the agent that reads the files.
  public let agentVersion: AgentVersion

  /// The marketplace list of the marketplace layer, or `nil` for the merged
  /// `tools.marketplaces` list of the working directory of each read.
  let marketplaceSources: [MarketplaceSource]?

  /// Makes the reads over the folders of a host.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host.
  ///   - agentVersion: The version of the agent, which a `requires` key
  ///     is compared with. The default is ``AgentVersion/current``.
  ///   - marketplaceSources: The marketplace list of the marketplace
  ///     layer, or `nil` (the default) for the merged list of the working
  ///     directory of each read. A loader that decoded the configuration
  ///     gives its list.
  public init(
    settingsFolders: SettingsFolders, agentVersion: AgentVersion = .current,
    marketplaceSources: [MarketplaceSource]? = nil
  ) {
    self.settingsFolders = settingsFolders
    self.agentVersion = agentVersion
    self.marketplaceSources = marketplaceSources
  }

  /// Decodes the text of a profile file, as each read of a layer does.
  ///
  /// - Parameters:
  ///   - text: The text of the file.
  ///   - name: The name of the profile: the name of the file without its
  ///     extension.
  ///   - path: The path of the file, for the errors.
  /// - Returns: The profile.
  /// - Throws: ``ProfileFileError``.
  public static func profile(ofText text: String, name: String, path: String)
    throws(ProfileFileError) -> ProfileDefinition
  {
    try ProfileFile.definition(ofText: text, name: name, path: path)
  }

  /// Every available profile, one entry for each name: the file of the
  /// first layer that has it, with a `requires` that this agent meets. The
  /// default profiles of the marketplace (``defaultNames(cwd:)``) come
  /// first, in their order, then the other names in name order.
  ///
  /// - Parameter cwd: The working directory of the project layer and of
  ///   the marketplace list, or `nil` for the user level only.
  /// - Returns: The entries.
  public func list(cwd: URL?) -> [ProfileEntry] {
    var seen = Set<String>()
    let entries = allEntries(cwd: cwd).filter(isSupported).filter { seen.insert($0.name).inserted }
    let defaults = defaultNames(cwd: cwd)
    return entries.sorted { lhs, rhs in
      let left = defaults.firstIndex(of: lhs.name) ?? defaults.count
      let right = defaults.firstIndex(of: rhs.name) ?? defaults.count
      return left == right ? lhs.name < rhs.name : left < right
    }
  }

  /// Each profile file that this agent cannot load: its `requires` is
  /// higher than ``agentVersion``. ``list(cwd:)`` does not list them. The
  /// `diagnostics` of the models endpoint gives a finding for each one.
  ///
  /// These are the files of ``notLoaded(cwd:)`` that have no error: a file
  /// with an error has no `requires`.
  ///
  /// - Parameter cwd: The working directory, or `nil`.
  /// - Returns: The entries, in layer order.
  public func unsupported(cwd: URL?) -> [ProfileEntry] {
    notLoaded(cwd: cwd).filter { $0.error == nil }
  }

  /// Each profile file that does not load: the file has an error, or its
  /// `requires` is higher than ``agentVersion``. The models endpoint gives a
  /// diagnostic for each one.
  ///
  /// - Parameter cwd: The working directory, or `nil`.
  /// - Returns: The entries, in layer order. Each entry of
  ///   ``unsupported(cwd:)`` is one of them.
  func notLoaded(cwd: URL?) -> [ProfileEntry] {
    allEntries(cwd: cwd).filter { $0.error != nil || !isSupported($0) }
  }

  /// The layers that have a file of a profile, also when the file does not
  /// load.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - cwd: The working directory, or `nil`.
  /// - Returns: The layers.
  func layers(holding name: String, cwd: URL?) -> Set<ProfileLayer> {
    Set(allEntries(cwd: cwd).filter { $0.name == name }.map(\.layer))
  }

  /// The names of every available profile, in the order of ``list(cwd:)``.
  ///
  /// - Parameter cwd: The working directory of the project layer, or `nil`.
  /// - Returns: The names.
  public func names(cwd: URL?) -> [String] {
    list(cwd: cwd).map(\.name)
  }

  /// What can give the agent a profile when it has none: the marketplace of
  /// the default profiles and why it gives none, each profile of
  /// ``list(cwd:)`` that decodes, and the `config.yaml` that a change must go
  /// to. The read makes no network request.
  ///
  /// - Parameter cwd: The working directory, or `nil`.
  /// - Returns: The choices.
  func choices(cwd: URL?) -> ProfileChoices {
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: settingsFolders)
    let marketplaceList = marketplaces.list(cwd: cwd)
    let files = marketplaces.filesInEffect(cwd: cwd)
    return ProfileChoices(
      defaultMarketplace: marketplaces.shippedDefaultMarketplace()?.url,
      defaults: marketplaces.defaults(
        of: marketplaceSources ?? marketplaceList.sources, projectRoot: marketplaceList.projectRoot),
      found: list(cwd: cwd).filter { $0.error == nil }.map(\.name),
      marketplacesFile: files.marketplaces, profileFile: files.profile)
  }

  /// The profile of a name: the file of the first layer that has it.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - cwd: The working directory of the project layer, or `nil`.
  /// - Returns: The profile.
  /// - Throws: ``ProfileStoreError/unknownProfile(name:available:)`` when
  ///   no layer has the name; ``ProfileFileError`` when its file does not
  ///   decode.
  public func read(_ name: String, cwd: URL?) throws -> ProfileDefinition {
    guard let entry = entry(named: name, cwd: cwd) else {
      throw ProfileStoreError.unknownProfile(name: name, available: names(cwd: cwd))
    }
    return try entry.result.get()
  }

  /// The entry of a name in ``list(cwd:)``.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - cwd: The working directory of the project layer, or `nil`.
  /// - Returns: The entry, also when its file does not decode, or `nil` when
  ///   the list does not have the name.
  func entry(named name: String, cwd: URL?) -> ProfileEntry? {
    list(cwd: cwd).first { $0.name == name }
  }

  /// The `profiles` folder of a level.
  ///
  /// - Parameter level: The level.
  /// - Returns: The folder, or `nil` when the settings folders give no
  ///   folder for the level.
  public func folder(of level: SettingsLevel) -> URL? {
    let workingDirectory = level.workingDirectory ?? SettingsStore.placeholderDirectory
    return settingsFolders.stack(for: .configuration, workingDirectory: workingDirectory)
      .layers.first { $0.source == level.source }?
      .root.appendingPathComponent(ProfileFile.folderName, isDirectory: true)
  }

  /// The file of a profile at a level.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - level: The level.
  /// - Returns: The file, or `nil` when the level has no folder.
  func file(of name: String, level: SettingsLevel) -> URL? {
    folder(of: level)?.appendingPathComponent(
      "\(name).\(ProfileFile.fileExtension)", isDirectory: false)
  }

  /// Tells if a level has a file of a profile.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - level: The level.
  /// - Returns: `true` when the file exists, also when it does not decode.
  func hasFile(of name: String, level: SettingsLevel) -> Bool {
    file(of: name, level: level).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
  }

  /// Tells if this agent can load the file of an entry: the file has no
  /// `requires`, or its `requires` is not higher than ``agentVersion``.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: `true` when the agent can load it.
  private func isSupported(_ entry: ProfileEntry) -> Bool {
    entry.requires.map { $0 <= agentVersion } ?? true
  }

  /// The entries of every layer, highest precedence first: the project
  /// layer, the user layer, then the marketplace layer.
  ///
  /// - Parameter cwd: The working directory, or `nil`.
  /// - Returns: The entries, each file of a folder in name order.
  private func allEntries(cwd: URL?) -> [ProfileEntry] {
    fileEntries(cwd: cwd) + marketplaceEntries(cwd: cwd)
  }

  /// The entries of the files of the project layer and then the user layer.
  ///
  /// - Parameter cwd: The working directory of the project layer, or `nil`.
  /// - Returns: The entries, each file of a layer in name order.
  private func fileEntries(cwd: URL?) -> [ProfileEntry] {
    SettingsLevel.watched(cwd: cwd).reversed().flatMap { level in
      folder(of: level).map { entries(in: $0, layer: ProfileLayer(level)) } ?? []
    }
  }

  /// The default profiles that the default marketplace of the host states,
  /// from the largest to the smallest
  /// (``SettingsProfileMarketplaces/defaultProfileNames(of:projectRoot:)``).
  /// The fallback profile is one of them (D203), and the list of the
  /// profiles shows them first.
  ///
  /// A name of the list is the name of a profile of any layer: a file of the
  /// user or of the project with the name wins the load and the fit.
  ///
  /// - Parameter cwd: The working directory of the marketplace list, or
  ///   `nil` for the list of the user level.
  /// - Returns: The names. None when the default marketplace states no list,
  ///   is not in the merged list or is off, and when its list names a profile
  ///   that has no file. A log record tells of such a list.
  public func defaultNames(cwd: URL?) -> [String] {
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: settingsFolders)
    let list = marketplaces.list(cwd: cwd)
    do {
      return try marketplaces.defaultProfileNames(
        of: marketplaceSources ?? list.sources, projectRoot: list.projectRoot)
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "A marketplace states a default profile that it has no file of. The agent has no default profile.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      return []
    }
  }

  /// The entries of the `profiles` folder of each marketplace, the
  /// marketplace with the highest precedence first.
  ///
  /// - Parameter cwd: The working directory of the marketplace list, or
  ///   `nil` for the list of the user level.
  /// - Returns: The entries.
  private func marketplaceEntries(cwd: URL?) -> [ProfileEntry] {
    let marketplaces = SettingsProfileMarketplaces(settingsFolders: settingsFolders)
    let list = marketplaces.list(cwd: cwd)
    return marketplaceEntries {
      marketplaces.layers(of: marketplaceSources ?? list.sources, projectRoot: list.projectRoot)
    }
  }

  /// The entries of the `profiles` folder of each marketplace layer.
  ///
  /// The layers hold no snapshot. A sync can replace and delete a snapshot
  /// between the read of the layers and the read of a file, and then a profile
  /// looks as if it does not exist. Thus the call reads the layers again after the
  /// files. When a snapshot changed, the call reads the files one more time from
  /// the new layers.
  ///
  /// - Parameter readLayers: Reads the layers, the highest precedence first.
  /// - Returns: The entries.
  func marketplaceEntries(readingLayers readLayers: () -> [MarketplaceLayer]) -> [ProfileEntry] {
    func snapshots(_ layers: [MarketplaceLayer]) -> [String] {
      layers.map { $0.marketplaceRoot.resolvingSymlinksInPath().path }
    }
    func read(_ layers: [MarketplaceLayer]) -> [ProfileEntry] {
      layers.flatMap { marketplace in
        entries(
          in: marketplace.profilesDirectory, layer: .marketplace,
          marketplaceId: marketplace.provenance.id)
      }
    }
    let layers = readLayers()
    let before = snapshots(layers)
    let found = read(layers)
    let current = readLayers()
    return snapshots(current) == before ? found : read(current)
  }

  /// The entries of the profile files of one folder.
  ///
  /// - Parameters:
  ///   - folder: The `profiles` folder.
  ///   - layer: The layer of the folder.
  ///   - marketplaceId: The id of the marketplace of the folder, or `nil`
  ///     (the default) for a folder of no marketplace.
  /// - Returns: The entries in name order; none when there is no folder.
  ///
  /// A dotfile is left out by its name, not by `.skipsHiddenFiles`: that
  /// option also leaves out each file with the hidden flag of macOS, and
  /// iCloud sets that flag on each file of a synced `~/.config`.
  private func entries(
    in folder: URL, layer: ProfileLayer, marketplaceId: String? = nil
  ) -> [ProfileEntry] {
    let files =
      (try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil)) ?? []
    return files.filter { !$0.lastPathComponent.hasPrefix(".") }
      .filter { $0.pathExtension == ProfileFile.fileExtension }
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
      .map { file in
        Self.entry(
          of: file, name: file.deletingPathExtension().lastPathComponent, layer: layer,
          marketplaceId: marketplaceId)
      }
  }

  /// The entry of one profile file.
  ///
  /// - Parameters:
  ///   - file: The file.
  ///   - name: The name of the profile.
  ///   - layer: The layer of the file.
  ///   - marketplaceId: The id of the marketplace of the file, or `nil` (the
  ///     default) for a file of no marketplace.
  /// - Returns: The entry, with the error of a file that does not decode.
  static func entry(
    of file: URL, name: String, layer: ProfileLayer, marketplaceId: String? = nil
  ) -> ProfileEntry {
    let contents = Result { () throws(ProfileFileError) in
      try ProfileFile.contents(ofText: text(of: file), name: name, path: file.path)
    }
    return ProfileEntry(
      name: name, layer: layer, marketplaceId: marketplaceId, path: file.path,
      result: contents.map(\.definition), requires: try? contents.get().requires)
  }

  /// The text of a profile file.
  ///
  /// - Parameter file: The file.
  /// - Returns: The text.
  /// - Throws: ``ProfileFileError/unreadable(path:reason:)``.
  static func text(of file: URL) throws(ProfileFileError) -> String {
    do {
      return try String(contentsOf: file, encoding: .utf8)
    } catch {
      throw .unreadable(path: file.path, reason: error.localizedDescription)
    }
  }
}

/// The profiles of the agent: the reads of ``ProfileLayers``, a save and a
/// delete of the file of a level, and a notice of each change.
///
/// The store has the layers, the folders and the write path of
/// ``SettingsStore``: the user level and the session level of a working
/// directory (``SettingsLevel``) are the user layer and the project layer, a
/// write is an atomic write that makes the folder first, and
/// ``changes()`` gives each change of a save, a delete and an outside write
/// of a watched level (``startWatching(cwd:)``). A profile of the
/// marketplace layer is read-only: a user or project file of the same name
/// overrides it, and a delete of that file brings the marketplace one back.
public actor ProfileStore {
  /// The reads of the profile files.
  public nonisolated let layers: ProfileLayers

  /// The continuation of each open ``changes()`` stream, keyed by a token.
  private nonisolated let subscribers = Mutex<
    [UUID: AsyncStream<ProfileChange>.Continuation]
  >([:])

  /// The watch of the `profiles` folder of each watched level, keyed by
  /// the path of the folder.
  private var watchers: [String: DotfolderRootWatch] = [:]

  /// The dotfolder watch service through which the store watches the `profiles` folder of each
  /// watched level, or `nil` for no watch.
  private let watchService: DotfolderWatchService?

  /// Makes a store over the folders of a host.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host.
  ///   - watchService: The dotfolder watch service through which the store watches, or `nil` for
  ///     no watch. The default is the one service of the process, ``HostDotfolderWatch/shared``.
  public init(
    settingsFolders: SettingsFolders, watchService: DotfolderWatchService? = HostDotfolderWatch.shared
  ) {
    layers = ProfileLayers(settingsFolders: settingsFolders)
    self.watchService = watchService
  }

  // MARK: - Writes

  /// Saves the text of a profile file to a level, after a decode of the
  /// text checks it. The file keeps the text as it is.
  ///
  /// - Parameters:
  ///   - text: The text of the file.
  ///   - name: The name of the profile.
  ///   - level: The level of the file: the user layer, or the project
  ///     layer of a working directory.
  /// - Returns: The entry of the saved file.
  /// - Throws: ``ProfileStoreError/invalidName(_:)``,
  ///   ``ProfileStoreError/noLayer(_:)``, ``ProfileFileError`` for a text
  ///   that does not decode, or the error of the write. After an error, no
  ///   file changes.
  @discardableResult
  public func save(text: String, as name: String, level: SettingsLevel) throws -> ProfileEntry {
    try write(.text(text), to: writableFile(of: name, level: level), as: name, level: level)
  }

  /// Saves a change to a level as the whole file: no key of an earlier file
  /// stays.
  ///
  /// - Parameters:
  ///   - change: The text or the keys of the file.
  ///   - name: The name of the profile.
  ///   - level: The level of the file.
  /// - Returns: The entry of the saved file.
  /// - Throws: What ``save(text:as:level:)`` throws.
  func save(_ change: ProfileFileChange, as name: String, level: SettingsLevel) throws
    -> ProfileEntry
  {
    try write(change, to: writableFile(of: name, level: level), as: name, level: level)
  }

  /// Adds the file of a new profile to a level.
  ///
  /// - Parameters:
  ///   - change: The text or the keys of the file.
  ///   - name: The name of the profile.
  ///   - level: The level of the file.
  /// - Returns: The entry of the new file.
  /// - Throws: ``ProfileStoreError/profileExists(name:layer:)`` when the
  ///   level has a file of the profile, or what ``save(text:as:level:)``
  ///   throws.
  func add(_ change: ProfileFileChange, as name: String, level: SettingsLevel) throws
    -> ProfileEntry
  {
    let file = try writableFile(of: name, level: level)
    guard !layers.hasFile(of: name, level: level) else {
      throw ProfileStoreError.profileExists(name: name, layer: ProfileLayer(level))
    }
    return try write(change, to: file, as: name, level: level)
  }

  /// Changes the file of a profile that a level has. A change with no key
  /// writes nothing.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - change: The new text of the file, or the keys to set in it.
  ///   - level: The level of the file.
  /// - Returns: The entry of the changed file.
  /// - Throws: ``ProfileStoreError/noProfileFile(name:layer:)`` when the
  ///   level has no file of the profile, ``ProfileFileError`` when a change
  ///   of keys cannot read the file, or what ``save(text:as:level:)`` throws.
  func update(_ name: String, with change: ProfileFileChange, level: SettingsLevel) throws
    -> ProfileEntry
  {
    let file = try existingFile(of: name, level: level)
    guard case .keys(let keys) = change else {
      return try write(change, to: file, as: name, level: level)
    }
    guard !keys.isEmpty else {
      return ProfileLayers.entry(of: file, name: name, layer: ProfileLayer(level))
    }
    let current = try ProfileFile.keys(
      ofText: ProfileLayers.text(of: file), name: name, path: file.path)
    return try write(
      .keys(current.merging(keys) { _, new in new }), to: file, as: name, level: level)
  }

  /// Writes the file of a profile after a decode checks its text, and sends
  /// the change. Each save, add and update writes through this function.
  ///
  /// - Parameters:
  ///   - change: The text of the file, or each key of the file.
  ///   - file: The file.
  ///   - name: The name of the profile.
  ///   - level: The level of the file.
  /// - Returns: The entry of the written file.
  /// - Throws: ``ProfileFileError`` for a text that does not decode, or the
  ///   error of the write. After an error, no file changes.
  private func write(
    _ change: ProfileFileChange, to file: URL, as name: String, level: SettingsLevel
  ) throws -> ProfileEntry {
    let text =
      switch change {
      case .text(let text): text
      case .keys(let keys): try ConfigurationYAML.levelText(of: .dictionary(keys))
      }
    let contents = try ProfileFile.contents(ofText: text, name: name, path: file.path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
    send(ProfileChange(level: level, name: name))
    return ProfileEntry(
      name: name, layer: ProfileLayer(level), marketplaceId: nil, path: file.path,
      result: .success(contents.definition), requires: contents.requires)
  }

  /// Saves a profile to a level, as the text of ``ProfileFile/text(of:)``.
  ///
  /// - Parameters:
  ///   - profile: The profile. Its own name is not written: the name is
  ///     the name of the file.
  ///   - name: The name of the profile.
  ///   - level: The level of the file.
  /// - Throws: What ``save(text:as:level:)`` throws, or the encoding error.
  public func save(_ profile: ProfileDefinition, as name: String, level: SettingsLevel) throws {
    try save(text: ProfileFile.text(of: profile), as: name, level: level)
  }

  /// Deletes the file of a profile at a level. A lower layer with the name
  /// then applies again.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - level: The level of the file.
  /// - Throws: ``ProfileStoreError/invalidName(_:)``,
  ///   ``ProfileStoreError/noLayer(_:)``,
  ///   ``ProfileStoreError/noProfileFile(name:layer:)`` when the level has
  ///   no file of the profile, or the error of the remove.
  public func delete(_ name: String, level: SettingsLevel) throws {
    try FileManager.default.removeItem(at: existingFile(of: name, level: level))
    send(ProfileChange(level: level, name: name))
  }

  /// The file of a profile that a level has.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - level: The level.
  /// - Returns: The file, which exists.
  /// - Throws: What ``writableFile(of:level:)`` throws, or
  ///   ``ProfileStoreError/noProfileFile(name:layer:)`` when the level has no
  ///   file of the profile.
  private func existingFile(of name: String, level: SettingsLevel) throws -> URL {
    let file = try writableFile(of: name, level: level)
    guard layers.hasFile(of: name, level: level) else {
      throw ProfileStoreError.noProfileFile(name: name, layer: ProfileLayer(level))
    }
    return file
  }

  /// The file of a profile at a level, after the check of the name.
  ///
  /// - Parameters:
  ///   - name: The name of the profile.
  ///   - level: The level.
  /// - Returns: The file.
  /// - Throws: ``ProfileStoreError/invalidName(_:)`` or
  ///   ``ProfileStoreError/noLayer(_:)``.
  private func writableFile(of name: String, level: SettingsLevel) throws -> URL {
    guard Self.isValidName(name) else {
      throw ProfileStoreError.invalidName(name)
    }
    guard let file = layers.file(of: name, level: level) else {
      throw ProfileStoreError.noLayer(level)
    }
    return file
  }

  /// The text of the file of a profile: each key of the profile but its
  /// name (``ProfileFile/text(of:)``).
  ///
  /// - Parameter profile: The profile.
  /// - Returns: The YAML text.
  /// - Throws: The encoding error.
  public static func text(of profile: ProfileDefinition) throws -> String {
    try ProfileFile.text(of: profile)
  }

  /// Tells if a name is a plain file name: not empty, with no `/`, and not
  /// starting with a dot.
  ///
  /// - Parameter name: The name.
  /// - Returns: `true` for a valid name.
  static func isValidName(_ name: String) -> Bool {
    !name.isEmpty && !name.contains("/") && !name.hasPrefix(".")
  }

  // MARK: - Changes

  /// A stream of each change that the store makes or sees from now on.
  ///
  /// - Returns: The stream. It ends when the caller stops to iterate it, or
  ///   when ``stopWatching()`` runs.
  public func changes() -> AsyncStream<ProfileChange> {
    let (stream, continuation) = AsyncStream.makeStream(of: ProfileChange.self)
    let token = UUID()
    subscribers.withLock { $0[token] = continuation }
    continuation.onTermination = { [weak self] _ in
      self?.removeSubscriber(token)
    }
    return stream
  }

  /// Watches the `profiles` folder of the user level and, when `cwd` is
  /// given, of the session level of `cwd`. An outside write of a file in
  /// such a folder sends a change with no name.
  ///
  /// - Parameter cwd: The working directory of the session level, or `nil`
  ///   for the user level only.
  public func startWatching(cwd: URL?) {
    guard let watchService else { return }
    for level in SettingsLevel.watched(cwd: cwd) {
      guard let folder = layers.folder(of: level), watchers[folder.path] == nil else {
        continue
      }
      watchers[folder.path] = DotfolderRootWatch(
        root: folder, source: level.source, service: watchService, owner: .profilesStore
      ) { [weak self] in
        self?.send(ProfileChange(level: level, name: nil))
      }
    }
  }

  /// Stops each watch, and ends each open ``changes()`` stream. The call
  /// returns after each watch stopped: the process has one folder watcher,
  /// and the shutdown of the agent must leave no watch of the store on it
  /// (card ^qytf60q).
  public func stopWatching() async {
    let stopped = Array(watchers.values)
    watchers.removeAll()
    let continuations = subscribers.withLock { subscribers in
      defer { subscribers.removeAll() }
      return Array(subscribers.values)
    }
    for continuation in continuations {
      continuation.finish()
    }
    await DotfolderRootWatch.stopEach(stopped)
  }

  /// Forgets the continuation of a ``changes()`` stream that ended.
  ///
  /// - Parameter token: The token of the stream.
  private nonisolated func removeSubscriber(_ token: UUID) {
    _ = subscribers.withLock { $0.removeValue(forKey: token) }
  }

  /// Sends a change to each open ``changes()`` stream.
  ///
  /// - Parameter change: The change.
  private nonisolated func send(_ change: ProfileChange) {
    let continuations = subscribers.withLock { Array($0.values) }
    for continuation in continuations {
      continuation.yield(change)
    }
  }
}
