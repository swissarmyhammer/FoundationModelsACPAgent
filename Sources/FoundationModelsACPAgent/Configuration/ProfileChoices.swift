import Foundation

/// What a person can do when the agent has no model profile: why there is no default profile, the
/// profiles that a `profile` key can select now, and the `config.yaml` that a change must go to.
///
/// The default profiles come from one marketplace only, the one that the host ships
/// (``SettingsProfileMarketplaces/defaultProfileNames(of:projectRoot:)``). A `tools.marketplaces`
/// list that replaces it has no default profile, whatever the other marketplaces hold. A profile
/// of an other marketplace, of the user or of the project applies only when `profile` names it.
///
/// This type is the one source of the text for a person: the message of the load warning
/// (``ConfigurationWarning``), the fix of `acp-agent doctor` (``ConfigurationDoctor``) and the error
/// of an agent that does not start (``ProfileResolutionError``) all read ``cause`` and ``advice``.
/// Each sentence is true in the case that it is shown in, and the first step of ``advice`` is one
/// that helps in that case.
public struct ProfileChoices: Equatable, Sendable {
  /// What the marketplace of the default profiles gives now, and why it gives none.
  public enum Defaults: Equatable, Sendable {
    /// The host ships no marketplace, or its shipped list did not load: ``defaultMarketplace`` is
    /// `nil`.
    case noMarketplaceShipped

    /// The merged `tools.marketplaces` list does not hold the marketplace: a layer replaced the
    /// list, for example with `marketplaces: []`.
    case notListed

    /// The merged list holds the marketplace with `enabled: false`.
    case turnedOff

    /// The marketplace is listed and on, and this Mac has no copy of it: its first clone did not
    /// run yet, or it failed, for example with no network.
    case notCloned

    /// This Mac has the marketplace, and its `MARKETPLACE.md` states no `defaultProfiles` list.
    case noneStated

    /// The `defaultProfiles` list of the marketplace cannot be used, for example because it names
    /// a profile that has no file. `message` is the message of the marketplace.
    case unusable(message: String)

    /// The marketplace states default profiles, and none of them fits this Mac: this Mac is not
    /// supported (``DefaultProfileChoice/notSupported(_:)``). The loader that got that choice
    /// puts this case in place of ``stated(names:)`` (``ProfileChoices/notSupported(_:)``).
    case notSupported(MacNotSupported)

    /// The marketplace states these default profiles now, from the largest to the smallest. The
    /// agent still has no profile: the host chose its profile before the marketplace was there
    /// (a skipped launch sync), or this agent cannot load a file of the list.
    case stated(names: [String])
  }

  /// The `config.yaml` that a change of one key must go to, so that the change applies.
  public struct File: Equatable, Sendable {
    /// The path of the file: the file of the project when the project layer sets the key, else
    /// the file of the user. The file of the user is named also when it does not exist yet.
    public let path: String

    /// `true` when this file sets the key now. `false` when no file of a person sets it: the
    /// value is the one that the host ships.
    public let setsKey: Bool

    /// The path of the `config.yaml` of the user when ``path`` is the file of the project, whose
    /// key wins over the key of the user. `nil` when ``path`` is the file of the user.
    public let overridden: String?

    /// Makes the file of a key.
    ///
    /// - Parameters:
    ///   - path: The path of the file to change.
    ///   - setsKey: `true` when the file sets the key now.
    ///   - overridden: The path of the file of the user that a project file wins over, or `nil`.
    public init(path: String, setsKey: Bool, overridden: String? = nil) {
      self.path = path
      self.setsKey = setsKey
      self.overridden = overridden
    }
  }

  /// These choices on a Mac that is not supported: the cause is then that no default profile
  /// fits, with the two figures of `reason`, and no step with the marketplace helps. The
  /// selection of a profile by its name stays: a person can run a profile that this Mac holds
  /// with a smaller window.
  ///
  /// - Parameter reason: Why this Mac is not supported, or `nil` when it is supported.
  /// - Returns: The choices with ``Defaults/notSupported(_:)``, or these choices for `nil`.
  func notSupported(_ reason: MacNotSupported?) -> ProfileChoices {
    guard let reason else {
      return self
    }
    return ProfileChoices(
      defaultMarketplace: defaultMarketplace, defaults: .notSupported(reason), found: found,
      marketplacesFile: marketplacesFile, profileFile: profileFile)
  }

  /// Why this Mac is not supported, or `nil` when that is not why there is no default profile.
  public var notSupported: MacNotSupported? {
    guard case .notSupported(let reason) = defaults else {
      return nil
    }
    return reason
  }

  /// The URL of the marketplace that gives the default profiles: the `url` of the first entry of
  /// the list that the HOST SHIPS (the builtin file and the defaults layer), not of the merged
  /// list that a person sees. `nil` when the host ships no marketplace, and when its shipped list
  /// does not load.
  ///
  /// The agent finds the marketplace in the merged list by this exact text. Thus the entry that
  /// ``advice`` tells a person to add is the entry that the agent then finds.
  public let defaultMarketplace: String?

  /// Why there is no default profile.
  public let defaults: Defaults

  /// The names of the profiles that the layers have now and that decode.
  public let found: [String]

  /// The `config.yaml` that holds the `tools.marketplaces` list in effect, or `nil` when the
  /// files of the configuration were not read.
  public let marketplacesFile: File?

  /// The `config.yaml` that a `profile` key must go to, or `nil` when the files of the
  /// configuration were not read.
  public let profileFile: File?

  /// Makes the choices.
  ///
  /// - Parameters:
  ///   - defaultMarketplace: The URL of the marketplace of the default profiles, or `nil`.
  ///   - defaults: Why there is no default profile.
  ///   - found: The names of the profiles that the layers have.
  ///   - marketplacesFile: The file of the marketplace list in effect, or `nil`.
  ///   - profileFile: The file that a `profile` key must go to, or `nil`.
  public init(
    defaultMarketplace: String?, defaults: Defaults, found: [String], marketplacesFile: File? = nil,
    profileFile: File? = nil
  ) {
    self.defaultMarketplace = defaultMarketplace
    self.defaults = defaults
    self.found = found
    self.marketplacesFile = marketplacesFile
    self.profileFile = profileFile
  }

  // MARK: - The words

  /// The dotted key of the marketplace list in a `config.yaml`.
  static let marketplacesKey = MarketplacesSettingKey.keyPath.joined(
    separator: LoadedConfiguration.keyPathSeparator)

  /// The key that selects a profile in a `config.yaml`.
  static let profileKey = AgentConfiguration.CodingKeys.profile.stringValue

  /// The command that saves a profile file, with its two arguments.
  static let saveCommand = "acp-agent profiles save <name> <file>"

  /// The key of a marketplace entry that turns it off, with the value that does so.
  static let turnedOffEntry = "enabled: false"

  /// The words for the file of a key: its path, and, for a file of the project, that its key
  /// applies in place of the key of the file of the user.
  ///
  /// - Parameters:
  ///   - file: The file, or `nil` when the files were not read.
  ///   - key: The dotted key.
  /// - Returns: The words.
  private static func place(of file: File?, key: String) -> String {
    guard let file else {
      return ConfigurationLoader.configFileName
    }
    guard let overridden = file.overridden else {
      return "\"\(file.path)\""
    }
    return "\"\(file.path)\" (the file of the project: its \"\(key)\" applies, not the one of "
      + "\"\(overridden)\")"
  }

  /// The words for the marketplace list in effect: the key, and the file that sets it when a
  /// file of a person does.
  private var listInEffect: String {
    guard let marketplacesFile, marketplacesFile.setsKey else {
      return "\"\(Self.marketplacesKey)\""
    }
    return "\"\(Self.marketplacesKey)\" of \(Self.place(of: marketplacesFile, key: Self.marketplacesKey))"
  }

  /// The default profiles that the marketplace states and that this agent does not load.
  ///
  /// - Parameter names: The stated names.
  /// - Returns: The names that ``found`` does not have.
  private func notLoaded(of names: [String]) -> [String] {
    names.filter { !found.contains($0) }
  }

  /// Why there is no default profile, as one clause that is true in this case. It names the
  /// marketplace, and the file whose list is in effect when the list is the cause.
  var cause: String {
    guard let defaultMarketplace else {
      return "this agent ships no marketplace of default profiles"
    }
    let only = "only the marketplace \"\(defaultMarketplace)\" gives default profiles, and "
    switch defaults {
    case .noMarketplaceShipped:
      return "this agent ships no marketplace of default profiles"
    case .notSupported(let reason):
      return reason.clause
    case .notListed:
      return only + "\(listInEffect) does not list it"
    case .turnedOff:
      return only + "\(listInEffect) turns it off"
    case .notCloned:
      return only + "this Mac has no copy of it yet"
    case .noneStated:
      return only + "its MARKETPLACE.md states no \"defaultProfiles\" list"
    case .unusable(let message):
      return only + "its \"defaultProfiles\" list cannot be used: \(message)"
    case .stated(let names):
      let stated =
        "the marketplace \"\(defaultMarketplace)\" states the default profiles "
        + "\(names.joined(separator: ", ")) now"
      let missing = notLoaded(of: names)
      return missing.isEmpty
        ? stated : stated + ", and this agent cannot load \(missing.joined(separator: ", "))"
    }
  }

  /// The step that gives the agent a default profile again, or `nil` when no step with the
  /// marketplace helps in this case.
  private var defaultsStep: String? {
    guard let defaultMarketplace else {
      return nil
    }
    let place = Self.place(of: marketplacesFile, key: Self.marketplacesKey)
    let start = ", then start the agent with the network on"
    let add = "add \"- url: \(defaultMarketplace)\" to \"\(Self.marketplacesKey)\" in \(place)" + start
    switch defaults {
    case .notListed:
      return add
    case .turnedOff:
      guard marketplacesFile?.setsKey != false else {
        return add
      }
      return "remove \"\(Self.turnedOffEntry)\" from the marketplace \"\(defaultMarketplace)\" in "
        + "\"\(Self.marketplacesKey)\" of \(place)" + start
    case .notCloned:
      return "start the agent with the network on: it clones the marketplace "
        + "\"\(defaultMarketplace)\" at its start"
    case .stated(let names) where notLoaded(of: names).isEmpty:
      return "start the agent again: it then chooses one of the default profiles"
    case .noMarketplaceShipped, .noneStated, .unusable, .stated, .notSupported:
      return nil
    }
  }

  /// The step that selects a profile by its name. It helps in each case: a selected profile needs
  /// no default profile.
  private var selectionStep: String {
    let place = Self.place(of: profileFile, key: Self.profileKey)
    guard found.isEmpty else {
      return "set \"\(Self.profileKey)\" in \(place) to one of: \(found.joined(separator: ", "))"
    }
    return "save a profile with \"\(Self.saveCommand)\" (<file> is a YAML profile with a "
      + "\"standard\" list), then set \"\(Self.profileKey): <name>\" in \(place)"
  }

  /// What to do, the step that helps now first: the step that gives a default profile again when
  /// there is one, then the selection of a profile by its name.
  var advice: String {
    defaultsStep.map { "\($0); or \(selectionStep)" } ?? selectionStep
  }
}
