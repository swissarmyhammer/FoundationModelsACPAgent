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
/// - Each key of the merged `tools.web.apiKeys` map that is a reference.
///   The scope is the level that set the key.
/// - The `cluster` section of the levels below the project level, when one
///   of its secrets is a reference. The agent reads the section at the user
///   level only, so its scope is always the user level.
///
/// - Each secret key of that `cluster` section whose reference names a free
///   item (D101) that no other key of those levels names: its item name
///   (``SecretAddressEntry/Kind/clusterItem``). The own item `cluster-<key>`
///   needs no record, and the rules of the items refuse another item.
///
/// Only the entries of a bound kind are given
/// (``SecretAddressEntry/Kind/bound``): the hosts of the cluster are not
/// bound now.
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

  /// Each entry of the merged settings that holds a reference and whose
  /// kind is bound (``SecretAddressEntry/Kind/bound``).
  ///
  /// - Parameters:
  ///   - settings: The merged levels.
  ///   - project: The working directory of the session level of the merge,
  ///     or `nil` for a merge with no session level.
  /// - Returns: The entries, the MCP servers first, then the web API keys,
  ///   then the cluster.
  static func entries(in settings: MergedSettings, project: URL?) -> [SecretAddressEntry] {
    (mcpEntries(in: settings, project: project) + webEntries(in: settings, project: project)
      + clusterEntries(in: settings) + clusterItemEntries(in: settings)).filter(\.kind.isBound)
  }

  /// The entries of the secret keys of the `cluster` section of the levels
  /// below the project level that name a free item: not an own item name,
  /// and not an item that another key of those levels names. Such an item
  /// is the address of its key. A shared item is refused by its own rule
  /// and gets no entry, so the first record never records it, and it stays
  /// refused when the other key goes (review of 7ed85c9e, finding F3).
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The entries, in the order of the secret keys.
  private static func clusterItemEntries(in settings: MergedSettings) -> [SecretAddressEntry] {
    guard let section = userCluster(in: settings) else {
      return []
    }
    let shared = SettingsSecretKeys.sharedReferenceNames(in: userLevels(of: settings).root)
    return section.loginSecrets.compactMap { key, secret in
      guard let item = secret?.reference, !SecretItemName.isOwnItemName(item), !shared.contains(item)
      else {
        return nil
      }
      let keyPath = ClusterConfiguration.sectionKey + LoadedConfiguration.keyPathSeparator + key.stringValue
      return SecretAddressEntry(
        scope: .user, keyPath: keyPath, kind: .clusterItem, name: keyPath,
        address: SecretAddress(text: item, facts: [ConfiguredSecret.referencePrefix: item]))
    }
  }

  /// The entry of the `cluster` section of the levels below the project
  /// level, or none when the section holds no reference. ``entries(in:project:)``
  /// drops it while the cluster is not bound.
  ///
  /// - Parameter settings: The merged levels.
  /// - Returns: The entry, or none.
  private static func clusterEntries(in settings: MergedSettings) -> [SecretAddressEntry] {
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

  /// The entries of the MCP servers with a reference.
  ///
  /// - Parameters:
  ///   - settings: The merged levels.
  ///   - project: The working directory of the session level, or `nil`.
  /// - Returns: The entries, in the order of the list.
  private static func mcpEntries(in settings: MergedSettings, project: URL?)
    -> [SecretAddressEntry]
  {
    let scope = scope(of: settings.source(of: mcpKeyPath), project: project)
    return MCPToolSection.servers(in: settings.root)
      .filter { !$0.secretReferences.isEmpty }
      .map { server in
        SecretAddressEntry(
          scope: scope, keyPath: MCPServerConfiguration.keyPath(ofServer: server.name),
          kind: .mcpServer, name: server.name, address: server.secretAddress)
      }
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
