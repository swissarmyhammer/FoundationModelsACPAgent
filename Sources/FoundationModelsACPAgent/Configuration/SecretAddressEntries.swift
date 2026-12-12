import Foundation
import FoundationModelsExtras

/// The entries of the merged settings that hold a `keychain:` reference,
/// each with its address now (card ^m9df7c5).
///
/// The configuration load compares them with the record of the addresses
/// (``SecretAddressBook``), and a write of a person records them. Both read
/// the merged levels with one rule, so the two cannot differ:
///
/// - Each server of the merged `tools.mcp` list with at least one reference
///   in its `headers` or `env`. The scope is the level that set the list.
///   When two servers have one name and one of them has a reference, each
///   server of that name is given, so that the key path occurs two times
///   and no record takes it (``Swift/Array/withUniqueKeyPaths``).
/// - Each key of the merged `tools.web.apiKeys` map that is a reference.
///   The scope is the level that set the key.
/// - The `cluster` section of the levels below the project level, when one
///   of its secrets is a reference. The agent reads the section at the user
///   level only, so its scope is always the user level.
/// - Each secret key of that `cluster` section whose reference names a free
///   item (D101) that no other key of those levels names: its item name
///   (``SecretAddressEntry/Kind/clusterItem``). The own item `cluster-<key>`
///   needs no record, and the rules of the items refuse another item.
enum SecretAddressEntries {
  /// The key path of the MCP server list.
  static let mcpKeyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue, ToolsConfiguration.CodingKeys.mcp.stringValue,
  ]

  /// The key path of the map of the web API keys.
  private static let webKeysKeyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue, ToolsConfiguration.CodingKeys.web.stringValue,
    WebToolOptions.CodingKeys.apiKeys.stringValue,
  ]

  /// The key path of the `cluster` section.
  private static let clusterKeyPath = [ClusterConfiguration.sectionKey]

  /// Each entry of the merged settings that holds a reference.
  ///
  /// - Parameters:
  ///   - settings: The merged levels.
  ///   - project: The working directory of the session level of the merge,
  ///     or `nil` for a merge with no session level.
  /// - Returns: The entries, the MCP servers first, then the web API keys,
  ///   then the cluster (``clusterEntries(in:)``).
  static func entries(in settings: MergedSettings, project: URL?) -> [SecretAddressEntry] {
    mcpEntries(in: settings, project: project) + webEntries(in: settings, project: project)
      + clusterEntries(in: settings)
  }

  /// The entries of the secret keys of the `cluster` section of the levels
  /// below the project level that name a free item: not an own item name,
  /// and not an item that another key of those levels names. Such an item
  /// is the address of its key. A shared item is refused by its own rule
  /// and gets no entry, so the first record never records it, and it stays
  /// refused when the other key goes.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The entries, in the order of their key paths.
  private static func clusterItemEntries(in settings: MergedSettings) -> [SecretAddressEntry] {
    let shared = SettingsSecretKeys.sharedReferenceNames(in: userLevels(of: settings).root)
    return clusterItems(in: settings)
      .filter { !SecretItemName.isOwnItemName($0.value) && !shared.contains($0.value) }
      .sorted { $0.key < $1.key }
      .map { keyPath, item in
        SecretAddressEntry(
          scope: .user, keyPath: keyPath, kind: .clusterItem, name: keyPath,
          address: SecretAddress(text: item, facts: [ConfiguredSecret.referencePrefix: item]))
      }
  }

  /// The item that each secret key of the `cluster` section of the levels
  /// below the project level names, also an own item and a shared item.
  ///
  /// The references come from the YAML values, not from the decoded
  /// section: a section that does not decode still names its items. Else a
  /// write that corrects another field of such a section would see each item
  /// as new, and a write of a person would record an item that a file edit
  /// named.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The item names by the dotted key path of the secret key.
  static func clusterItems(in settings: MergedSettings) -> [String: String] {
    let root = userLevels(of: settings).root
    let pairs = ClusterConfiguration.secretKeys.compactMap { key -> (String, String)? in
      let keyPath = clusterKeyPath + [key.stringValue]
      return root.value(at: keyPath).flatMap(SettingsSecretKeys.referenceName(of:)).map {
        (keyPath.joined(separator: LoadedConfiguration.keyPathSeparator), $0)
      }
    }
    return Dictionary(uniqueKeysWithValues: pairs)
  }

  /// The entries of the `cluster` section of the levels below the project
  /// level: the entry of the section, when it holds a reference, and then the
  /// entry of each free item of its secret keys.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The entries, or none.
  static func clusterEntries(in settings: MergedSettings) -> [SecretAddressEntry] {
    sectionEntries(in: settings) + clusterItemEntries(in: settings)
  }

  /// The entry of the `cluster` section of the levels below the project
  /// level, or none when the section holds no reference or does not decode.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The entry, or none.
  private static func sectionEntries(in settings: MergedSettings) -> [SecretAddressEntry] {
    guard let address = userCluster(in: settings)?.secretAddress else {
      return []
    }
    return [
      SecretAddressEntry(
        scope: .user, keyPath: ClusterConfiguration.sectionKey, kind: .cluster,
        name: ClusterConfiguration.sectionKey, address: address)
    ]
  }

  /// The levels below the project level: the agent reads the `cluster`
  /// section there only.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The merged levels with no project level.
  static func userLevels(of settings: MergedSettings) -> MergedSettings {
    MergedSettings(levels: settings.levels.filter { $0.source != .project })
  }

  /// The `cluster` section of the levels below the project level, or `nil`
  /// when no such level sets it or it does not decode.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The section, or `nil`.
  static func userCluster(in settings: MergedSettings) -> ClusterConfiguration? {
    userLevels(of: settings).root.value(at: clusterKeyPath).flatMap { body in
      try? body.decoded(as: ClusterConfiguration.self)
    }
  }

  /// The scope of a key that a level set.
  ///
  /// - Parameters:
  ///   - source: The level that set the key, or `nil` for no level.
  ///   - project: The working directory of the session level, or `nil`.
  /// - Returns: The project scope for the project level, else the user
  ///   scope.
  private static func scope(of source: DotfolderStack.Source?, project: URL?) -> SecretAddressScope
  {
    guard source == .project, let project else {
      return .user
    }
    return .project(of: project)
  }

  /// The entry of one MCP server, with its address now.
  ///
  /// - Parameters:
  ///   - server: The server.
  ///   - scope: The scope of the list of the server.
  /// - Returns: The entry.
  static func entry(of server: MCPServerConfiguration, scope: SecretAddressScope)
    -> SecretAddressEntry
  {
    SecretAddressEntry(
      scope: scope, keyPath: MCPServerConfiguration.keyPath(ofServer: server.name),
      kind: .mcpServer, name: server.name, address: server.secretAddress)
  }

  /// The entries of the MCP servers with a reference, and of each server
  /// that has the name of such a server.
  ///
  /// - Parameters:
  ///   - settings: The merged levels.
  ///   - project: The working directory of the session level, or `nil`.
  /// - Returns: The entries, in the order of the list.
  private static func mcpEntries(in settings: MergedSettings, project: URL?)
    -> [SecretAddressEntry]
  {
    let scope = scope(of: settings.source(of: mcpKeyPath), project: project)
    let servers = MCPToolSection.servers(in: settings.root)
    let namesWithReference = Set(servers.filter { !$0.secretReferences.isEmpty }.map(\.name))
    return servers.filter { namesWithReference.contains($0.name) }
      .map { entry(of: $0, scope: scope) }
  }

  /// The entries of the web API keys that are references.
  ///
  /// - Parameters:
  ///   - settings: The merged levels.
  ///   - project: The working directory of the session level, or `nil`.
  /// - Returns: The entries, in the order of the names.
  private static func webEntries(in settings: MergedSettings, project: URL?)
    -> [SecretAddressEntry]
  {
    guard case .dictionary(let keys)? = settings.root.value(at: webKeysKeyPath) else {
      return []
    }
    return keys.keys.sorted().compactMap { name in
      guard let value = keys[name], let reference = SettingsSecretKeys.referenceName(of: value)
      else {
        return nil
      }
      let keyPath = webKeysKeyPath + [name]
      return SecretAddressEntry(
        scope: scope(of: settings.source(of: keyPath), project: project),
        keyPath: keyPath.joined(separator: LoadedConfiguration.keyPathSeparator),
        kind: .webAPIKey, name: name,
        address: SecretAddress(
          text: name,
          facts: [
            WebToolOptions.CodingKeys.apiKeys.stringValue: name,
            ConfiguredSecret.referencePrefix: reference,
          ]))
    }
  }
}

extension [SecretAddressEntry] {
  /// The key paths that two or more of the entries have. All the entries
  /// must have one scope.
  var repeatedKeyPaths: Set<String> {
    map(\.keyPath).repeatedElements
  }

  /// The entries whose key path no other entry has: the only entries that a
  /// record takes. Two MCP servers with one name have one key path, and the
  /// record cannot tell them apart. All the entries must have one scope.
  var withUniqueKeyPaths: [SecretAddressEntry] {
    let repeated = repeatedKeyPaths
    return filter { !repeated.contains($0.keyPath) }
  }
}
