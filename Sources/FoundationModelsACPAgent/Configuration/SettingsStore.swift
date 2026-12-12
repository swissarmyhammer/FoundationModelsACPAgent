import Foundation
import FoundationModelsRouter
import FoundationModelsExtras
import Synchronization

/// A settings level that ``SettingsStore`` keeps in memory and writes to its
/// own `config.yaml` (ACPA-17, D100(f)).
public enum SettingsLevel: Hashable, Sendable {
  /// The user level: the user layer of ``SettingsFolders``. It applies to
  /// each working directory.
  case user

  /// The session level of one working directory: the project layer of
  /// ``SettingsFolders`` for that directory. It wins over the user level.
  case session(URL)

  /// The working directory of a session level, or `nil` for the user
  /// level.
  var workingDirectory: URL? {
    switch self {
    case .user:
      nil
    case .session(let workingDirectory):
      workingDirectory
    }
  }

  /// The levels that ``SettingsStore/startWatching(cwd:)`` reads, and the
  /// levels that ``SettingsStore/value(at:cwd:)`` merges, lowest precedence
  /// first.
  ///
  /// - Parameter cwd: The working directory of the session level, or `nil`.
  /// - Returns: The user level, then the session level of `cwd`.
  static func watched(cwd: URL?) -> [SettingsLevel] {
    [.user] + (cwd.map { [SettingsLevel.session($0)] } ?? [])
  }

  /// The source of the dotfolder layer of this level.
  var source: DotfolderStack.Source {
    switch self {
    case .user:
      .user
    case .session:
      .project
    }
  }
}

/// One change of the settings that ``SettingsStore/changes()`` sends.
///
/// A change holds no value, because a value can be a secret.
public struct SettingsChange: Equatable, Sendable {
  /// The level that changed.
  public let level: SettingsLevel

  /// The key path that a `set` or a `clear` changed, or `nil` when the
  /// file of the level changed from outside and the store read it again,
  /// or when the load error of the level started, changed or cleared
  /// (``SettingsStore/loadErrors(cwd:)``).
  public let keyPath: [String]?

  /// Makes a change.
  ///
  /// - Parameters:
  ///   - level: The level that changed.
  ///   - keyPath: The changed key path, or `nil` for an outside change.
  public init(level: SettingsLevel, keyPath: [String]?) {
    self.level = level
    self.keyPath = keyPath
  }
}

/// The merged value of one key and the layer that set it.
public struct SettingsValue: Equatable, Sendable {
  /// The merged value after the render of the templates of the files. A
  /// `keychain:` reference stays a reference, because the render does not
  /// resolve it.
  public let value: YAMLValue

  /// The layer that set the value: ``ConfigurationLayerName/project`` for
  /// a session level, ``ConfigurationLayerName/user`` for the user level,
  /// and ``ConfigurationLayerName/builtin`` for a value that no level set.
  public let level: ConfigurationLayerName

  /// Makes a value.
  ///
  /// - Parameters:
  ///   - value: The merged value.
  ///   - level: The layer that set the value.
  public init(value: YAMLValue, level: ConfigurationLayerName) {
    self.value = value
    self.level = level
  }
}

/// A settings call that the store cannot do.
public enum SettingsStoreError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The settings folders give no folder for the level, for example no
  /// user layer when the CLI finds no XDG folder.
  case noLayer(SettingsLevel)

  /// The key path names a key that the configuration no longer has, such
  /// as `profile.preset` or `transcripts.location` (D187). The
  /// store writes no such key; a clear of it works. `keyPath` is the
  /// dotted key path of the retired key or section.
  case retiredKey(keyPath: String)

  /// The change is a change of the marketplace list, and the caller does not
  /// permit it. `keyPath` is the dotted key path of the change.
  case marketplacesChange(keyPath: String)

  /// The change adds, changes or removes template syntax in the file of the
  /// level, and the caller does not permit it. `keyPath` is the dotted key path
  /// of the change.
  case templateChange(keyPath: String)

  /// The change writes a `keychain:<name>` reference that names the
  /// Keychain item of another key (card ^42v3rrv). `keyPath` is the dotted
  /// key path of the secret key, `reference` is the name, and `ownItem` is
  /// the one item that the key can name (``SecretItemName``), or `nil` when
  /// it can name no item.
  case secretNotOwnItem(keyPath: String, reference: String, ownItem: String?)

  /// The change writes a `keychain:<name>` reference to an item that
  /// another key of the settings names already (card ^42v3rrv). `keyPath`
  /// is the dotted key path of the secret key, `otherKeyPath` is the dotted
  /// key path of another key that names the item, and `reference` is the
  /// name.
  case secretSharedItem(keyPath: String, otherKeyPath: String, reference: String)

  /// The change gives the `tools.mcp` list of the level two servers with
  /// one name. `name` is the name.
  case duplicateServerName(name: String)

  /// A write that is not a person's (a model, a tool call) gives a secret
  /// key of the `cluster` section a `keychain:<name>` reference that is not
  /// the own item of that key (``SecretItemName/modelOwnItemKeyPaths``).
  /// `keyPath` is the dotted key path of the secret key, `reference` is the
  /// name, and `ownItem` is the one item that the write can name. It has the
  /// code of ``secretNotOwnItem(keyPath:reference:ownItem:)``.
  case modelSecretNotOwnItem(keyPath: String, reference: String, ownItem: String)

  /// A human-readable reason that names the level or the key.
  public var description: String {
    switch self {
    case .retiredKey(let keyPath)
    where keyPath.hasPrefix(AgentConfiguration.CodingKeys.profile.stringValue):
      return "the key \"\(keyPath)\" is no longer used; select a profile with the key \"profile\" "
        + "and the name of a profile, such as \(DefaultProfiles.defaultName)"
    case .retiredKey(let keyPath):
      return "the key \"\(keyPath)\" is no longer used; each session records its full transcript "
        + "in its project"
    case .marketplacesChange(let keyPath):
      return "the change of \"\(keyPath)\" changes the marketplace list, and the caller cannot change that list"
    case .templateChange(let keyPath):
      return
        "the change of \"\(keyPath)\" changes the template syntax of the file, and the caller cannot change it"
    case .secretNotOwnItem(let keyPath, let reference, let ownItem):
      return
        "\"\(keyPath)\" names \"\(ConfiguredSecret.referencePrefix)\(reference)\", the own Keychain item "
        + "of another key; " + SecretItemName.ownItemHint(ownItem)
    case .secretSharedItem(let keyPath, _, let reference):
      return
        "\"\(keyPath)\" names \"\(ConfiguredSecret.referencePrefix)\(reference)\", a Keychain item that "
        + "another key names; " + SecretItemName.sharedItemHint
    case .duplicateServerName(let name):
      return
        "two MCP servers of \"\(SecretAddressEntries.mcpKeyPath.joined(separator: LoadedConfiguration.keyPathSeparator))\" "
        + "have the name \"\(name)\"; give each server a name of its own"
    case .modelSecretNotOwnItem(let keyPath, let reference, let ownItem):
      return
        "\"\(keyPath)\" names \"\(ConfiguredSecret.referencePrefix)\(reference)\"; "
        + SecretItemName.modelOwnItemCorrection(keyPath: keyPath, ownItem: ownItem)
    case .noLayer(.user):
      return "the settings folders give no folder for the user level"
    case .noLayer(.session(let workingDirectory)):
      return "the settings folders give no folder for the session level of \(workingDirectory.path)"
    }
  }
}

/// The settings of the agent in memory: one settings object for each level
/// that the store has read (ACPA-17, D100(f)).
///
/// The levels are the user level and the session level of each working
/// directory (``SettingsLevel``). ``SettingsFolders`` gives the folder of
/// each level. The store reads the `config.yaml` of a level the first time
/// that a call needs it, and then keeps its tree in memory. The sessions read
/// the merged settings from memory with ``merged(for:)``.
///
/// The store keeps the source text of each level, before the render of its
/// templates, and the rendered tree of that text. It renders only to merge,
/// check and decode.
///
/// A ``set(_:at:level:byChildRun:)`` or a ``clear(at:level:byChildRun:)`` changes the source tree
/// of its level (``SettingsSourceText``), renders the changed text, checks
/// the merged result as ``ConfigurationLoader/load()`` checks it, and refuses
/// a change that does not decode. When the file of the level or the changed
/// text does not parse, the refusal gives the message of the parser with no
/// line of the parsed text, as a load error does, because a rendered line can
/// hold a secret value. When the change passes, the store writes the changed
/// source text to the `config.yaml` of the level with an atomic write. The
/// flush writes the source tree, and not the text that the file had: comments
/// of the file go.
/// Each template expression `{{ ... }}` stays an expression, thus no flush
/// writes a rendered value, such as a secret from the environment (D101). A
/// change that would lose a template construct (a block tag, a comment tag,
/// or a templated key on its way) is refused with
/// ``SettingsTemplateError/unkeptTemplate(keyPath:)``. A secret stays as the
/// text that the file holds: a `keychain:<name>` reference stays a reference,
/// and no flush writes a value from the secret store.
///
/// The store watches the folder of each `config.yaml` that it read through
/// the dotfolder watch service of the host (``DotfolderRootWatch``), and
/// follows the changes that name the file. When the file changes from
/// outside (for example,
/// iCloud brings a change from another device) and its text is not the text
/// that the store last read or wrote, the store reads the file again and
/// sends a change. ``changes()`` gives each change of a `set`, a `clear` and
/// an outside write.
///
/// The store does not watch each level that it read: not a session level with
/// no follower, and not a level whose watch ended. It keeps the tree that it
/// saw last of such a level. The next read of the level compares the file with
/// that tree, and sends and logs the change of an outside write that came
/// between the two reads. Thus a reader that holds a cursor of the change log
/// gets that change when it follows the level (card `^e72v174`).
///
/// When the text of an outside write does not read, render or parse, the
/// level keeps its last good tree and text, and the store keeps a load error
/// for the level (``SettingsLoadError``): the file path, the line when the
/// parser gives one, and the message. ``loadErrors(cwd:)`` gives it. The load
/// error holds no text of the file, because the file can hold a secret: a
/// parse error gives the message of the parser with no line of the parsed
/// text, and a render error or a read error gives a fixed message. When the
/// load error of a level starts, changes or clears, the store sends and logs
/// one change with no key path for the level. A second read of the same bad
/// text sends no change. A good outside write clears the load error, and so
/// does a `set` or a `clear` of the level, which writes the last good text
/// with the change to the file.
///
/// ``stopWatching()`` stops each watcher, forgets each
/// level and ends each ``changes()`` stream; a later call reads its levels
/// from the files again.
///
/// The defaults layer that `<NAME>_DEFAULTS_DIR` names is not a level: no
/// change goes into it, thus each merge reads it from the disk, as the loader
/// does. A `{% include %}` tag of a level file finds a partial only in the
/// folder of that level, because the tree of a level does not depend on a
/// working directory.
public actor SettingsStore {
  /// The working directory of the stack that gives the user layer and the
  /// defaults layer. These layers are the same for each working directory.
  static let placeholderDirectory = URL(fileURLWithPath: "/", isDirectory: true)

  /// The settings folders of the host. Each level path comes from them.
  public nonisolated let settingsFolders: SettingsFolders

  /// The store that gives the value of each secret reference when
  /// ``merged(for:)`` resolves the configuration. The trees in memory and
  /// the files keep the references.
  public nonisolated let secretStore: any SecretStore

  /// The name of the profile that a merge uses when no level sets
  /// `profile`, and when the `profile` name names no profile of a layer:
  /// the choice of ``DefaultProfiles/fallbackName(using:from:)``. Each loader of
  /// the store (``makeConfigurationLoader(workingDirectory:)``) gets it.
  public nonisolated let fallbackProfileName: String

  /// The dotfolder watch service through which the store watches the folder of each level that
  /// it read, or `nil` for no watch. A store of the profiles over the same folders
  /// (``ProfileStore``) watches through the same service.
  nonisolated let watchService: DotfolderWatchService?

  /// The settings object of each level that the store holds, keyed by the
  /// path of its `config.yaml`: the user level, and the session level of
  /// each folder that has a follower (``followers``). The store holds no
  /// other session level (card `^dbhyex5`): a read of it reads the file
  /// again, and watches nothing.
  private var levels: [String: LevelState] = [:]

  /// The rendered tree that the store saw last of each level that it read
  /// and does not hold now, keyed by the path of its `config.yaml`. No watch
  /// tells of an outside write of such a level, thus the next read compares
  /// the file with this tree (``logUnwatchedChange(of:file:root:)``). The
  /// store never gives a value from it.
  private var unwatchedRoots: [String: YAMLValue] = [:]

  /// The followers of the session level of each folder, by the one key of
  /// the folder (``FolderFollows``). Each ``startWatching(cwd:)`` and
  /// ``resumeWatching(cwd:)`` with a folder adds one, and each
  /// ``release(cwd:)`` removes one. The last release lets the level go, and
  /// stops its watch.
  private var followers = FolderFollows()

  /// The key of the folder of each kept session level, by the path of its
  /// `config.yaml`. The last release of a folder lets each level of that
  /// key go, whatever spelling of the folder read it.
  private var levelKeys: [String: String] = [:]

  /// `true` after ``endWatching()``: the store holds no level, thus a read
  /// starts no watch.
  private var isEnded = false

  /// A copy of the rendered tree of each level in ``levels``, keyed by the
  /// path of its `config.yaml`. The store changes it each time that it
  /// changes ``levels``: at the first read of a level, at a `set` or a
  /// `clear`, at a reload after an outside write, and at
  /// ``stopWatching()``. A lock holds it, because a synchronous caller on
  /// any thread reads it with no hop to the store (``mergedRootNow(for:)``).
  private nonisolated let levelRoots = Mutex<[String: YAMLValue]>([:])

  /// The continuation of each open ``changes()`` stream, keyed by a token.
  /// A lock holds them, because the end of a stream removes its
  /// continuation from a synchronous handler.
  private nonisolated let subscribers = Mutex<[UUID: AsyncStream<SettingsChange>.Continuation]>([:])

  /// The change log of the store: the newest change of each key
  /// (``SettingsChangeKey``) with its cursor and its time, the source of
  /// `changes(after:)` of the `settings` endpoint (EXTRAS-9 rule 9). The log
  /// has no capacity (card ^dcw3jvw): a reader that is far behind gets the
  /// newest change of each key. The store has one log, thus each endpoint
  /// over the store gives one cursor sequence. A new store has a new epoch,
  /// thus a cursor of another store does not resume this log.
  private let changeLog = KeyedChangeLog<SettingsLoggedChange, SettingsChangeKey>()

  /// The task that appends the newest change to ``changeLog``, or `nil`
  /// before the first change. Each append waits for the append before it,
  /// thus the log keeps the order in which the store made the changes.
  private var lastAppend: Task<Void, Never>?

  /// The rendered tree of each level that ``stopWatching()`` forgot, keyed
  /// by the path of its `config.yaml`, until
  /// ``resumeWatching(cwd:)`` reads the level again and logs the
  /// difference.
  private var forgottenRoots: [String: YAMLValue] = [:]

  /// The settings object of one level.
  private struct LevelState {
    /// The level.
    let level: SettingsLevel

    /// The dotfolder layer of the level.
    let layer: DotfolderStack.Layer

    /// The rendered tree of ``text``, or `.null` when the level sets no
    /// key. The merge, the check and the decode read it.
    var root: YAMLValue

    /// The source text of the file, before the render of its templates,
    /// that the store last read or wrote, or `nil` when there was no
    /// file. A change edits it (``SettingsSourceText``).
    var text: String?

    /// The error of the last read of ``file`` after an outside write, or
    /// `nil` when that read worked or the store wrote the file after it.
    /// While it is not `nil`, ``root`` and ``text`` are the last good ones.
    var loadError: SettingsLoadError?

    /// The watch of the folder of ``file``, or `nil` when the store has no
    /// watch service. The state keeps it, thus it watches for as long as
    /// the store keeps the level. ``SettingsStore/stopWatching()`` stops it.
    let watcher: DotfolderRootWatch?

    /// The `config.yaml` of the level.
    var file: URL {
      SettingsStore.configFile(of: layer)
    }

    /// The tree of the level with its source, as ``MergedSettings``
    /// takes it.
    var tree: MergedSettings.LevelTree {
      (source: layer.source, root: root)
    }
  }

  /// The `config.yaml` of one layer, before the store reads it. It holds
  /// the one rule that finds the file of a layer and reads its tree, thus
  /// the first read of a level (``levelState(of:)``), the synchronous read
  /// of a level (``levelTreeNow(of:)``) and the read of the defaults layer
  /// (``defaultsTrees()``) read a file in the same way.
  private struct LevelFile {
    /// The dotfolder layer of the file.
    let layer: DotfolderStack.Layer

    /// The `config.yaml` of the layer.
    var file: URL {
      SettingsStore.configFile(of: layer)
    }

    /// Reads the file now and renders its tree.
    ///
    /// - Returns: The source text, or `nil` when there is no file, and the
    ///   rendered tree, or `.null` when there is no file.
    /// - Throws: The read error of a file that is there;
    ///   `LayeredYAMLDocumentError` for a text that cannot be rendered or
    ///   parsed.
    func read() throws -> (text: String?, root: YAMLValue) {
      let text = try SettingsStore.text(of: file)
      return (text, try SettingsStore.renderedTree(of: text, layer: layer))
    }
  }

  /// Makes a store that has read no level.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference, or `nil` (the default) for the login Keychain under the
  ///     service of the dotfolder name.
  ///   - fallbackProfileName: The profile of a merge where no level sets
  ///     `profile`, or where the name is unknown (``fallbackProfileName``).
  ///     The default is ``DefaultProfiles/smallestName``, the choice when
  ///     no fit can be read. An agent gives the choice of its router.
  ///   - watchService: The dotfolder watch service through which the store
  ///     watches the folder of each level that it reads, or `nil` for no
  ///     watch. The default is the one service of the process,
  ///     ``HostDotfolderWatch/shared``.
  public init(
    settingsFolders: SettingsFolders,
    secretStore: (any SecretStore)? = nil,
    fallbackProfileName: String = DefaultProfiles.smallestName,
    watchService: DotfolderWatchService? = HostDotfolderWatch.shared
  ) {
    self.settingsFolders = settingsFolders
    self.fallbackProfileName = fallbackProfileName
    self.watchService = watchService
    self.secretStore = secretStore ?? KeychainSecretStore.loginKeychain(for: settingsFolders.name)
  }

  /// Makes the configuration loader of one working directory over the
  /// settings folders, the secret store and the fallback profile of this
  /// store.
  ///
  /// - Parameter workingDirectory: The working directory of the session.
  /// - Returns: The loader.
  public nonisolated func makeConfigurationLoader(workingDirectory: URL) -> ConfigurationLoader {
    ConfigurationLoader(
      settingsFolders: settingsFolders, workingDirectory: workingDirectory,
      secretStore: secretStore, fallbackProfileName: fallbackProfileName)
  }

  // MARK: - Reads

  /// The merged settings of one working directory, from the levels in
  /// memory.
  ///
  /// The steps after the merge are the steps of
  /// ``ConfigurationLoader/load()``: the builtin layer goes under the
  /// defaults layer, the user level and the session level of `cwd`; then
  /// the check, the decode, and the resolve of each secret reference.
  ///
  /// - Parameter cwd: The working directory of the session.
  /// - Returns: The decoded configuration, its warnings, and the layer that
  ///   set each key.
  /// - Throws: What ``ConfigurationLoader/load()`` throws for a file that
  ///   cannot be read, rendered, parsed, checked or decoded.
  public func merged(for cwd: URL) throws -> LoadedConfiguration {
    let (merged, loader) = try mergedSettings(for: cwd)
    return try loader.loadedConfiguration(from: merged)
  }

  /// The merged settings of the user level only (no session level), from the levels in memory,
  /// with the steps of ``merged(for:)``: each secret reference resolved by the same guards
  /// (``SecretReferenceGuard``), also the record of the addresses of the secrets.
  ///
  /// - Returns: The decoded configuration, its warnings, and the layer that set each key.
  /// - Throws: What ``merged(for:)`` throws.
  func mergedUserLevel() throws -> LoadedConfiguration {
    let (merged, loader) = try mergedSettings(for: nil)
    return try loader.loadedConfiguration(from: merged)
  }

  /// The merged value of one key for a working directory, or for the user
  /// level only, and the layer that set it. A secret reference stays a
  /// reference. The old key path of the marketplace list reads the new key path
  /// (``MarketplacesSettingKey``).
  ///
  /// - Parameters:
  ///   - keyPath: The keys from the root, such as `["compaction", "trigger"]`.
  ///   - cwd: The working directory of the session, or `nil` for the user
  ///     level only: then the user level goes over the defaults layer and
  ///     the builtin layer, and no session level applies.
  /// - Returns: The value and its layer, or `nil` when no layer and no
  ///   builtin default has the key.
  /// - Throws: What ``merged(for:)`` throws for a level file, or what the
  ///   builtin file throws.
  public func value(at keyPath: [String], cwd: URL?) throws -> SettingsValue? {
    let keyPath = MarketplacesSettingKey.canonical(keyPath)
    let merged = try settingsToRead(for: cwd)
    let loader = makeConfigurationLoader(workingDirectory: cwd ?? Self.placeholderDirectory)
    return try loader.layeredRoot(over: merged.root).value(at: keyPath).map {
      SettingsValue(value: $0, level: ConfigurationLayerName(merged.source(of: keyPath)))
    }
  }

  /// The value of one key in the file of one level, with no merge. The old key
  /// path of the marketplace list reads the new key path
  /// (``MarketplacesSettingKey``).
  ///
  /// - Parameters:
  ///   - keyPath: The keys from the root.
  ///   - level: The level.
  /// - Returns: The value after the render of the templates of the file, or
  ///   `nil` when the file of the level does not have the key.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders
  ///   give no folder for the level; what a read of the file throws; the
  ///   ``SettingsLoadError`` of a file that did not load after an outside write,
  ///   because the last good values cannot tell that the file has no such key.
  func storedValue(at keyPath: [String], level: SettingsLevel) throws -> YAMLValue? {
    let state = try levelState(of: level)
    if let loadError = state.loadError {
      throw loadError
    }
    let root = MarketplacesSettingKey.resolving(state.root).root
    return root.value(at: MarketplacesSettingKey.canonical(keyPath))
  }

  /// The load error of each level of a working directory whose file did
  /// not read, render or parse after an outside write. The values of such a
  /// level are the last good values.
  ///
  /// A session level with no follower is read again from its file, thus its
  /// load error is the error of that read.
  ///
  /// - Parameter cwd: The working directory of the session level, or `nil`
  ///   for the user level only.
  /// - Returns: The load errors, the user level first: the error of the last
  ///   read of a held level, and the error of the read now of a level that
  ///   the store does not hold.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders
  ///   give no folder for a level.
  public func loadErrors(cwd: URL?) throws -> [SettingsLoadError] {
    try SettingsLevel.watched(cwd: cwd).compactMap { level in
      do {
        return try readState(of: level).loadError
      } catch let error as SettingsLoadError {
        return error
      }
    }
  }

  /// Each entry of the merged levels of a working directory whose address
  /// now is not the address that a person recorded (card ^m9df7c5): the
  /// entries that a load of the same levels refuses, with the warning that
  /// it gives. A home with no record file first gets its first record, as a
  /// load does (``SecretAddressBook/recordedEntries(firstUse:)``).
  ///
  /// - Parameter cwd: The working directory of the session level, or `nil`
  ///   for the user level only.
  /// - Returns: The changed entries, in the order of the load: the MCP
  ///   servers, the web API keys, then the cluster.
  /// - Throws: What ``startWatching(cwd:)`` throws, with a level file that does
  ///   not load given as its ``SettingsLoadError``.
  public func secretAddressProblems(cwd: URL?) throws -> [SecretAddressProblem] {
    let settings = try settingsToRead(for: cwd)
    let entries = SecretAddressEntries.entries(in: settings, project: cwd)
    let recorded = secretAddressBook.recordedEntries(firstUse: entries)
    let hosts = SecretAddressEntries.userCluster(in: settings)?.hosts
    return try entries.filter { recorded?.contains($0) != true }.map { entry in
      let level = cwd.flatMap { entry.scope == .user ? nil : SettingsLevel.session($0) } ?? .user
      return SecretAddressProblem(
        level: level, path: try levelState(of: level).file.path, entry: entry,
        hosts: entry.kind == .cluster ? hosts : nil)
    }
  }

  /// A stream of each change that the store makes or reads from now on.
  ///
  /// - Returns: The stream. It ends when the caller stops to iterate it, or
  ///   when ``stopWatching()`` runs.
  public nonisolated func changes() -> AsyncStream<SettingsChange> {
    let (stream, continuation) = AsyncStream.makeStream(of: SettingsChange.self)
    let token = UUID()
    subscribers.withLock { $0[token] = continuation }
    continuation.onTermination = { [weak self] _ in
      self?.removeSubscriber(token)
    }
    return stream
  }

  /// Forgets the continuation of a ``changes()`` stream that ended.
  ///
  /// - Parameter token: The token of the stream.
  private nonisolated func removeSubscriber(_ token: UUID) {
    _ = subscribers.withLock { $0.removeValue(forKey: token) }
  }

  // MARK: - Watch

  /// Reads the user level and, when `cwd` is given, the session level of
  /// `cwd` into memory, if the store does not have them yet, and follows
  /// them. Thus the store watches the `config.yaml` of each of these levels,
  /// and an outside write of one of them sends a change.
  ///
  /// The user level stays watched. Each call with a folder is one follower
  /// of the session level of the folder (card `^dbhyex5`): the caller calls
  /// ``release(cwd:)`` one time when it stops to follow, and the last
  /// release lets the level go. The follower counts also when the read
  /// throws, thus each call has its one release.
  ///
  /// - Parameter cwd: The working directory of the session level to
  ///   follow, or `nil` for the user level only.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders
  ///   give no folder for a level; what a read of a level file throws.
  public func startWatching(cwd: URL?) throws {
    if let cwd {
      followers.follow(cwd)
    }
    for level in SettingsLevel.watched(cwd: cwd) {
      _ = try levelState(of: level)
    }
  }

  /// Stops one follower of the session level of `cwd`
  /// (``startWatching(cwd:)``). The last release lets the level go: the
  /// store forgets its tree and stops the watch of its folder before this
  /// call returns. A later read of the level reads its file again. A
  /// release of a folder that has no follower does nothing.
  ///
  /// - Parameter cwd: The working directory of the session level.
  public func release(cwd: URL) async {
    guard let (key, isLast) = followers.release(cwd), isLast else {
      return
    }
    // Each kept state of the folder goes, also a state that another spelling of the folder read
    // (`/tmp` and `/private/tmp`): a session of a fork or a resume can give the folder in the
    // other spelling, and a state that stayed in the table kept its folder watched (card
    // ^qytf60q).
    let paths = levelKeys.filter { $0.value == key }.map(\.key)
    var gone: [LevelState] = []
    for path in paths {
      levelKeys.removeValue(forKey: path)
      levelRoots.withLock { _ = $0.removeValue(forKey: path) }
      if let state = levels.removeValue(forKey: path) {
        unwatchedRoots[path] = state.root
        gone.append(state)
      }
    }
    await DotfolderRootWatch.stopEach(gone.compactMap(\.watcher))
  }

  /// The count of the followers of the session level of `cwd` (``startWatching(cwd:)``). Only a
  /// test reads it, to find the holder of a watch of the folder.
  ///
  /// - Parameter cwd: The working directory of the session level.
  /// - Returns: The count.
  func followerCount(of cwd: URL) -> Int {
    followers.count(of: cwd)
  }

  /// Tells whether the store keeps the state of the session level of `cwd`, with a watch of its
  /// folder. Only a test reads it, to find the holder of a watch of the folder.
  ///
  /// - Parameter cwd: The working directory of the session level.
  /// - Returns: `true` when the store keeps a watched state of the level.
  func watchesLevel(of cwd: URL) -> Bool {
    guard let file = try? levelFile(of: .session(cwd)).file else {
      return false
    }
    return levels[file.path]?.watcher != nil
  }

  /// Tells whether the store holds `level`: none after ``endWatching()``;
  /// before it, the user level always, and a session level while it has a
  /// follower.
  ///
  /// - Parameter level: The level.
  /// - Returns: `true` when the store keeps the state of the level.
  private func holds(_ level: SettingsLevel) -> Bool {
    guard !isEnded else {
      return false
    }
    return switch level {
    case .user:
      true
    case .session(let cwd):
      followers.key(of: cwd) != nil
    }
  }

  /// Reads the levels of a subscriber again after ``stopWatching()``, as
  /// ``startWatching(cwd:)`` reads them, and logs one change with no key
  /// path for each level that the stop forgot.
  ///
  /// A change can come between the stop and this read, thus the change of
  /// a forgotten level names each key that differs from the tree before
  /// the stop (``SettingsLoggedChange``), and tells a subscriber to read
  /// the level again. The store logs the change of one forgotten level one
  /// time, for the first subscriber that reads it again, and does not send
  /// it to the ``changes()`` streams, which give the changes of a `set`, a
  /// `clear` and an outside write only.
  ///
  /// The stop forgot each follower, thus the call follows the session level
  /// again, as ``startWatching(cwd:)`` does: the subscriber calls
  /// ``release(cwd:)`` one time at its end.
  ///
  /// - Parameter cwd: The working directory of the session level to read,
  ///   or `nil` for the user level only.
  /// - Throws: What ``startWatching(cwd:)`` throws.
  public func resumeWatching(cwd: URL?) async throws {
    if let cwd {
      followers.follow(cwd)
    }
    for level in SettingsLevel.watched(cwd: cwd) {
      let path = try levelFile(of: level).file.path
      // The change of a forgotten level names the difference, thus its read logs none.
      let state = try levelState(of: level, loggingUnwatchedChange: forgottenRoots[path] == nil)
      if let forgotten = forgottenRoots.removeValue(forKey: path) {
        await appendToLog(Self.outsideChange(of: level, from: forgotten, to: state.root))
      }
    }
  }

  // MARK: - The change log

  /// The cursor of the newest change in the change log, after each change
  /// that the store made before this call. `changes(after:)` with it gives
  /// each change after this call.
  ///
  /// - Returns: The opaque cursor.
  /// - Throws: The error of the cursor of the log.
  public func changeCursor() async throws -> String {
    await lastAppend?.value
    return try await changeLog.cursor(for: .trusted)
  }

  /// Gives the changes of the change log after a cursor: first the logged
  /// changes after it, then the new changes, in order.
  ///
  /// A reader that is far behind, and a subscriber that reads slowly, get the
  /// newest change of each key, in the order of the changes. The stream ends
  /// with `GraphQLToolkitError.resyncRequired(reason:)` for a cursor of
  /// another store or of an earlier run, or a cursor after the newest
  /// change.
  ///
  /// - Parameters:
  ///   - cursor: The cursor to resume after, or `nil` for the new changes
  ///     only.
  ///   - isIncluded: Tells if the stream gives the changes of a key.
  /// - Returns: The stream of the entries of the log.
  public func loggedChanges(
    after cursor: String?, limitedTo isIncluded: @escaping @Sendable (SettingsChangeKey) -> Bool
  ) async -> KeyedChangeLog<SettingsLoggedChange, SettingsChangeKey>.Changes {
    await lastAppend?.value
    return await changeLog.changes(after: cursor, for: .trusted, limitedTo: isIncluded)
  }

  // MARK: - Stop

  /// Stops the watch of each `config.yaml` that the store read, forgets
  /// each level, and ends each open ``changes()`` stream.
  ///
  /// The host calls it when the store is done, for example when the
  /// connection of the agent closed. A later call reads the file of each
  /// level that it needs again, and watches that file again, because no
  /// watcher kept the forgotten levels up to date. The store keeps the tree
  /// of each forgotten level for ``resumeWatching(cwd:)``. The stop forgets
  /// each follower too. The change log stays.
  ///
  /// The call returns after the watch of each level stopped: the process
  /// has one folder watcher, and the shutdown of the agent must leave no
  /// watch of the store on it (card ^qytf60q).
  public func stopWatching() async {
    let watchers = levels.values.compactMap(\.watcher)
    for state in levels.values {
      forgottenRoots[state.file.path] = state.root
      unwatchedRoots[state.file.path] = state.root
    }
    levels.removeAll()
    followers.removeAll()
    levelKeys.removeAll()
    levelRoots.withLock { $0.removeAll() }
    let continuations = subscribers.withLock { subscribers in
      let continuations = Array(subscribers.values)
      subscribers.removeAll()
      return continuations
    }
    for continuation in continuations {
      continuation.finish()
    }
    await DotfolderRootWatch.stopEach(watchers)
  }

  /// Stops each watch as ``stopWatching()`` does, and starts no watch after
  /// it: a later read reads the file of its level and keeps no state of it.
  /// The shutdown of the agent calls it. After a ``stopWatching()``, a read
  /// of the user level watched the user level again, thus a read that came
  /// after the shutdown left a watch on the one folder watcher of the
  /// process (card ^qytf60q).
  public func endWatching() async {
    isEnded = true
    await stopWatching()
  }

  // MARK: - Writes

  /// Sets the value of one key on one level, and writes the level to its
  /// `config.yaml`. The change adds the key path when the key had no value
  /// on the level, and changes it otherwise.
  ///
  /// A set of the marketplace list, with the new or the old key path, writes
  /// the new key, and removes the old key from the file of the level
  /// (``MarketplacesSettingKey``).
  ///
  /// - Parameters:
  ///   - value: The new value.
  ///   - keyPath: The keys from the root. It must name a key.
  ///   - level: The level that gets the value.
  ///   - byChildRun: `true` for a change from a child agent run (D193). Then
  ///     the store refuses a change that adds, changes or removes template
  ///     syntax (`{{`, `{%`, `{#`) in the file of the level, in a key or in a
  ///     value, also through a parent of the key, and also in a part of the
  ///     file that the tree does not hold, such as a comment. The result of a
  ///     template can change after the write (the render of the full stack,
  ///     the date, the environment), thus no render at the write can show
  ///     that the change is safe. The store also refuses a change that adds,
  ///     changes or removes a marketplace list of the level, at the new or the
  ///     old key, also through a parent of the key, and also when the list
  ///     does not apply. A change of the source text of a list that gives the
  ///     same rendered list is also a change. The parameter has no default,
  ///     thus each caller states it.
  /// - Throws: ``SettingsTreeError`` for a key path that the tree cannot
  ///   take; ``SettingsTemplateError/unkeptTemplate(keyPath:)`` for a
  ///   change that a write cannot make with each template construct of
  ///   the file kept; `ConfigurationError` or `YAMLValueDecodingError` for
  ///   a result that does not pass the schema or does not decode;
  ///   `LayeredYAMLDocumentError` for a file of the level or a changed text
  ///   that does not render or parse; a file error. The message of a parse
  ///   error is the message of the parser with no line of the parsed text
  ///   (``SettingsLoadError/parserMessage(_:hidingLinesOf:)``), because a
  ///   rendered line can hold a secret value.
  ///   ``SettingsStoreError/retiredKey(keyPath:)`` for a key under
  ///   `profile`; ``ProfileStoreError`` or ``ProfileFileError`` for a
  ///   `profile` name whose file no layer has or does not decode. A set of
  ///   `profile` to a name that no layer has is refused, although a load
  ///   of such a name only gives a warning and uses the fallback profile.
  ///   ``SettingsStoreError/templateChange(keyPath:)`` or
  ///   ``SettingsStoreError/marketplacesChange(keyPath:)`` for a change that
  ///   `byChildRun` refuses.
  ///   After an error, the level and its file do not change.
  public func set(
    _ value: YAMLValue, at keyPath: [String], level: SettingsLevel, byChildRun: Bool
  ) async throws {
    if let retired = Self.retiredKeyPath(of: keyPath) {
      throw SettingsStoreError.retiredKey(keyPath: retired)
    }
    let keyPath = MarketplacesSettingKey.canonical(keyPath)
    let id = SettingsTreeDifference.id(of: keyPath)
    let selectsProfile = keyPath.first == AgentConfiguration.CodingKeys.profile.stringValue
    try await change(
      at: keyPath, level: level, requiresKnownProfile: selectsProfile,
      byChildRun: byChildRun
    ) { tree in
      let ids = tree.value(at: keyPath) == nil ? ChangedIDs(added: [id]) : ChangedIDs(changed: [id])
      return (tree: try tree.setting(value, at: keyPath), ids: ids)
    }
  }

  /// Sets the values of some keys on one level in one write, as
  /// ``set(_:at:level:byChildRun:)`` sets one key. The checks and the write
  /// are those of one set; the change has the key path of the first value,
  /// and its ids name each key. The marketplace settings Trash writes its
  /// live list and its Trash list with it (`TrashStorage.save(live:trash:)`).
  ///
  /// - Parameters:
  ///   - values: The key paths and their new values, in the order of the
  ///     write. It must hold at least one value.
  ///   - level: The level that gets the values.
  ///   - byChildRun: As in ``set(_:at:level:byChildRun:)``.
  /// - Throws: What ``set(_:at:level:byChildRun:)`` throws.
  func set(
    _ values: [(keyPath: [String], value: YAMLValue)], level: SettingsLevel, byChildRun: Bool
  ) async throws {
    let values = values.map {
      (keyPath: MarketplacesSettingKey.canonical($0.keyPath), value: $0.value)
    }
    guard let first = values.first else {
      return
    }
    if let retired = values.lazy.compactMap({ Self.retiredKeyPath(of: $0.keyPath) }).first {
      throw SettingsStoreError.retiredKey(keyPath: retired)
    }
    try await change(
      at: first.keyPath, level: level, requiresKnownProfile: false, byChildRun: byChildRun
    ) { tree in
      var changed = tree
      var added: [String] = []
      var updated: [String] = []
      for (keyPath, value) in values {
        let id = SettingsTreeDifference.id(of: keyPath)
        if changed.value(at: keyPath) == nil {
          added.append(id)
        } else {
          updated.append(id)
        }
        changed = try changed.setting(value, at: keyPath)
      }
      return (tree: changed, ids: ChangedIDs(added: added, changed: updated))
    }
  }

  /// The dotted key path of the retired key or section that a key path
  /// names, or `nil` when the key path names no retired key.
  ///
  /// - Parameter keyPath: The keys from the root.
  /// - Returns: `profile.<key>` for a key under `profile`, which is one
  ///   name now and has no key of its own, the name of a retired section
  ///   for a key path in it, else `nil`.
  static func retiredKeyPath(of keyPath: [String]) -> String? {
    guard let section = keyPath.first else {
      return nil
    }
    if AgentConfiguration.retiredSections.contains(section) {
      return section
    }
    if keyPath.count > 1, section == AgentConfiguration.CodingKeys.profile.stringValue {
      return keyPath.prefix(2).joined(separator: LoadedConfiguration.keyPathSeparator)
    }
    return nil
  }

  /// Removes one key from one level, and writes the level to its
  /// `config.yaml`. The value of a lower level then applies again. The
  /// change removes the key path. A clear of the marketplace list removes the
  /// new key and the old key (``MarketplacesSettingKey``).
  ///
  /// - Parameters:
  ///   - keyPath: The keys from the root. It must name a key.
  ///   - level: The level that loses the key.
  ///   - byChildRun: As in ``set(_:at:level:byChildRun:)``.
  /// - Throws: What ``set(_:at:level:byChildRun:)`` throws. The message
  ///   of a parse error also holds no line of the parsed text.
  public func clear(
    at keyPath: [String], level: SettingsLevel, byChildRun: Bool
  ) async throws {
    let keyPath = MarketplacesSettingKey.canonical(keyPath)
    let ids = ChangedIDs(removed: [SettingsTreeDifference.id(of: keyPath)])
    try await change(
      at: keyPath, level: level, requiresKnownProfile: false, byChildRun: byChildRun
    ) { tree in
      (tree: try tree.removingValue(at: keyPath), ids: ids)
    }
  }

  /// Changes the source tree of one level, renders the changed text,
  /// checks the merged result, writes the changed source text to the file
  /// of the level, and sends and logs the change. The write makes the file
  /// good, thus it clears the load error of the level, and then the store
  /// also sends and logs one change with no key path. A change that gives
  /// the same source tree writes nothing, sends nothing and logs nothing.
  ///
  /// - Parameters:
  ///   - keyPath: The changed key path, for the change event and the
  ///     errors.
  ///   - level: The level to change.
  ///   - requiresKnownProfile: `true` when the change selects the
  ///     profile: then a `profile` that no layer has refuses the change.
  ///   - byChildRun: `true` to refuse a change of template syntax and a
  ///     change of a marketplace list that the level stores.
  ///   - transform: Gives the changed source tree of the level, and the
  ///     ids of the change.
  /// - Throws: What ``set(_:at:level:byChildRun:)`` throws.
  private func change(
    at keyPath: [String], level: SettingsLevel, requiresKnownProfile: Bool,
    byChildRun: Bool,
    transform: (YAMLValue) throws -> (tree: YAMLValue, ids: ChangedIDs)
  ) async throws {
    let isPersonWrite = SettingsPersonWrite.isCurrent
    var state = try levelState(of: level)
    let oldRoot = state.root
    let source = try SettingsSourceText(text: state.text, keyPath: keyPath)
    try source.requireKeepable(keyPath)
    var tree = source.tree
    if keyPath.starts(with: MarketplacesSettingKey.keyPath) {
      try source.requireKeepable(MarketplacesSettingKey.oldKeyPath)
      tree = MarketplacesSettingKey.resolving(tree).root
    }
    let (changed, ids) = try transform(tree)
    guard changed != source.tree else {
      if isPersonWrite {
        recordWrite(at: keyPath, level: level, from: oldRoot, to: oldRoot, byPerson: true)
      }
      return
    }
    if source.addsTokens(changed) {
      let dotted = SettingsTreeDifference.id(of: keyPath)
      if byChildRun {
        throw SettingsStoreError.templateChange(keyPath: dotted)
      }
      throw SettingsTemplateError.unkeptTemplate(keyPath: dotted)
    }
    let text = try source.text(of: changed)
    if byChildRun {
      try Self.requireSameTemplates(
        of: source, from: (state.text ?? "", source.tree), to: (text, changed), keyPath: keyPath)
    }
    let root = try Self.renderedTree(of: text, layer: state.layer)
    let trees = [(before: source.tree, after: changed), (before: state.root, after: root)]
    if byChildRun,
      trees.contains(where: {
        MarketplacesSettingKey.storedLists(in: $0.before)
          != MarketplacesSettingKey.storedLists(in: $0.after)
      })
    {
      throw SettingsStoreError.marketplacesChange(keyPath: SettingsTreeDifference.id(of: keyPath))
    }
    let merged = try check(root, of: level, requiresKnownProfile: requiresKnownProfile)
    try Self.requireUniqueServerNames(changedBy: state.root, to: root)
    try Self.requireOwnItems(
      addedBy: state.root, to: root, merged: merged, byPerson: isPersonWrite)
    try Self.write(text, to: state.file)
    let clearsLoadError = state.loadError != nil
    state.root = root
    state.text = text
    state.loadError = nil
    keep(state)
    recordWrite(at: keyPath, level: level, from: oldRoot, to: root, byPerson: isPersonWrite)
    await record(
      SettingsLoggedChange(change: SettingsChange(level: level, keyPath: keyPath), ids: ids))
    if clearsLoadError {
      await record(
        SettingsLoggedChange(change: SettingsChange(level: level, keyPath: nil), ids: ChangedIDs()))
    }
  }

  // MARK: - The addresses of the secrets

  /// The record of the addresses of the secrets of the home of this store
  /// (card ^m9df7c5).
  public nonisolated var secretAddressBook: SecretAddressBook {
    SecretAddressBook(home: settingsFolders.home)
  }

  /// Changes the record of the addresses of the secrets for one write of
  /// `level` (``SecretAddressWriteRecord``, card ^m9df7c5): a write of a
  /// person records the entries whose address or secret it sets, changes or
  /// confirms; each other write drops the record of each entry that it
  /// adds, changes or removes. A home with no record file first gets the
  /// first record of the entries of the user level before the write.
  ///
  /// The write of the level is saved before this call, so a read that
  /// fails here does not fail the write: the log gets an error, and the
  /// entries keep their old records (a person write then fails closed).
  ///
  /// - Parameters:
  ///   - keyPath: The key path of the write.
  ///   - level: The level of the write.
  ///   - before: The rendered tree of the level before the write.
  ///   - after: The rendered tree of the level after the write.
  ///   - byPerson: `true` for a write of a person (``SettingsPersonWrite``).
  private func recordWrite(
    at keyPath: [String], level: SettingsLevel, from before: YAMLValue, to after: YAMLValue,
    byPerson: Bool
  ) {
    do {
      try recordWriteNow(at: keyPath, level: level, from: before, to: after, byPerson: byPerson)
    } catch {
      Self.logUnrecordedPersonWrite(error)
    }
  }

  /// The work of ``recordWrite(at:level:from:to:byPerson:)``.
  ///
  /// - Parameters:
  ///   - keyPath: The key path of the write.
  ///   - level: The level of the write.
  ///   - before: The rendered tree of the level before the write.
  ///   - after: The rendered tree of the level after the write.
  ///   - byPerson: `true` for a write of a person.
  /// - Throws: What a read of the user level or of the defaults layer
  ///   throws.
  private func recordWriteNow(
    at keyPath: [String], level: SettingsLevel, from before: YAMLValue, to after: YAMLValue,
    byPerson: Bool
  ) throws {
    let lower = level == .user ? [] : [try levelState(of: .user).tree]
    let project = level.workingDirectory
    let scope = project.map(SecretAddressScope.project(of:)) ?? .user
    let mergedBefore = try mergedSettings(over: lower + [(source: level.source, root: before)])
    let mergedAfter = try mergedSettings(over: lower + [(source: level.source, root: after)])
    let change = SecretAddressWriteRecord.Change(
      before: SecretAddressEntries.entries(in: mergedBefore, project: project)
        .filter { $0.scope == scope },
      after: SecretAddressEntries.entries(in: mergedAfter, project: project)
        .filter { $0.scope == scope },
      serversBefore: MCPToolSection.servers(in: mergedBefore.root),
      serversAfter: MCPToolSection.servers(in: mergedAfter.root),
      clusterItemsBefore: SecretAddressEntries.clusterItems(in: mergedBefore),
      clusterItemsAfter: SecretAddressEntries.clusterItems(in: mergedAfter),
      trashBefore: Self.trashRecords(in: before),
      trashAfter: Self.trashRecords(in: after))
    let record =
      byPerson
      ? SecretAddressWriteRecord.ofPersonWrite(
        change, at: keyPath, recorded: Set(secretAddressBook.recordedEntries() ?? []))
      : SecretAddressWriteRecord.ofOtherWrite(change)
    let userEntries =
      level == .user
      ? change.before
      : SecretAddressEntries.entries(in: try mergedSettings(over: lower), project: nil)
    secretAddressBook.update(
      recording: record.written, dropping: record.dropped, firstUse: userEntries)
  }

  /// The records of the Trash of the MCP servers of a level tree: the
  /// Trash ID and the server of each one.
  ///
  /// - Parameter root: The tree of the level.
  /// - Returns: The records, or none when the level has no Trash or its
  ///   Trash does not decode.
  private static func trashRecords(in root: YAMLValue) -> [SecretAddressWriteRecord.TrashRecord] {
    guard let list = root.value(at: SettingsMCPServerStorage.trashKeyPath),
      let records = try? list.decoded(as: [TrashedItem<MCPServerConfiguration>].self)
    else {
      return []
    }
    return records.map { ($0.trashID, $0.item) }
  }

  /// Records the address now of the user server `name`, after a person
  /// wrote one of its secrets through the MCP server registry (card
  /// ^m9df7c5): a person who enters the token again confirms the address
  /// that the server has now. A call that is not a person records nothing.
  ///
  /// A read that fails gives an error in the log, and the server keeps its
  /// old record (fail closed): the value of the secret is written already.
  ///
  /// - Parameter name: The name of the server.
  func recordPersonSecret(ofServer name: String) {
    guard SettingsPersonWrite.isCurrent else {
      return
    }
    do {
      let entries = try userSecretEntries()
      let keyPath = MCPServerConfiguration.keyPath(ofServer: name)
      secretAddressBook.update(
        recording: entries.filter { $0.keyPath == keyPath }, dropping: [], firstUse: entries)
    } catch {
      Self.logUnrecordedPersonWrite(error)
    }
  }

  /// The entries of the user level with a `keychain:` reference, with their
  /// addresses now.
  ///
  /// - Returns: The entries.
  /// - Throws: What a read of the user level or of the defaults layer
  ///   throws.
  private func userSecretEntries() throws -> [SecretAddressEntry] {
    SecretAddressEntries.entries(
      in: try mergedSettings(over: [try levelState(of: .user).tree]), project: nil
    ).filter { $0.scope == .user }
  }

  /// Writes the log record of a write of a person whose address the store
  /// could not record. The record holds the case of the error, never a
  /// value.
  ///
  /// - Parameter error: The error of the read.
  private static func logUnrecordedPersonWrite(_ error: any Error) {
    ACPAgentTelemetry.logger(.configuration).error(
      "The address of a secret that a person wrote was not recorded. The entry gets no secret.",
      metadata: ACPAgentTelemetry.errorMetadata(error))
  }

  /// Refuses a change of the `tools.mcp` list of a level that leaves two
  /// servers with one name: the record of the addresses of the secrets
  /// knows a server by its name only. A change that keeps the list as it is
  /// passes, so an old file does not stop the change of another key; the
  /// configuration load gives no secret to a server of such a name.
  ///
  /// - Parameters:
  ///   - before: The rendered tree of the level before the change.
  ///   - after: The rendered tree of the level after the change.
  /// - Throws: ``SettingsStoreError/duplicateServerName(name:)``.
  private static func requireUniqueServerNames(changedBy before: YAMLValue, to after: YAMLValue)
    throws
  {
    guard MCPToolSection.servers(in: before) != MCPToolSection.servers(in: after),
      let name = MCPToolSection.repeatedNames(in: after).sorted().first
    else {
      return
    }
    throw SettingsStoreError.duplicateServerName(name: name)
  }

  /// Refuses a change that writes a `keychain:<name>` reference to the
  /// Keychain item of another key (card ^42v3rrv), from each caller: the
  /// `settings` endpoint, the MCP server registry and each other writer of
  /// the store. The item of another key is its own item name
  /// (``SecretItemName/namesOtherItem(_:ownItem:)``), or an item that
  /// another key of the merged settings names already
  /// (``SettingsSecretKeys/sharedReferenceNames(in:)``). A free item name
  /// (D101) passes, except in a secret key of the `cluster` section for a
  /// write that is not a person's: that write can name only the own item of
  /// the key (``SecretItemName/modelOwnItemKeyPaths``). A reference that the
  /// level held before the change does not refuse it, so an old file does
  /// not stop the change of another key; the configuration load does not
  /// resolve such a reference.
  ///
  /// - Parameters:
  ///   - before: The rendered tree of the level before the change.
  ///   - after: The rendered tree of the level after the change.
  ///   - merged: The merged tree of the levels after the change.
  ///   - byPerson: `true` for a write of a person (``SettingsPersonWrite``).
  /// - Throws: ``SettingsStoreError/secretNotOwnItem(keyPath:reference:ownItem:)``
  ///   for the first added reference to the own item of another key;
  ///   ``SettingsStoreError/modelSecretNotOwnItem(keyPath:reference:ownItem:)``
  ///   for the first added reference of a cluster key to another item than
  ///   its own, in a write that is not a person's; or
  ///   ``SettingsStoreError/secretSharedItem(keyPath:otherKeyPath:reference:)``
  ///   for the first added reference to an item that another key names.
  private static func requireOwnItems(
    addedBy before: YAMLValue, to after: YAMLValue, merged: YAMLValue, byPerson: Bool
  ) throws {
    let added = SettingsSecretKeys.addedReferenceSlots(addedBy: before, to: after)
    if let slot = added.first(where: \.namesOtherItem) {
      throw SettingsStoreError.secretNotOwnItem(
        keyPath: slot.keyPath, reference: slot.referenceName ?? "", ownItem: slot.ownItem)
    }
    if !byPerson, let slot = added.first(where: \.refusesModelReference) {
      throw SettingsStoreError.modelSecretNotOwnItem(
        keyPath: slot.keyPath, reference: slot.referenceName ?? "", ownItem: slot.ownItem ?? "")
    }
    let shared = SettingsSecretKeys.sharedReferenceNames(in: merged)
    let sharedSlot = added.first { slot in
      slot.checksOwnItem && shared.contains(slot.referenceName ?? "")
    }
    if let slot = sharedSlot {
      let reference = slot.referenceName ?? ""
      throw SettingsStoreError.secretSharedItem(
        keyPath: slot.keyPath,
        otherKeyPath: SettingsSecretKeys.otherKeyPath(naming: reference, besides: slot, in: merged),
        reference: reference)
    }
  }

  /// Refuses a change that adds, changes or removes template syntax: each
  /// key and each value that holds a template stays at its place with the same
  /// text, and the text of the file keeps the same template tags. The second
  /// check also finds a tag in a comment, which the write drops, and a tag
  /// with no end, which a later text can end.
  ///
  /// - Parameters:
  ///   - source: The source of the level before the change.
  ///   - before: The text of the file and the source tree before the change.
  ///   - after: The text and the source tree after the change.
  ///   - keyPath: The key path of the change, for the error.
  /// - Throws: ``SettingsStoreError/templateChange(keyPath:)``.
  private static func requireSameTemplates(
    of source: SettingsSourceText, from before: (text: String, tree: YAMLValue),
    to after: (text: String, tree: YAMLValue), keyPath: [String]
  ) throws {
    guard source.templateSites(of: before.tree) == source.templateSites(of: after.tree),
      TemplateSyntax.tags(in: before.text).sorted() == TemplateSyntax.tags(in: after.text).sorted()
    else {
      throw SettingsStoreError.templateChange(keyPath: SettingsTreeDifference.id(of: keyPath))
    }
  }

  /// Checks the merged settings with `root` as the tree of `level`: the
  /// schema check and the decode of ``ConfigurationLoader/load()``.
  ///
  /// - Parameters:
  ///   - root: The changed tree of the level.
  ///   - level: The level of the tree. A user level change is checked with
  ///     no session level; a session level change is checked over the
  ///     user level.
  ///   - requiresKnownProfile: `true` when the change selects the
  ///     profile (``ConfigurationLoader/check(dotfolderRoot:requiresKnownProfile:)``).
  /// - Returns: The merged tree of the levels after the change.
  /// - Throws: `ConfigurationError`, `YAMLValueDecodingError`,
  ///   ``ProfileStoreError`` or ``ProfileFileError``.
  @discardableResult
  private func check(_ root: YAMLValue, of level: SettingsLevel, requiresKnownProfile: Bool)
    throws -> YAMLValue
  {
    let lowerLevels: [SettingsLevel] = level == .user ? [] : [.user]
    let lowerTrees = try lowerLevels.map { try levelState(of: $0).tree }
    let merged = try mergedSettings(over: lowerTrees + [(source: level.source, root: root)])
    try makeConfigurationLoader(
      workingDirectory: level.workingDirectory ?? Self.placeholderDirectory
    )
    .check(dotfolderRoot: merged.root, requiresKnownProfile: requiresKnownProfile)
    return merged.root
  }

  /// Writes `text` to `file` with an atomic write, and makes the folder of
  /// the file first.
  ///
  /// - Parameters:
  ///   - text: The file text.
  ///   - file: The `config.yaml` of a level.
  /// - Throws: The error of the folder or of the write.
  private static func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
  }

  // MARK: - Levels

  /// The merged settings of one working directory: the defaults layer, the
  /// user level and the session level of `cwd`, and the configuration
  /// loader of `cwd` that takes the merged tree further.
  ///
  /// - Parameter cwd: The working directory of the session, or `nil` for
  ///   the user level only. With `nil`, the loader is the loader of
  ///   ``placeholderDirectory``: its builtin layer is the same for each
  ///   working directory.
  /// - Returns: The merged tree with its sources, and the loader.
  /// - Throws: What ``levelState(of:)`` and a read of the defaults file
  ///   throw.
  private func mergedSettings(for cwd: URL?) throws -> (
    settings: MergedSettings, loader: ConfigurationLoader
  ) {
    (
      try mergedSettings(for: cwd) { try levelState(of: $0).tree },
      makeConfigurationLoader(workingDirectory: cwd ?? Self.placeholderDirectory)
    )
  }

  /// The merged settings of the defaults layer and the levels of `cwd`:
  /// the one merge of the store and of the synchronous read
  /// (``mergedRootNow(for:)``). Only the source of the tree of each level
  /// differs between the two.
  ///
  /// - Parameters:
  ///   - cwd: The working directory of the session, or `nil` for the user
  ///     level only.
  ///   - levelTree: Gives the tree of a level with its source.
  /// - Returns: The merged tree and its sources.
  /// - Throws: What `levelTree` throws; what a read of the defaults file
  ///   throws.
  private nonisolated func mergedSettings(
    for cwd: URL?, treeOf levelTree: (SettingsLevel) throws -> MergedSettings.LevelTree
  ) throws -> MergedSettings {
    try mergedSettings(over: SettingsLevel.watched(cwd: cwd).map(levelTree))
  }

  /// The merged settings of the defaults layer and `trees`.
  ///
  /// - Parameter trees: The trees of the levels, lowest precedence first.
  /// - Returns: The merged tree and its sources.
  /// - Throws: What a read of the defaults file throws.
  private nonisolated func mergedSettings(over trees: [MergedSettings.LevelTree]) throws
    -> MergedSettings
  {
    MergedSettings(levels: try defaultsTrees() + trees)
  }

  /// The tree of the defaults layer, read from the disk now, or no tree
  /// when the environment names no defaults layer.
  ///
  /// It reads no state of the store, thus a synchronous caller reads it too
  /// (``mergedRootNow(for:)``).
  ///
  /// - Returns: No tree, or one tree with the source `.defaults`.
  /// - Throws: What a read of the file throws.
  private nonisolated func defaultsTrees() throws -> [MergedSettings.LevelTree] {
    guard let layer = layer(of: .defaults, workingDirectory: Self.placeholderDirectory) else {
      return []
    }
    return [(source: .defaults, root: try LevelFile(layer: layer).read().root)]
  }

  /// The settings object of `level`: the object in memory, or a new object
  /// that the store reads from the file. The store keeps the new object and
  /// starts to watch its folder only for a level that it holds (the user
  /// level, or a followed session level). For another session level it
  /// gives an object that it does not keep, with no watch. A read of the
  /// file logs the change of an outside write that no watch saw
  /// (``logUnwatchedChange(of:file:root:)``).
  ///
  /// - Parameters:
  ///   - level: The level.
  ///   - logsUnwatchedChange: `false` when the caller logs that change
  ///     itself. The default is `true`.
  /// - Returns: The state of the level.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders
  ///   give no folder for the level; what a read of the file throws.
  private func levelState(
    of level: SettingsLevel, loggingUnwatchedChange logsUnwatchedChange: Bool = true
  ) throws -> LevelState {
    let levelFile = try levelFile(of: level)
    let file = levelFile.file
    if let state = levels[file.path] {
      return state
    }
    let (text, root) = try levelFile.read()
    if logsUnwatchedChange {
      logUnwatchedChange(of: level, file: file, root: root)
    }
    let watcher = holds(level) ? makeWatch(of: levelFile.layer, file: file) : nil
    let state = LevelState(
      level: level, layer: levelFile.layer, root: root, text: text, watcher: watcher)
    keep(state)
    return state
  }

  /// Starts the watch of the folder of the `config.yaml` of a level.
  ///
  /// - Parameters:
  ///   - layer: The dotfolder layer of the level.
  ///   - file: The `config.yaml` of the level.
  /// - Returns: The watch, or `nil` when the store has no watch service.
  private func makeWatch(of layer: DotfolderStack.Layer, file: URL) -> DotfolderRootWatch? {
    watchService.map { service in
      DotfolderRootWatch(
        root: layer.root, source: layer.source, service: service, owner: .settingsLevel,
        concerns: { DotfolderRootWatch.names($0, file: file.lastPathComponent) }
      ) { [weak self] in
        self?.fileDidChange(at: file)
      }
    }
  }

  /// Sends and logs a change with no key path when the tree of a level
  /// differs from the tree that the store saw last while it did not hold
  /// the level (``unwatchedRoots``). The append to the log is queued before
  /// this call returns, thus a ``loggedChanges(after:limitedTo:)`` after it
  /// has the change.
  ///
  /// - Parameters:
  ///   - level: The level.
  ///   - file: The `config.yaml` of the level.
  ///   - root: The tree of the file now.
  private func logUnwatchedChange(of level: SettingsLevel, file: URL, root: YAMLValue) {
    guard let seen = unwatchedRoots[file.path], seen != root else {
      return
    }
    let logged = Self.outsideChange(of: level, from: seen, to: root)
    send(logged.change)
    queueAppend(logged)
  }

  /// The logged change of an outside write of a level: a change with no key
  /// path, whose ids name each key that differs between the two trees.
  ///
  /// - Parameters:
  ///   - level: The level.
  ///   - before: The tree of the level before the write.
  ///   - after: The tree of the level after the write.
  /// - Returns: The change and its ids.
  private static func outsideChange(
    of level: SettingsLevel, from before: YAMLValue, to after: YAMLValue
  ) -> SettingsLoggedChange {
    SettingsLoggedChange(
      change: SettingsChange(level: level, keyPath: nil),
      ids: SettingsTreeDifference.ids(from: before, to: after))
  }

  /// The state of `level` for a read of the settings: ``levelState(of:)``, with a file that
  /// does not read, render or parse given as its ``SettingsLoadError``.
  ///
  /// The store keeps no last good value of a level that it does not hold (a session level with
  /// no follower), so such a read has no value to give: the caller gets the load error, which
  /// the endpoint gives with a code.
  ///
  /// - Parameter level: The level.
  /// - Returns: The state of the level.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders give no folder for
  ///   the level; else the ``SettingsLoadError`` of the file.
  private func readState(of level: SettingsLevel) throws -> LevelState {
    do {
      return try levelState(of: level)
    } catch let error as SettingsStoreError {
      throw error
    } catch {
      throw SettingsLoadError(level: level, path: try levelFile(of: level).file.path, error: error)
    }
  }

  /// The merged settings of `cwd` for a read of the settings (``readState(of:)``).
  ///
  /// - Parameter cwd: The working directory of the session, or `nil` for the user level only.
  /// - Returns: The merged tree and its sources.
  /// - Throws: What ``readState(of:)`` and a read of the defaults file throw.
  private func settingsToRead(for cwd: URL?) throws -> MergedSettings {
    try mergedSettings(for: cwd) { try readState(of: $0).tree }
  }

  /// Keeps `state` as the state of its level in ``levels``, and its tree in
  /// ``levelRoots``, when the store holds the level. For a level that the
  /// store does not hold, it keeps only the tree in ``unwatchedRoots``: the
  /// next read reads the file.
  ///
  /// - Parameter state: The new state of the level.
  private func keep(_ state: LevelState) {
    guard holds(state.level) else {
      unwatchedRoots[state.file.path] = state.root
      return
    }
    unwatchedRoots.removeValue(forKey: state.file.path)
    levels[state.file.path] = state
    levelRoots.withLock { $0[state.file.path] = state.root }
    if case .session(let cwd) = state.level, let key = followers.key(of: cwd) {
      levelKeys[state.file.path] = key
    }
  }

  /// The `config.yaml` of `level`, before the store reads it.
  ///
  /// - Parameter level: The level.
  /// - Returns: The file of the dotfolder layer of the level.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders
  ///   give no folder for the level.
  private nonisolated func levelFile(of level: SettingsLevel) throws -> LevelFile {
    let workingDirectory = level.workingDirectory ?? Self.placeholderDirectory
    guard let layer = layer(of: level.source, workingDirectory: workingDirectory) else {
      throw SettingsStoreError.noLayer(level)
    }
    return LevelFile(layer: layer)
  }

  /// The layer of `source` in the configuration stack of
  /// `workingDirectory`.
  ///
  /// - Parameters:
  ///   - source: The source of the layer.
  ///   - workingDirectory: The working directory of the stack.
  /// - Returns: The layer, or `nil` when the stack has no such layer.
  private nonisolated func layer(of source: DotfolderStack.Source, workingDirectory: URL)
    -> DotfolderStack.Layer?
  {
    settingsFolders.stack(for: .configuration, workingDirectory: workingDirectory)
      .layers.first { $0.source == source }
  }

  // MARK: - Synchronous reads

  /// The merged tree of the defaults layer, the user level and the session
  /// level of `cwd`, with no hop to the store. A synchronous caller on any
  /// thread calls it, for example the recap policy of the Router session
  /// directory (``isSessionRecapOnNow(for:)``).
  ///
  /// A level that the store holds gives its tree from ``levelRoots``, thus a
  /// `set`, a `clear` and a reload after an outside write apply at the next
  /// call. A held level whose reload failed gives its last good tree, as the
  /// merge of the store does (``reload(_:)``). A level that the store does
  /// not hold yet gives the tree of its file, read from the disk now. The
  /// call does not start a watch. The builtin layer is not in the tree.
  ///
  /// - Parameter cwd: The working directory of the session, or `nil` for
  ///   the user level only.
  /// - Returns: The merged tree, or `.null` when no level sets a key.
  /// - Throws: ``SettingsStoreError/noLayer(_:)`` when the settings folders
  ///   give no folder for a level; what a read of a file throws.
  nonisolated func mergedRootNow(for cwd: URL?) throws -> YAMLValue {
    try mergedSettings(for: cwd, treeOf: levelTreeNow(of:)).root
  }

  /// The tree of `level` for ``mergedRootNow(for:)``: the tree in
  /// ``levelRoots``, else the tree of the file of the level.
  ///
  /// - Parameter level: The level.
  /// - Returns: The tree of the level with its source.
  /// - Throws: What ``mergedRootNow(for:)`` throws.
  private nonisolated func levelTreeNow(of level: SettingsLevel) throws
    -> MergedSettings.LevelTree
  {
    let levelFile = try levelFile(of: level)
    let source = levelFile.layer.source
    if let root = levelRoots.withLock({ $0[levelFile.file.path] }) {
      return (source: source, root: root)
    }
    return (source: source, root: try levelFile.read().root)
  }

  // MARK: - Outside changes

  /// Starts the reload of the level of `file` after its watcher saw a
  /// change. The watcher calls it on its own queue, thus a task takes the
  /// reload to the store.
  ///
  /// - Parameter file: The `config.yaml` that changed.
  private nonisolated func fileDidChange(at file: URL) {
    Task { [weak self] in
      await self?.reload(file)
    }
  }

  /// Reads the file of a level again, and sends and logs a change with no
  /// key path when the text or the load error of the level changed. The ids
  /// of the change name each key that differs from the tree before.
  ///
  /// A file that cannot be read, rendered or parsed keeps the last good
  /// tree and text of the level, and sets its load error
  /// (``SettingsLoadError``). The store logs the type of the error. A read
  /// that works clears the load error, also when the text is the last good
  /// text. Thus a change goes out when the error starts, changes or clears,
  /// and a second read of the same bad text sends no change.
  ///
  /// The watcher of the file calls it. A test calls it to read the file
  /// again at a known time.
  ///
  /// - Parameter file: The `config.yaml` of the level.
  func reload(_ file: URL) async {
    guard let before = levels[file.path] else {
      return
    }
    let after = Self.reloaded(before)
    guard after.text != before.text || after.loadError != before.loadError else {
      return
    }
    keep(after)
    await record(Self.outsideChange(of: after.level, from: before.root, to: after.root))
  }

  /// The state of a level after a new read of its file.
  ///
  /// - Parameter state: The state of the level before the read.
  /// - Returns: The state with the new tree and text and no load error, or
  ///   the state with its tree and text and the load error of the read.
  private static func reloaded(_ state: LevelState) -> LevelState {
    var reloaded = state
    do {
      let text = try text(of: state.file)
      if text != state.text {
        reloaded.root = try renderedTree(of: text, layer: state.layer)
        reloaded.text = text
      }
      reloaded.loadError = nil
    } catch {
      ACPAgentTelemetry.logger(.configuration).warning(
        "A settings file changed, and the store could not read it again. The settings in memory stay.",
        metadata: ACPAgentTelemetry.errorMetadata(error))
      reloaded.loadError = SettingsLoadError(
        level: state.level, path: state.file.path, error: error)
    }
    return reloaded
  }

  /// Sends a change to each open ``changes()`` stream, and appends it to
  /// the change log.
  ///
  /// - Parameter logged: The change and its ids.
  private func record(_ logged: SettingsLoggedChange) async {
    send(logged.change)
    await appendToLog(logged)
  }

  /// Appends a change to the change log after each change before it, and
  /// waits until the log has it, thus a ``changeCursor()`` after this call
  /// is the cursor of this change or of a later one.
  ///
  /// - Parameter logged: The change and its ids.
  private func appendToLog(_ logged: SettingsLoggedChange) async {
    await queueAppend(logged).value
  }

  /// Queues the append of a change to the change log after each change
  /// before it, and does not wait for it.
  ///
  /// - Parameter logged: The change and its ids.
  /// - Returns: The task of the append.
  @discardableResult
  private func queueAppend(_ logged: SettingsLoggedChange) -> Task<Void, Never> {
    let previous = lastAppend
    let append = Task { [changeLog] in
      await previous?.value
      let keys = logged.keys
      await changeLog.append(logged, key: keys[0], relatedKeys: Array(keys.dropFirst()))
    }
    lastAppend = append
    return append
  }

  /// Sends `change` to each open ``changes()`` stream.
  ///
  /// - Parameter change: The change.
  private func send(_ change: SettingsChange) {
    let continuations = subscribers.withLock { Array($0.values) }
    for continuation in continuations {
      continuation.yield(change)
    }
  }

  // MARK: - Files

  /// The `config.yaml` of `layer`.
  ///
  /// - Parameter layer: The layer.
  /// - Returns: The file URL.
  private static func configFile(of layer: DotfolderStack.Layer) -> URL {
    layer.root.appendingPathComponent(ConfigurationLoader.configFileName)
  }

  /// The text of `file`.
  ///
  /// - Parameter file: The file.
  /// - Returns: The text, or `nil` when there is no file.
  /// - Throws: The read error of a file that is there.
  private static func text(of file: URL) throws -> String? {
    guard FileManager.default.fileExists(atPath: file.path) else {
      return nil
    }
    return try String(contentsOf: file, encoding: .utf8)
  }

  /// The rendered tree of a source text of the `config.yaml` of `layer`:
  /// the text rendered under the trust of its layer and parsed, as
  /// `LayeredYAMLDocument` reads a layer file. The trust rule is the rule
  /// of `LayeredYAMLDocument`: the defaults layer is trusted, and each
  /// other layer is not.
  ///
  /// - Parameters:
  ///   - text: The source text, or `nil` when there is no file.
  ///   - layer: The layer of the file.
  /// - Returns: The tree, or `.null` when there is no text.
  /// - Throws: `LayeredYAMLDocumentError` for a text that cannot be
  ///   rendered or parsed. The message of a parse error holds no line of
  ///   the rendered text (``SettingsLoadError/parserMessage(_:hidingLinesOf:)``),
  ///   because a rendered line can hold a secret value.
  private static func renderedTree(of text: String?, layer: DotfolderStack.Layer) throws
    -> YAMLValue
  {
    guard let text else {
      return .null
    }
    let path = configFile(of: layer).path
    let trust: TemplateEngine.Trust = layer.source == .defaults ? .trusted : .untrusted
    let rendered: String
    do {
      rendered = try TemplateEngine(partials: DotfolderStack(layers: [layer]))
        .render(text, context: TemplateContext(), trust: trust)
    } catch {
      throw LayeredYAMLDocumentError.renderingFailed(path: path, message: String(describing: error))
    }
    do {
      return try YAMLValue.parse(rendered)
    } catch YAMLValueParsingError.malformed(let line, let message) {
      throw LayeredYAMLDocumentError.malformed(
        path: path, line: line,
        message: SettingsLoadError.parserMessage(message, hidingLinesOf: rendered))
    }
  }
}

extension SettingsStoreError: CodedError {
  /// The code of ``secretNotOwnItem(keyPath:reference:ownItem:)``.
  public static let secretNotOwnItemCode = "SECRET_NOT_OWN_ITEM"

  /// The code of ``secretSharedItem(keyPath:otherKeyPath:reference:)``.
  public static let secretSharedItemCode = "SECRET_SHARED_ITEM"

  /// The code of ``duplicateServerName(name:)``: the code of each value that
  /// the `settings` endpoint refuses as not valid.
  public static let invalidValueCode = "INVALID_VALUE"

  /// The code of ``noLayer(_:)`` and ``retiredKey(keyPath:)``: the code that
  /// the `settings` endpoint gives for them too.
  public static let noLevelCode = "NO_LEVEL"

  /// The code of the error. Each endpoint that gives a store error gives
  /// this code, for example the `mcpServers` endpoint, whose secret port
  /// writes through the store; the `settings` endpoint gives the same codes
  /// (``SettingsGraphError``).
  public var code: String {
    switch self {
    case .noLayer, .retiredKey: Self.noLevelCode
    case .marketplacesChange, .templateChange: ChildAgentRun.refusalCode
    case .secretNotOwnItem, .modelSecretNotOwnItem: Self.secretNotOwnItemCode
    case .secretSharedItem: Self.secretSharedItemCode
    case .duplicateServerName: Self.invalidValueCode
    }
  }

  /// The message of the error. For a refused secret item it is the text
  /// for a person, and ``correction`` is the text for a model; each other
  /// case has one text, its ``description``.
  public var message: String {
    switch self {
    case .secretNotOwnItem:
      SecretItemName.notOwnItemMessage
    case .secretSharedItem:
      SecretItemName.sharedItemMessage
    case .modelSecretNotOwnItem:
      SecretItemName.modelNotOwnItemMessage
    case .noLayer, .retiredKey, .marketplacesChange, .templateChange, .duplicateServerName:
      description
    }
  }

  /// The text for a model of a refused secret item: the key paths, and
  /// which item to name next. `nil` for each other case.
  public var correction: String? {
    switch self {
    case .secretNotOwnItem(let keyPath, _, let ownItem):
      SecretItemName.ownItemCorrection(keyPath: keyPath, ownItem: ownItem)
    case .secretSharedItem(let keyPath, let otherKeyPath, _):
      SecretItemName.sharedItemCorrection(keyPath: keyPath, otherKeyPath: otherKeyPath)
    case .modelSecretNotOwnItem(let keyPath, _, let ownItem):
      SecretItemName.modelOwnItemCorrection(keyPath: keyPath, ownItem: ownItem)
    case .noLayer, .retiredKey, .marketplacesChange, .templateChange, .duplicateServerName:
      nil
    }
  }
}
