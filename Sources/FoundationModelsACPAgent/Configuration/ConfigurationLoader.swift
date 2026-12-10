import Foundation
import FoundationModelsRouter
import FoundationModelsExtras
import FoundationModelsSkills
import Logging

/// A schema failure the loader finds in the merged `config.yaml` tree before
/// the decode.
public enum ConfigurationError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The document's root is a scalar or a list, so it holds no section.
  case documentNotAMapping
  /// A known section holds a key it does not decode.
  case unknownKey(section: String, key: String)
  /// A map whose keys are a closed set holds a key that is not in the
  /// set, such as a provider name of `tools.web.apiKeys` that no provider
  /// has. The error lists the valid keys, because a person cannot see
  /// them in the document.
  case unknownMapKey(section: String, key: String, validKeys: [String])
  /// A secret reference `keychain:<name>` that must have a value has none
  /// in the secret store, such as a login secret of the `cluster` section.
  /// The error names the reference, and never a value.
  case unresolvedSecret(keyPath: String, reference: String)

  /// A human-readable reason that names the section and the key.
  public var description: String {
    switch self {
    case .documentNotAMapping:
      return "\(ConfigurationLoader.configFileName): the document must be a mapping of sections"
    case .unknownKey(let section, let key):
      return
        "\(ConfigurationLoader.configFileName): unknown key \"\(key)\" in section \"\(section)\""
    case .unknownMapKey(let section, let key, let validKeys):
      return
        "\(ConfigurationLoader.configFileName): unknown key \"\(key)\" in section \"\(section)\"; "
        + "the valid keys are \(validKeys.joined(separator: ", "))"
    case .unresolvedSecret(let keyPath, let reference):
      return
        "\(ConfigurationLoader.configFileName): \(keyPath) names "
        + "\(ConfiguredSecret.referencePrefix)\(reference), which has no value in the Keychain"
    }
  }
}

extension ConfigurationError {
  /// Throws `.unknownKey` for the first key of `body`, in key order, that
  /// `knownKeys` does not contain. A body that is not a mapping has no
  /// keys to check.
  static func checkKeys(of body: YAMLValue, against knownKeys: Set<String>, section: String)
    throws
  {
    guard case .dictionary(let keys) = body else {
      return
    }
    if let unknownKey = keys.keys.sorted().first(where: { !knownKeys.contains($0) }) {
      throw ConfigurationError.unknownKey(section: section, key: unknownKey)
    }
  }
}

/// A condition the loader reports and continues past.
public enum ConfigurationWarning: Equatable, Sendable, CustomStringConvertible {
  /// A top-level section no schema section is named after.
  case unknownSection(name: String)

  /// A key under `tools:` that names no tool in the roster.
  case unknownToolSection(name: String)

  /// A `tools:` entry that tries to turn off a tool that is always on:
  /// `tools.skills: false`, `tools.agents: false`, or
  /// `tools.agents.enabled: false`. The loader ignores the request, and
  /// the tool stays on. `section` is the key of the tool under `tools:`.
  case cannotDisable(section: String)

  /// A secret reference `keychain:<name>` whose store has no item for the
  /// name (ACPA-18, D101). The key acts as not set. `keyPath` is the
  /// dotted key path of the secret, such as `tools.web.apiKeys.tavily`, or
  /// `tools.mcp.<server>.headers.<header>` for an MCP server, and
  /// `reference` is the name. The warning never holds a value.
  case unresolvedSecret(keyPath: String, reference: String)

  /// A secret reference `keychain:<name>` whose lookup threw, for example
  /// because the Keychain is locked or refused the access (ACPA-18, D101).
  /// The key acts as not set. `keyPath` is the dotted key path of the
  /// secret, and `reference` is the name. The warning never holds a value,
  /// and it does not hold the error of the store.
  case unreadableSecret(keyPath: String, reference: String)

  /// A secret reference `keychain:<name>` that names the Keychain item of
  /// another key (card ^42v3rrv), such as an MCP header that names the
  /// item of another server. The loader does not resolve it: a web API key
  /// acts as not set, and an MCP server with such a reference is not
  /// connected. `keyPath` is the dotted key path of the secret, `reference`
  /// is the name, and `ownItem` is the one item that the key can name
  /// (``SecretItemName``), or `nil` for a key that can name no item. The
  /// warning never holds a value.
  case otherItemSecret(keyPath: String, reference: String, ownItem: String?)

  /// A secret reference `keychain:<name>` that names an item that another
  /// key of the configuration names too (card ^42v3rrv). The loader does
  /// not resolve it for any of the keys: a web API key acts as not set, and
  /// an MCP server with such a reference is not connected. `keyPath` is the
  /// dotted key path of the secret, and `reference` is the name.
  case sharedSecret(keyPath: String, reference: String)

  /// A server with a `keychain:` reference whose name another server of the
  /// `tools.mcp` list has too: it gets no secret, and it is not connected.
  /// `name` is the name.
  case duplicateServerName(name: String)

  /// A server of a project `tools.mcp` list that has the name of a server
  /// of the user configuration and another address (card ^42v3rrv): it does
  /// not get the secrets of the user server, and it is not connected. `name`
  /// is the name of the server.
  case projectServerChanged(name: String)

  /// A secret reference `keychain:<name>` of a server of a project
  /// `tools.mcp` list that names an item that a server of the user
  /// configuration owns or names (card ^42v3rrv). The server is not
  /// connected. `keyPath` is the dotted key path of the secret, and
  /// `reference` is the name.
  case projectUserItem(keyPath: String, reference: String)

  /// An entry with a `keychain:` reference whose address now is not the
  /// address that a person last wrote (``SecretAddressBook``, card
  /// ^m9df7c5): for example a model changed the url of an MCP server, or
  /// gave the item of a cleared key to a new server. The entry gets no
  /// secret: an MCP server is not connected, and a web API key acts as not
  /// set. `keyPath` is the dotted key path of the entry, such as
  /// `tools.mcp.github`, `kind` is its kind, `name` is its name, and
  /// `address` is the text of its address now. The description is the
  /// text that a person reads.
  case secretAddressChanged(
    keyPath: String, kind: SecretAddressEntry.Kind, name: String, address: String)

  /// A key that the section had before and does not decode now, such as
  /// `profile.standard` or `profile.kvBits` of the old map form of
  /// `profile`. The loader ignores the key.
  case retiredKey(section: String, key: String)

  /// A layer that has a key and the old name of that key, such as
  /// `tools.marketplaces` and `tools.skills.marketplaces`. The loader uses the
  /// value of the new key and ignores the value of the old key. `keyPath` is
  /// the old key path, `newKeyPath` is the new key path, and `layer` is the
  /// layer of the file.
  case replacedKey(keyPath: String, newKeyPath: String, layer: ConfigurationLayerName)

  /// A top-level section that the configuration no longer has, with a
  /// body that is not a mapping (D187). The loader ignores it.
  case retiredSection(name: String)

  /// A `profile` name that no layer of the profiles has. The load uses the
  /// fallback profile (``ConfigurationLoader/fallbackProfileName``) and
  /// continues.
  /// `name` is the value of `profile`, `available` is each name that a
  /// layer has, and `fallback` is the name of the profile that the load
  /// uses.
  case unknownProfile(name: String, available: [String], fallback: String)

  /// No layer of the profiles has the selected profile, and no layer has
  /// the fallback profile either, for example before the first clone of the
  /// marketplace of the default profiles (D226). The profile of the load is
  /// not available (``ProfileConfiguration/isUnavailable``), and the agent
  /// does not start. `name` is the selected name, and `fallback` is the
  /// name of the fallback profile.
  case noProfile(name: String, fallback: String)

  /// No default profile is there, and no layer has the selected profile:
  /// the marketplaces state no default profile, for example before the
  /// first clone of the marketplace of the default profiles, when that
  /// clone failed, with an empty marketplace list, or with a marketplace
  /// whose `MARKETPLACE.md` has no `defaultProfiles` list (D203, D226). The
  /// profile of the load is not available
  /// (``ProfileConfiguration/isUnavailable``), and the agent does not start.
  /// `name` is the selected name, or `nil` when no layer sets `profile`.
  case noDefaultProfile(name: String?)

  /// A `profiles.<name>.effort` value that is not a reasoning effort level
  /// of the model of a new session (D218). The session takes the default
  /// level of the model, and `session/new` continues. `profile` is the name
  /// of the profile, `value` is the value of the key, `levels` is each
  /// level that a session on the model can take (empty for a model with no
  /// levels), and `defaultLevel` is the default level of the model, or
  /// `nil` for a model with no levels.
  case unknownEffort(profile: String, value: String, levels: [String], defaultLevel: String?)

  /// What replaces a key that is no longer used, for the message of the
  /// warning.
  ///
  /// - Parameter section: The section of the key.
  /// - Returns: The hint, with its leading separator, or empty.
  private static func retiredHint(section: String) -> String {
    if section == AgentConfiguration.CodingKeys.profile.stringValue {
      return "; set \"profile\" to a name that `acp-agent profiles list` gives"
    }
    if AgentConfiguration.retiredSections.contains(section) {
      return "; each session records its full transcript in its project, at .<name>/transcripts/"
    }
    return ""
  }

  /// A human-readable message that names the section.
  public var description: String {
    switch self {
    case .unknownSection(let name):
      return "\(ConfigurationLoader.configFileName): unknown section \"\(name)\" is ignored"
    case .unknownToolSection(let name):
      return
        "\(ConfigurationLoader.configFileName): unknown tool section \"tools.\(name)\" is ignored"
    case .cannotDisable(let section):
      return
        "\(ConfigurationLoader.configFileName): the tool section \"tools.\(section)\" cannot be turned off; the tool stays on"
    case .unresolvedSecret(let keyPath, let reference):
      return
        "\(ConfigurationLoader.configFileName): the secret store has no item for the reference \"\(ConfiguredSecret.referencePrefix)\(reference)\" of \"\(keyPath)\"; the key is not set"
    case .unreadableSecret(let keyPath, let reference):
      return
        "\(ConfigurationLoader.configFileName): the secret store could not read the item for the reference \"\(ConfiguredSecret.referencePrefix)\(reference)\" of \"\(keyPath)\"; the lookup failed and the key is not set"
    case .otherItemSecret(let keyPath, let reference, let ownItem):
      return
        "\(ConfigurationLoader.configFileName): \"\(keyPath)\" names \"\(ConfiguredSecret.referencePrefix)\(reference)\", "
        + "the own Keychain item of another key; the agent does not read it, the key is not set, and an "
        + "MCP server with the key is not connected; " + SecretItemName.ownItemHint(ownItem)
    case .sharedSecret(let keyPath, let reference):
      return
        "\(ConfigurationLoader.configFileName): \"\(keyPath)\" names \"\(ConfiguredSecret.referencePrefix)\(reference)\", "
        + "a Keychain item that another key names; the agent does not read it for either key, the key is "
        + "not set, and an MCP server with the key is not connected; " + SecretItemName.sharedItemHint
    case .duplicateServerName(let name):
      return
        "The configuration has two MCP servers with the name \u{201C}\(name)\u{201D}. "
        + "No server of that name gets a secret or connects with one."
    case .projectServerChanged(let name):
      return
        "A project configuration names the MCP server \u{201C}\(name)\u{201D} with another address. "
        + "It does not get the token of your server \u{201C}\(name)\u{201D} and does not connect."
    case .projectUserItem(let keyPath, let reference):
      return
        "\(ConfigurationLoader.configFileName) of the project: \"\(keyPath)\" names "
        + "\"\(ConfiguredSecret.referencePrefix)\(reference)\", a Keychain item of your user configuration; "
        + "the server is not connected"
    case .secretAddressChanged(_, let kind, let name, let address):
      return kind.changedText(name: name, address: address)
    case .retiredKey(let section, let key):
      return
        "\(ConfigurationLoader.configFileName): the key \"\(section).\(key)\" is no longer used and is ignored"
        + Self.retiredHint(section: section)
    case .replacedKey(let keyPath, let newKeyPath, let layer):
      return
        "\(ConfigurationLoader.configFileName) of the \(layer.rawValue) layer: the file has \"\(newKeyPath)\" and "
        + "its old name \"\(keyPath)\"; the value of \"\(newKeyPath)\" applies, and \"\(keyPath)\" is ignored"
    case .retiredSection(let name):
      return
        "\(ConfigurationLoader.configFileName): the section \"\(name)\" is no longer used and is ignored"
        + Self.retiredHint(section: name)
    case .unknownProfile(let name, let available, let fallback):
      return
        "\(ConfigurationLoader.configFileName): no profile is named \"\(name)\"; the profiles are: "
        + "\(available.joined(separator: ", ")); the agent uses the profile \"\(fallback)\""
    case .noProfile(let name, let fallback):
      return
        "\(ConfigurationLoader.configFileName): no layer has the profile \"\(name)\" or the fallback "
        + "profile \"\(fallback)\"; the default profiles are in the profiles folder of the skills "
        + "marketplace (tools.marketplaces), and the agent reads them after the first clone"
    case .noDefaultProfile(let name):
      return
        "\(ConfigurationLoader.configFileName): "
        + (name.map { "no layer has the profile \"\($0)\", and " } ?? "")
        + "the marketplaces state no default profile; the default profiles are in the profiles "
        + "folder of the skills marketplace (tools.marketplaces), and the agent reads them after "
        + "the first clone"
    case .unknownEffort(let profile, let value, let levels, let defaultLevel):
      return
        "\(ConfigurationLoader.configFileName): \"\(value)\" of \"\(sectionKeyPath)\" is not a reasoning "
        + "effort level of the model of the profile \"\(profile)\"; "
        + Self.effortHint(levels: levels, defaultLevel: defaultLevel)
    }
  }

  /// The levels of a model and the level that a session takes in place of
  /// a value that is not a level, for the message of the warning.
  ///
  /// - Parameters:
  ///   - levels: Each level of the model, or none.
  ///   - defaultLevel: The default level of the model, or `nil`.
  /// - Returns: The hint.
  private static func effortHint(levels: [String], defaultLevel: String?) -> String {
    guard !levels.isEmpty, let defaultLevel else {
      return "the model has no levels, thus the session has no level"
    }
    return "the levels are: \(levels.joined(separator: ", ")); the session uses the default level "
      + "\"\(defaultLevel)\""
  }
}

extension ConfigurationWarning {
  /// `true` for ``otherItemSecret(keyPath:reference:ownItem:)``: a
  /// reference to the Keychain item of another key.
  var isOtherItemSecret: Bool {
    guard case .otherItemSecret = self else {
      return false
    }
    return true
  }

  /// `true` for ``sharedSecret(keyPath:reference:)``: a reference to an
  /// item that another key names too.
  var isSharedSecret: Bool {
    guard case .sharedSecret = self else {
      return false
    }
    return true
  }

  /// Writes the log record of this warning: one `warning` record with a
  /// fixed message, and the section name in its metadata. The record never
  /// holds a value of the section, because a value can be a secret.
  func log() {
    ACPAgentTelemetry.logger(.configuration).warning(
      logMessage,
      metadata: [ACPAgentTelemetry.LogMetadataKey.configSection: "\(sectionKeyPath)"])
  }

  /// The fixed message of the log record of this warning.
  private var logMessage: Logger.Message {
    switch self {
    case .unknownSection:
      "The configuration has an unknown section. The loader ignored the section."
    case .unknownToolSection:
      "The configuration has an unknown tool section. The loader ignored the section."
    case .cannotDisable:
      "The configuration turns off a tool that is always on. The tool stays on."
    case .unresolvedSecret:
      "The secret store has no item for a secret reference of the configuration. The key is not set."
    case .unreadableSecret:
      "The secret store could not read the item for a secret reference of the configuration. The key is not set."
    case .otherItemSecret:
      "A secret reference of the configuration names the Keychain item of another key. The key is not set."
    case .sharedSecret:
      "Two keys of the configuration name one Keychain item. Neither key is set."
    case .duplicateServerName:
      "Two MCP servers of the configuration have one name. A server of that name with a secret is not connected."
    case .projectServerChanged:
      "A project MCP server has the name of a user server and another address. It is not connected."
    case .projectUserItem:
      "A project MCP server names a Keychain item of the user configuration. It is not connected."
    case .secretAddressChanged:
      "The address of an entry with a secret is not the address that a person recorded. The entry gets no secret."
    case .retiredKey, .retiredSection:
      "The configuration has a key that is no longer used. The loader ignored the key."
    case .replacedKey:
      "A layer of the configuration has a key and its old name. The loader ignored the old name."
    case .unknownProfile:
      "The configuration selects a profile that no layer has. The agent uses the fallback profile."
    case .noProfile:
      "No layer has the selected profile or the fallback profile. The profile is not available."
    case .noDefaultProfile:
      "The marketplaces state no default profile, and no layer has the selected profile. The profile is not available."
    case .unknownEffort:
      "The reasoning effort of a profile is not a level of the model. The session uses the default level."
    }
  }

  /// The key path of the section that this warning is about: the section
  /// name, `tools.<name>` for a tool section, or the key path of a secret.
  var sectionKeyPath: String {
    switch self {
    case .unknownSection(let name):
      name
    case .unknownToolSection(let name), .cannotDisable(let name):
      ToolsConfiguration.dottedSection(name)
    case .unresolvedSecret(let keyPath, _), .unreadableSecret(let keyPath, _),
      .otherItemSecret(let keyPath, _, _), .sharedSecret(let keyPath, _),
      .projectUserItem(let keyPath, _), .replacedKey(let keyPath, _, _),
      .secretAddressChanged(let keyPath, _, _, _):
      keyPath
    case .retiredKey(let section, let key):
      section + LoadedConfiguration.keyPathSeparator + key
    case .retiredSection(let name):
      name
    case .projectServerChanged(let name), .duplicateServerName(let name):
      MCPServerConfiguration.keyPath(ofServer: name)
    case .unknownProfile, .noProfile, .noDefaultProfile:
      AgentConfiguration.CodingKeys.profile.stringValue
    case .unknownEffort(let profile, _, _, _):
      [
        ProfilesConfiguration.sectionKey, profile, ProfileSettings.CodingKeys.effort.stringValue,
      ].joined(separator: LoadedConfiguration.keyPathSeparator)
    }
  }
}

/// What one load gives: the decoded configuration, the warnings the loader
/// logged on the way, and the layer that set each key.
public struct LoadedConfiguration: Equatable, Sendable {
  /// The separator of a dotted key path, such as `recording.level`.
  public static let keyPathSeparator = "."

  /// The merged and decoded configuration.
  public let configuration: AgentConfiguration

  /// Each warning the load logged, in document order.
  public let warnings: [ConfigurationWarning]

  /// The layer that set each key a layer set, by dotted key path such as
  /// `recording.level` (cli-plan.md §5.11). A section key names the
  /// layer that introduced the section. A key with no entry was set by
  /// no layer: its value is the builtin default. `DotfolderStack.Source`
  /// has no builtin case, so a report maps the absent entry to
  /// `ConfigurationLayerName.builtin`.
  public let sources: [String: DotfolderStack.Source]
}

/// Loads `config.yaml` through the configuration stack.
/// Layer 1 is the builtin file `builtin.config.yaml`, a resource of
/// this library. Over it is the configuration stack of ``SettingsFolders``:
/// the user layer under the project layer `<cwd>/.<name>/`. The user layer
/// comes from the ``AgentHome`` of the host: the synced root of a custom
/// home, or `$XDG_CONFIG_HOME/<name>/` of the XDG home of the CLI. Both
/// dotfolder layers render untrusted.
/// Layer 1 is not a template and sets no source, thus a key that only
/// layer 1 sets reports the builtin layer.
///
/// The project layer resolves per session, so one loader serves one
/// working directory. Two loaders with two working directories see two
/// project layers.
public struct ConfigurationLoader: Sendable {
  /// The file each layer contributes.
  public static let configFileName = "config.yaml"

  /// The dotfolder name the stack is rooted at.
  public let name: DotfolderName

  /// The settings folders the stack comes from. The doctor reads the
  /// skills and agents stacks of the same folders.
  public let settingsFolders: SettingsFolders

  /// The stack the loader resolves `config.yaml` against: the
  /// ``SettingsFolders/Kind/configuration`` stack of ``settingsFolders``.
  public let stack: DotfolderStack

  /// The store that gives the value of each secret reference
  /// `keychain:<name>` of the configuration (ACPA-18, D101). Each
  /// ``load()`` resolves the references through it after the decode.
  public let secretStore: any SecretStore

  /// The working directory of the stack: the project layer of the
  /// configuration and of the profile files.
  public let workingDirectory: URL

  /// The record of the addresses of the secrets of the home of
  /// ``settingsFolders`` (card ^m9df7c5). Each load resolves a `keychain:`
  /// reference only for an entry whose address now is in the record. The
  /// first load of a home with no record file makes the first record
  /// (``SecretAddressFirstUse``).
  public var secretAddressBook: SecretAddressBook {
    SecretAddressBook(home: settingsFolders.home)
  }

  /// The profile files of the layers of ``settingsFolders``, with the
  /// merged marketplace list of the working directory of each read. A load
  /// reads the file of the selected profile from the layers of its own
  /// decoded list (``profileLayers(of:)``).
  public var profileLayers: ProfileLayers {
    ProfileLayers(settingsFolders: settingsFolders)
  }

  /// The profile files of the layers of ``settingsFolders``, with the
  /// marketplace list of a decoded configuration as the marketplace layer.
  ///
  /// - Parameter configuration: The decoded configuration.
  /// - Returns: The layers.
  func profileLayers(of configuration: AgentConfiguration) -> ProfileLayers {
    ProfileLayers(
      settingsFolders: settingsFolders,
      marketplaceSources: configuration.tools.marketplaces)
  }

  /// Gives the tree of layer 1, under the dotfolder stack.
  private let builtinLayer: @Sendable () throws -> YAMLValue

  /// The name of the profile that a load uses when no layer sets
  /// `profile`, and when the `profile` name names no profile of a layer:
  /// the choice of ``SettingsProfileMarketplaces/fallbackName(among:using:from:)``.
  /// The host makes the choice one time, before the load, because the read
  /// of a fit is async and a load is not. `nil` when the marketplaces state
  /// no default profile: a load where no layer has the selected profile then
  /// gives ``ConfigurationWarning/noDefaultProfile(name:)``.
  public let fallbackProfileName: String?

  /// Builds the configuration stack of `settingsFolders` for one working
  /// directory, over the builtin configuration file.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host. Their
  ///     ``SettingsFolders/name`` is the dotfolder name of the loader.
  ///   - workingDirectory: The session working directory; the project
  ///     layer roots at `<workingDirectory>/.<name>/`.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference, or `nil` (the default) for the login Keychain under
  ///     the service `name` (``KeychainSecretStore/loginKeychain(for:)``).
  ///     A test gives an ``InMemorySecretStore``.
  ///   - fallbackProfileName: The profile of a load where no layer sets
  ///     `profile`, or where the name is unknown (``fallbackProfileName``).
  ///     The default is `nil`, no fallback profile: a command that only
  ///     reads the stack makes no choice.
  public init(
    settingsFolders: SettingsFolders,
    workingDirectory: URL,
    secretStore: (any SecretStore)? = nil,
    fallbackProfileName: String? = nil
  ) {
    self.init(
      settingsFolders: settingsFolders, workingDirectory: workingDirectory,
      secretStore: secretStore, builtinLayer: BuiltinConfigurationFile.root,
      fallbackProfileName: fallbackProfileName)
  }

  /// Builds the stack for `name`, over the builtin configuration file.
  ///
  /// The user layer root of the configuration stack comes from `home`
  /// (``SettingsFolders``).
  ///
  /// - Parameters:
  ///   - name: The validated dotfolder name.
  ///   - workingDirectory: The session working directory; the project
  ///     layer roots at `<workingDirectory>/.<name>/`.
  ///   - home: The home of the host, which gives the user layer. Tests give
  ///     a custom home in throwaway folders, so they never touch the real
  ///     home directory.
  ///   - environment: The environment the defaults layer is read from.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference, or `nil` (the default) for the login Keychain under
  ///     the service `name` (``KeychainSecretStore/loginKeychain(for:)``).
  ///     A test gives an ``InMemorySecretStore``.
  ///   - fallbackProfileName: The profile of a load where no layer sets
  ///     `profile`, or where the name is unknown (``fallbackProfileName``).
  ///     The default is `nil`, no fallback profile: a command that only
  ///     reads the stack makes no choice.
  public init(
    name: DotfolderName,
    workingDirectory: URL,
    home: AgentHome,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    secretStore: (any SecretStore)? = nil,
    fallbackProfileName: String? = nil
  ) {
    self.init(
      settingsFolders: SettingsFolders(name: name, home: home, environment: environment),
      workingDirectory: workingDirectory, secretStore: secretStore,
      builtinLayer: BuiltinConfigurationFile.root, fallbackProfileName: fallbackProfileName)
  }

  /// Builds the stack for `name`, over the layer 1 tree that
  /// `builtinLayer` gives.
  ///
  /// - Parameters:
  ///   - name: The validated dotfolder name.
  ///   - workingDirectory: The session working directory.
  ///   - home: The home of the host, which gives the user layer.
  ///   - environment: The environment the defaults layer is read from.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference, or `nil` for the login Keychain under the service
  ///     `name`.
  ///   - builtinLayer: Gives the tree of layer 1. Each load calls it.
  init(
    name: DotfolderName,
    workingDirectory: URL,
    home: AgentHome,
    environment: [String: String],
    secretStore: (any SecretStore)? = nil,
    builtinLayer: @escaping @Sendable () throws -> YAMLValue
  ) {
    self.init(
      settingsFolders: SettingsFolders(name: name, home: home, environment: environment),
      workingDirectory: workingDirectory, secretStore: secretStore,
      builtinLayer: builtinLayer, fallbackProfileName: nil)
  }

  /// Builds the configuration stack of `settingsFolders`, over the layer 1
  /// tree that `builtinLayer` gives.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the host.
  ///   - workingDirectory: The session working directory.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference, or `nil` for the login Keychain under the service
  ///     `name`.
  ///   - builtinLayer: Gives the tree of layer 1. Each load calls it.
  ///   - fallbackProfileName: The profile of a load where no layer sets
  ///     `profile`, or where the name is unknown (``fallbackProfileName``).
  init(
    settingsFolders: SettingsFolders,
    workingDirectory: URL,
    secretStore: (any SecretStore)?,
    builtinLayer: @escaping @Sendable () throws -> YAMLValue,
    fallbackProfileName: String?
  ) {
    self.name = settingsFolders.name
    self.settingsFolders = settingsFolders
    self.stack = settingsFolders.stack(for: .configuration, workingDirectory: workingDirectory)
    self.workingDirectory = workingDirectory
    self.secretStore = secretStore ?? KeychainSecretStore.loginKeychain(for: settingsFolders.name)
    self.builtinLayer = builtinLayer
    self.fallbackProfileName = fallbackProfileName
  }

  /// The configuration a load gives when no layer holds a file:
  /// `AgentConfiguration()` with the profile ``fallbackProfileName`` and
  /// each default that the dotfolder name gives. The files tools exclude
  /// the dotfolder `.<name>/`, which holds the transcripts of the agent
  /// (``FilesToolOptions/exclude``).
  ///
  /// `config init` writes this configuration, thus the file it writes
  /// loads back to the same value.
  public var builtinConfiguration: AgentConfiguration {
    var configuration = AgentConfiguration()
    configuration.profile = ProfileConfiguration(name: fallbackProfileName)
    return resolvingDotfolderDefaults(of: configuration)
  }

  /// The location of the builtin configuration file
  /// `builtin.config.yaml`, layer 1 of the stack, in the resource bundle
  /// of this library. `config path` shows it in the builtin row.
  ///
  /// - Returns: The file URL.
  /// - Throws: ``BuiltinConfigurationFileError/missing(fileName:)`` when
  ///   the bundle has no such file.
  public static func builtinConfigurationFileURL() throws -> URL {
    try BuiltinConfigurationFile.url()
  }

  /// Loads, merges, checks and decodes `config.yaml`.
  ///
  /// The merged dotfolder tree goes over layer 1, the builtin file. With
  /// no file in any dotfolder layer the result is
  /// ``builtinConfiguration``. Each value that no layer sets and that the
  /// dotfolder name gives, such as the default of `tools.files.exclude`,
  /// is put in after the decode. An unknown top-level section is logged
  /// and returned as a warning. An unknown key inside a known section is
  /// an error. A `profile` that no layer has is logged and returned as a
  /// warning, and the load uses the fallback profile
  /// (``fallbackProfileName``). A load where no layer sets `profile` uses
  /// the fallback profile too. Each secret reference
  /// `keychain:<name>` then gets its value
  /// from ``secretStore``; a reference with no value is left out, and it
  /// is logged and returned as a warning.
  ///
  /// - Returns: The decoded configuration and the warnings.
  /// - Throws: `ConfigurationError` for a schema failure;
  ///   `LayeredYAMLDocumentError` for a layer that cannot be read,
  ///   rendered or parsed; ``BuiltinConfigurationFileError`` or
  ///   `YAMLValueParsingError` for a builtin file that cannot be read or
  ///   parsed; `YAMLValueDecodingError` for a value that does not decode,
  ///   such as a `theme` that is not a theme; ``ProfileFileError`` for a
  ///   selected profile file that does not decode.
  public func load() throws -> LoadedConfiguration {
    try loadedConfiguration(from: mergedSettings(of: stack))
  }

  /// The merged `tools.marketplaces` list of the stack: the
  /// marketplaces whose `profiles` folders are the marketplace layer of the
  /// profiles (``SettingsProfileMarketplaces``).
  ///
  /// The read decodes the merged tree and resolves no profile and no
  /// secret, thus a read of the profile layers can call it with no loop.
  ///
  /// - Returns: The list.
  /// - Throws: What ``load()`` throws for a layer that cannot be read, and
  ///   the decode error of a configuration that does not decode.
  public func marketplaceSources() throws -> [MarketplaceSource] {
    try marketplaceList().sources
  }

  /// The marketplace list that the host ships: the list of the builtin
  /// file and the defaults layer, with no user layer and no project layer.
  /// Its first marketplace is the default marketplace of the host, the one
  /// marketplace whose `defaultProfiles` list gives the default profiles
  /// (D203).
  ///
  /// - Returns: The list.
  /// - Throws: What ``marketplaceSources()`` throws.
  func shippedMarketplaceSources() throws -> [MarketplaceSource] {
    let shipped = DotfolderStack(layers: stack.layers.filter { $0.source == .defaults })
    let settings = try mergedSettings(of: shipped)
    return try Self.configuration(from: layeredRoot(over: settings.root)).tools.marketplaces
  }

  /// The list of ``marketplaceSources()``, and the layer that holds it.
  ///
  /// - Returns: The list, `true` when the project layer sets it, and the
  ///   time limit of a fetch of the merged tree.
  /// - Throws: What ``marketplaceSources()`` throws.
  func marketplaceList() throws -> (
    sources: [MarketplaceSource], isOfProject: Bool, fetchTimeout: Duration
  ) {
    let settings = try mergedSettings(of: stack)
    let tools = try Self.configuration(from: layeredRoot(over: settings.root)).tools
    return (
      tools.marketplaces,
      settings.source(of: MarketplacesSettingKey.keyPath) == .project,
      tools.marketplaceFetchTimeout
    )
  }

  /// Reads, renders and merges `config.yaml` over the layers of `layers`: the one read path of
  /// ``load()`` and ``loadUserCluster()``.
  ///
  /// - Parameter layers: The layers to read, which also give the partials of the templates.
  /// - Returns: The merged tree of the layers, and the layer that set each key.
  /// - Throws: `LayeredYAMLDocumentError` for a layer that cannot be read, rendered or parsed.
  private func mergedSettings(of layers: DotfolderStack) throws -> MergedSettings {
    let engine = TemplateEngine(partials: layers)
    return MergedSettings(
      levels: try layers.layers.map { layer in
        (source: layer.source, root: try Self.root(of: layer, engine: engine))
      })
  }

  /// Reads and renders the `config.yaml` of one layer.
  ///
  /// - Parameters:
  ///   - layer: The layer.
  ///   - engine: The engine that renders the templates of the file.
  /// - Returns: The tree of the file, or `.null` when the layer has no file.
  /// - Throws: `LayeredYAMLDocumentError` for a file that cannot be read, rendered or parsed.
  static func root(of layer: DotfolderStack.Layer, engine: TemplateEngine) throws -> YAMLValue {
    try LayeredYAMLDocument.load(
      configFileName, from: DotfolderStack(layers: [layer]), engine: engine,
      context: TemplateContext()
    ).root
  }

  /// Loads the `cluster:` section of the user level: the builtin file, the
  /// defaults layer and the user layer, with no project layer
  /// (``ClusterConfiguration``). Each login secret gets the value of its
  /// `keychain:<name>` reference from ``secretStore``.
  ///
  /// There is one Router for each process, and the host builds it before
  /// ``load()``, thus the section of the session level of a folder does not
  /// reach the Router. ``load()`` still checks and decodes the section of
  /// each layer, and gives the same warnings.
  ///
  /// A section that the rules of the secrets refuse never fails the read,
  /// thus it never stops the launch (card ^m9df7c5): the read gives the
  /// default section (the cluster off) for this start, and the warnings
  /// (``userClusterRefusals(of:in:recorded:)``).
  ///
  /// - Returns: The section and the warnings of the read; the default
  ///   section (the cluster off) when no layer sets it, when it is null, as
  ///   ``load()`` reads a null section, or when the read refuses it.
  /// - Throws: ``ConfigurationError/unknownKey(section:key:)`` for a key
  ///   that the section does not have; `YAMLValueDecodingError` for a value
  ///   that does not decode, such as a `policy` that is not a policy, or a
  ///   login that the rules of the section refuse;
  ///   ``ConfigurationError/unresolvedSecret(keyPath:reference:)`` for a
  ///   login secret whose reference has no value in ``secretStore``; the
  ///   error of the store for a reference it cannot read; what ``load()``
  ///   throws for a layer that cannot be read.
  public func loadUserCluster() throws -> LoadedCluster {
    let userStack = DotfolderStack(layers: stack.layers.filter { $0.source != .project })
    let settings = try mergedSettings(of: userStack)
    let sectionKey = ClusterConfiguration.sectionKey
    guard let body = try layeredRoot(over: settings.root).value(at: [sectionKey]), body != .null
    else {
      return LoadedCluster(section: ClusterConfiguration())
    }
    try ConfigurationError.checkKeys(
      of: body, against: ClusterConfiguration.knownKeys, section: sectionKey)
    let section = try body.decoded(as: ClusterConfiguration.self)
    let warnings = Self.userClusterRefusals(
      of: section, in: settings,
      recorded: secretAddressBook.recordedEntries(
        firstUse: SecretAddressEntries.entries(in: settings, project: nil)))
    guard warnings.isEmpty else {
      Self.log(warnings)
      return LoadedCluster(section: ClusterConfiguration(), warnings: warnings)
    }
    return LoadedCluster(section: try section.resolvingSecrets(through: secretStore))
  }

  /// The warnings of the `cluster:` section of the user level that turn the
  /// cluster off for a start: the one rule of ``loadUserCluster()`` and
  /// ``load()``.
  ///
  /// - The section has a `keychain:` reference, and its address now (its
  ///   hosts, its user and its key file) is not in the record of the
  ///   addresses of the secrets (``SecretAddressBook``, card ^m9df7c5):
  ///   ``ConfigurationWarning/secretAddressChanged(keyPath:kind:name:address:)``.
  /// - A login secret names a free item that is not in the record for its
  ///   key (``SecretAddressEntry/Kind/clusterItem``): a file edit or a model
  ///   put another item in the key. The warning has the key path of the key.
  /// - A login secret names the own item of another key, or an item that
  ///   another key of the user level names too (card ^42v3rrv)
  ///   (``ClusterConfiguration/secretRefusals(sharedNames:)``).
  ///
  /// - Parameters:
  ///   - section: The decoded section of the user level.
  ///   - settings: The merged levels of the read.
  ///   - recorded: The recorded entries, or `nil` when the record cannot be
  ///     read: then each entry is refused.
  /// - Returns: The warnings, or none for a section that the read resolves.
  static func userClusterRefusals(
    of section: ClusterConfiguration, in settings: MergedSettings,
    recorded: Set<SecretAddressEntry>?
  ) -> [ConfigurationWarning] {
    SecretAddressEntries.clusterEntries(in: settings)
      .filter { recorded?.contains($0) != true }
      .map(\.changedWarning)
      + section.secretRefusals(
        sharedNames: SettingsSecretKeys.sharedReferenceNames(
          in: SecretAddressEntries.userLevels(of: settings).root))
  }

  /// Checks, decodes and resolves a merged dotfolder tree: the steps of
  /// ``load()`` after the read of the stack.
  ///
  /// ``load()`` gives the tree that it reads from the stack.
  /// ``SettingsStore`` gives the tree that it merges from its levels in
  /// memory, thus the two run the same steps after the merge.
  ///
  /// - Parameter settings: The merged tree of the dotfolder layers, the layer
  ///   that set each key, and the warnings of the merge.
  /// - Returns: The decoded configuration, the warnings, and the layer that set
  ///   each key.
  /// - Throws: What ``load()`` throws after the read of the stack.
  func loadedConfiguration(from settings: MergedSettings) throws -> LoadedConfiguration {
    let root = try layeredRoot(over: settings.root)
    var warnings = try settings.warnings + Self.schemaWarnings(in: root)
    let profiled = try resolvingProfile(
      of: Self.configuration(from: root), in: root, warnings: &warnings)
    let entries = SecretAddressEntries.entries(in: settings, project: workingDirectory)
    let recorded = secretAddressBook.recordedEntries(firstUse: entries)
    let decoded = resolvingSecrets(
      of: profiled,
      secretGuard: SecretReferenceGuard(
        settings: settings, unrecorded: entries.filter { recorded?.contains($0) != true }),
      warnings: &warnings)
    if let cluster = SecretAddressEntries.userCluster(in: settings) {
      warnings += Self.userClusterRefusals(of: cluster, in: settings, recorded: recorded)
    }
    Self.log(warnings)
    return LoadedConfiguration(
      configuration: resolvingDotfolderDefaults(of: decoded),
      warnings: warnings,
      sources: settings.dottedSources)
  }

  /// Checks that a merged dotfolder tree passes the schema and decodes, and
  /// that its profile reads, as ``load()`` checks it. The check writes no
  /// log record and reads no secret, because a secret reference stays a
  /// reference in the tree.
  ///
  /// ``SettingsStore`` calls it before it writes a change to a file.
  ///
  /// - Parameters:
  ///   - dotfolderRoot: The merged tree of the dotfolder layers.
  ///   - requiresKnownProfile: `true` for a write that selects the
  ///     profile: then a `profile` that no layer has is an error. With
  ///     `false`, such a name passes, as it does at a load, which uses
  ///     the fallback profile.
  /// - Throws: `ConfigurationError` for a schema failure,
  ///   `YAMLValueDecodingError` for a value that does not decode,
  ///   ``ProfileStoreError/unknownProfile(name:available:)`` for a
  ///   `profile` that no layer has when `requiresKnownProfile` is `true`,
  ///   or ``ProfileFileError`` for a profile file that does not decode.
  func check(dotfolderRoot: YAMLValue, requiresKnownProfile: Bool) throws {
    let root = try layeredRoot(over: dotfolderRoot)
    _ = try Self.schemaWarnings(in: root)
    let configuration = try Self.configuration(from: root)
    if requiresKnownProfile, let name = configuration.profile.name {
      _ = try profileLayers(of: configuration).read(name, cwd: workingDirectory)
    } else {
      var warnings: [ConfigurationWarning] = []
      _ = try resolvingProfile(of: configuration, in: root, warnings: &warnings)
    }
  }

  /// `configuration` with the profile file of its profile name, read from
  /// the layers of the working directory of this loader. When no layer of
  /// the configuration gives a profile name, the name is
  /// ``fallbackProfileName``. A layer that sets `profile` to the old map
  /// form with no `preset`, or to `null`, gives no name
  /// (``ProfileConfiguration/name(of:)``). When no layer of the profiles has the name,
  /// the profile is the profile of ``fallbackProfileName``, a warning names
  /// the value and every available name, and the name of the configuration
  /// does not change. When no layer has the fallback profile either, a
  /// ``ConfigurationWarning/noProfile(name:fallback:)`` warning names both.
  /// When there is no fallback profile, a
  /// ``ConfigurationWarning/noDefaultProfile(name:)`` warning names the
  /// value. In these two cases the profile is not available
  /// (``ProfileConfiguration/isUnavailable``).
  ///
  /// - Parameters:
  ///   - configuration: The decoded configuration.
  ///   - root: The merged tree that `configuration` decodes from. It tells
  ///     if a layer gives a profile name.
  ///   - warnings: The warnings of the load. This adds one
  ///     ``ConfigurationWarning/unknownProfile(name:available:fallback:)``
  ///     when no layer has the name, one
  ///     ``ConfigurationWarning/noProfile(name:fallback:)`` when no layer
  ///     has the fallback profile either, or one
  ///     ``ConfigurationWarning/noDefaultProfile(name:)`` when there is no
  ///     fallback profile.
  /// - Returns: The configuration with its profile resolved.
  /// - Throws: ``ProfileFileError`` when the file of the profile does not
  ///   decode.
  private func resolvingProfile(
    of configuration: AgentConfiguration, in root: YAMLValue,
    warnings: inout [ConfigurationWarning]
  ) throws -> AgentConfiguration {
    var resolved = configuration
    if root.value(at: ProfileConfiguration.keyPath).flatMap(ProfileConfiguration.name(of:)) == nil {
      resolved.profile.name = fallbackProfileName
    }
    let layers = profileLayers(of: configuration)
    let available = layers.names(cwd: workingDirectory)
    if let name = resolved.profile.name, available.contains(name) {
      resolved.profile.resolved = try layers.read(name, cwd: workingDirectory)
      return resolved
    }
    guard let fallbackProfileName else {
      warnings.append(.noDefaultProfile(name: resolved.profile.name))
      return resolved
    }
    let name = resolved.profile.name ?? fallbackProfileName
    guard available.contains(fallbackProfileName) else {
      warnings.append(.noProfile(name: name, fallback: fallbackProfileName))
      return resolved
    }
    warnings.append(
      .unknownProfile(name: name, available: available, fallback: fallbackProfileName))
    resolved.profile.resolved = try layers.read(fallbackProfileName, cwd: workingDirectory)
    return resolved
  }

  /// Writes one log record for each warning, in the order of `warnings`.
  ///
  /// - Parameter warnings: The warnings to log.
  private static func log(_ warnings: [ConfigurationWarning]) {
    for warning in warnings {
      warning.log()
    }
  }

  /// `configuration` with the value of each secret reference from
  /// ``secretStore``. The secrets of the schema are the web API keys, and
  /// the `env` and `headers` values of each `mcp` server. A web section
  /// that is off by the scalar `web: false` holds no key, and the scalar
  /// `mcp: false` holds no server. The web warnings come first, then the
  /// mcp warnings.
  ///
  /// - Parameters:
  ///   - configuration: The decoded configuration.
  ///   - secretGuard: The rules of the references that span more than one
  ///     key (card ^42v3rrv).
  ///   - warnings: The warnings of the load. This adds one
  ///     ``ConfigurationWarning/unresolvedSecret(keyPath:reference:)`` for
  ///     each reference with no item, and one
  ///     ``ConfigurationWarning/unreadableSecret(keyPath:reference:)`` for
  ///     each reference whose lookup threw.
  /// - Returns: The configuration with each reference resolved, and each
  ///   reference with no value left out.
  private func resolvingSecrets(
    of configuration: AgentConfiguration, secretGuard: SecretReferenceGuard,
    warnings: inout [ConfigurationWarning]
  ) -> AgentConfiguration {
    var resolved = configuration
    if case .enabled(let options) = configuration.tools.web {
      resolved.tools.web = .enabled(
        options.resolvingSecrets(
          through: secretStore, secretGuard: secretGuard, warnings: &warnings))
    }
    resolved.tools.mcp = configuration.tools.mcp.resolvingSecrets(
      through: secretStore, secretGuard: secretGuard, warnings: &warnings)
    return resolved
  }

  /// The tree of layer 1 with the merged dotfolder tree over it.
  ///
  /// - Parameter dotfolderRoot: The merged tree of the dotfolder layers.
  /// - Returns: The tree of layer 1 alone when no dotfolder layer holds a
  ///   file, and the merged tree of all the layers otherwise.
  /// - Throws: What the layer 1 source throws.
  func layeredRoot(over dotfolderRoot: YAMLValue) throws -> YAMLValue {
    let builtinRoot = try builtinLayer()
    guard dotfolderRoot != .null else {
      return builtinRoot
    }
    return builtinRoot.layered(under: dotfolderRoot)
  }

  /// `configuration` with each default that the dotfolder name of this
  /// loader gives put in where no layer set a value.
  ///
  /// - Parameter configuration: The decoded configuration.
  /// - Returns: The configuration in effect.
  private func resolvingDotfolderDefaults(of configuration: AgentConfiguration)
    -> AgentConfiguration
  {
    var resolved = configuration
    resolved.tools = configuration.tools.resolvingDotfolderDefaults(name)
    return resolved
  }

  /// The layer that set each key of a merged tree, by dotted key path —
  /// the per-key provenance of the merge, copied out as a map.
  ///
  /// - Parameters:
  ///   - root: The merged tree.
  ///   - sourceOf: Gives the layer that set a key path of `root`, or `nil`
  ///     when no layer set it.
  /// - Returns: One entry per key path that has a source. A key that holds
  ///   the separator itself is not told apart from a nested path; the
  ///   first entry wins.
  static func sources(
    in root: YAMLValue, sourceOf: ([String]) -> DotfolderStack.Source?
  ) -> [String: DotfolderStack.Source] {
    let entries = keyPaths(in: root, under: []).compactMap { keyPath in
      sourceOf(keyPath).map {
        (keyPath.joined(separator: LoadedConfiguration.keyPathSeparator), $0)
      }
    }
    return Dictionary(entries, uniquingKeysWith: { first, _ in first })
  }

  /// Every key path of a mapping tree, depth first: each key of `value`
  /// under `parent`, then each key of its mapping children. A scalar or
  /// a list holds no key.
  ///
  /// - Parameters:
  ///   - value: The tree to walk.
  ///   - parent: The key path of `value` itself; empty at the root.
  /// - Returns: The key paths, each as its components.
  private static func keyPaths(in value: YAMLValue, under parent: [String]) -> [[String]] {
    guard case .dictionary(let children) = value else {
      return []
    }
    return children.flatMap { key, child in
      let keyPath = parent + [key]
      return [keyPath] + keyPaths(in: child, under: keyPath)
    }
  }

  /// The decoded merged tree, or the in-code defaults when the tree is
  /// empty.
  private static func configuration(from root: YAMLValue) throws -> AgentConfiguration {
    guard root != .null else {
      return AgentConfiguration()
    }
    return try root.decoded(as: AgentConfiguration.self)
  }

  /// The warnings a walk of the merged tree against
  /// `AgentConfiguration.sectionSchemas` gives.
  ///
  /// - Returns: The warnings in key order: one per unknown top-level
  ///   section, and one per unknown tool key under `tools:`.
  /// - Throws: `ConfigurationError.documentNotAMapping` when the root is
  ///   a scalar or a list; `ConfigurationError.unknownKey` for a key a
  ///   checked section or a known tool body does not decode.
  private static func schemaWarnings(in root: YAMLValue) throws -> [ConfigurationWarning] {
    switch root {
    case .null:
      return []
    case .dictionary(let sections):
      return try sections.sorted { $0.key < $1.key }.flatMap { section in
        try schemaWarnings(forSection: section.key, body: section.value)
      }
    case .string, .int, .double, .bool, .array:
      throw ConfigurationError.documentNotAMapping
    }
  }

  /// Checks the body of each name of a section of named entries, such as
  /// `profiles:`. A name can be any key. Each key in the body of a name
  /// must be a known key.
  ///
  /// - Parameters:
  ///   - body: The body of the section.
  ///   - knownKeys: The keys that the body of each name decodes.
  ///   - section: The YAML spelling of the section.
  /// - Throws: `ConfigurationError.unknownKey` for the first key, in the
  ///   order of the names and then of the keys, that a body does not
  ///   decode. The section of the error is the dotted path of the name,
  ///   such as `profiles.large`.
  private static func checkNamedEntryKeys(
    of body: YAMLValue, against knownKeys: Set<String>, section: String
  ) throws {
    guard case .dictionary(let entries) = body else {
      return
    }
    for entry in entries.sorted(by: { $0.key < $1.key }) {
      try ConfigurationError.checkKeys(
        of: entry.value, against: knownKeys, section: "\(section).\(entry.key)")
    }
  }

  /// The warnings one top-level section gives, after its keys pass.
  ///
  /// - Returns: The unknown-section warning when no schema section has
  ///   this name; the tool-roster warnings for `tools:`; nothing when the
  ///   section is known and its keys pass.
  /// - Throws: `ConfigurationError.unknownKey` for the first key, in key
  ///   order, that a checked section or a known tool body does not
  ///   decode.
  private static func schemaWarnings(forSection name: String, body: YAMLValue) throws
    -> [ConfigurationWarning]
  {
    guard let schema = AgentConfiguration.sectionSchemas[name] else {
      return [.unknownSection(name: name)]
    }
    switch schema {
    case .checked(let knownKeys):
      try ConfigurationError.checkKeys(of: body, against: knownKeys, section: name)
      return []
    case .checkedWithRetired(let knownKeys, let retiredKeys):
      try ConfigurationError.checkKeys(
        of: body, against: knownKeys.union(retiredKeys), section: name)
      guard case .dictionary(let keys) = body else {
        return []
      }
      return keys.keys.filter(retiredKeys.contains).sorted().map {
        .retiredKey(section: name, key: $0)
      }
    case .toolRoster:
      return try ToolsConfiguration.schemaWarnings(inBody: body)
    case .namedEntries(let knownKeys):
      try checkNamedEntryKeys(of: body, against: knownKeys, section: name)
      return []
    case .scalar:
      return []
    case .retired:
      switch body {
      case .null:
        return []
      case .dictionary(let keys):
        return keys.keys.sorted().map { .retiredKey(section: name, key: $0) }
      case .string, .int, .double, .bool, .array:
        return [.retiredSection(name: name)]
      }
    }
  }
}
