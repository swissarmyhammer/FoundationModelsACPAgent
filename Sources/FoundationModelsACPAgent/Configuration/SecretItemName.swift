import Foundation
import FoundationModelsMultitool

/// The name of the Keychain item that each secret key of the configuration
/// owns (card ^42v3rrv), and the rule of the names that a reference can
/// give.
///
/// A `keychain:<name>` reference can give a free name, such as
/// `tavily-api-key` (D101). It cannot give the own item name of another key
/// (``namesOtherItem(_:ownItem:)``): such a reference is refused at each
/// write of the settings store, and the configuration load does not resolve
/// it. Thus a key that a model or a file points at a new host can never send
/// the secret of another key to that host. The rule of an item that two keys
/// name is in ``SettingsSecretKeys/sharedReferenceNames(in:)``.
///
/// The own names are the names that the writers of the items already give:
///
/// - A header or an `env` value of an MCP server: the item of Multitool,
///   `mcp.<server>.header.<name>` or `mcp.<server>.env.<name>`
///   (`MCPSecretKey.keychainItemName(server:)`), which ``AgentMCPServerSecrets``
///   writes. A server whose name holds a `.` owns no item: its item name
///   could be the item name of another server (``mcpServerOwnItem(_:_:)``).
/// - A web API key: `web-<name>`, the name that the Tools view of the app
///   writes (the parts `web` and the key name, in lowercase, joined with `-`,
///   each other character changed to `-`).
/// - A login secret of the `cluster` section: `cluster-<key>` by the same
///   rule, for example `cluster-password`.
public enum SecretItemName {
  /// The separator between two parts of a web or cluster item name.
  private static let separator: Character = "-"

  /// The first part of the item of a web API key.
  private static let webPart = ToolsConfiguration.CodingKeys.web.stringValue

  /// The first part of each item of an MCP server, with its separator.
  private static let mcpPrefix = "mcp."

  /// The keys of the `cluster` section whose value is a
  /// ``ConfiguredSecret``.
  static let clusterSecretKeys = ClusterConfiguration.secretKeys

  /// The own item names of the web API keys and of the cluster secrets.
  private static let ownNamesOfFixedKeys = Set(
    WebAPIKeyName.allCases.map(webAPIKey) + clusterSecretKeys.map(cluster))

  /// The separator of the parts of the item of an MCP server. A server name
  /// that holds it owns no item.
  private static let mcpSeparator: Character = "."

  /// The first part of the item of a cluster secret.
  private static let clusterPart = ClusterConfiguration.sectionKey

  /// The item of one web API key: `web-<name>`.
  ///
  /// - Parameter name: The name of the key.
  /// - Returns: The item name.
  public static func webAPIKey(_ name: WebAPIKeyName) -> String {
    joined([webPart, name.rawValue])
  }

  /// The item of one header or env value of an MCP server: the item of
  /// Multitool, `mcp.<server>.header.<name>` or `mcp.<server>.env.<name>`.
  ///
  /// The app writes the secret of a server itself (D100 d: no secret value
  /// goes through the endpoint or the tool). It writes the value as the
  /// account of this name, in the Keychain service of the secret store that
  /// the agent reads: ``KeychainSecretStore/service``. The default store,
  /// ``KeychainSecretStore/loginKeychain(for:)``, uses the dotfolder name of
  /// the host as the service. Then the app sends only the reference,
  /// ``ConfiguredSecret/referencePrefix`` and this name, through the
  /// `mcpServers` or the `settings` endpoint, with the viewer of a device of
  /// the user. Only such a write of a person records the address of the
  /// server, so that the agent resolves the item. A write with no viewer
  /// (a model) records nothing, and the item does not resolve.
  ///
  /// A server whose name holds a `.` owns no item: the settings store
  /// refuses this name for it. The `mcpServers` endpoint refuses such a
  /// server name.
  ///
  /// - Parameters:
  ///   - server: The name of the server.
  ///   - key: The header or the env variable.
  /// - Returns: The item name.
  public static func mcpServer(_ server: String, _ key: MCPSecretKey) -> String {
    key.keychainItemName(server: server)
  }

  /// The own item of one header or env value of an MCP server, or `nil`
  /// when the server can own no item: a server name that holds a `.` makes
  /// an item name that another server can also make (server `a.header.b`
  /// and header `c`, server `a` and header `b.header.c`).
  ///
  /// - Parameters:
  ///   - server: The name of the server.
  ///   - key: The header or the env variable.
  /// - Returns: The item name, or `nil` when the server owns no item.
  static func mcpServerOwnItem(_ server: String, _ key: MCPSecretKey) -> String? {
    mcpItemOwner(server).map { mcpServer($0, key) }
  }

  /// The owner part of the own items of a live MCP server, or `nil` when
  /// the server owns no item: its name holds a `.`
  /// (``mcpServerOwnItem(_:_:)``).
  ///
  /// - Parameter server: The name of the server.
  /// - Returns: The name of the server, or `nil`.
  static func mcpItemOwner(_ server: String) -> String? {
    // The bytes, because a combining mark after the separator makes one
    // character of the two.
    server.utf8.contains { mcpSeparator.utf8.contains($0) } ? nil : server
  }

  /// Tells if a reference names the own item of another key: the one rule
  /// of the endpoint, the store and the load. A free name (D101) is not
  /// the own item of a key.
  ///
  /// - Parameters:
  ///   - reference: The reference name: the `<name>` part of
  ///     `keychain:<name>`.
  ///   - ownItem: The own item of the key, or `nil` for a key that can name
  ///     no own item.
  /// - Returns: `true` when the reference is an own item name, and not the
  ///   own item of the key.
  static func namesOtherItem(_ reference: String, ownItem: String?) -> Bool {
    !(ownItem.map(reference.hasSameBytes) ?? false) && isOwnItemName(reference)
  }

  /// Tells if a name is the own item name of a key: each name of an MCP
  /// server item (`mcp.` and more), and the own name of each web API key and
  /// each cluster secret.
  ///
  /// - Parameter name: The reference name.
  /// - Returns: `true` for an own item name.
  static func isOwnItemName(_ name: String) -> Bool {
    // The bytes, because a combining mark after the prefix changes its last
    // character.
    name.utf8.starts(with: mcpPrefix.utf8) || ownNamesOfFixedKeys.contains(name)
  }

  /// The item of one secret of the `cluster` section: `cluster-<key>`.
  ///
  /// - Parameter key: The key of the secret.
  /// - Returns: The item name.
  static func cluster(_ key: ClusterConfiguration.CodingKeys) -> String {
    joined([clusterPart, key.stringValue])
  }

  /// The hint of an item that two keys name, for an error and a warning.
  static let sharedItemHint =
    "give each key a Keychain item of its own, so that no key can send the secret of another key"

  /// The hint that names the own item of a key, for an error and a
  /// warning.
  ///
  /// - Parameter ownItem: The own item of the key, or `nil` for a key that
  ///   can name no item.
  /// - Returns: The hint.
  static func ownItemHint(_ ownItem: String?) -> String {
    guard let ownItem else {
      return "a key cannot name the own item of another key: give a free item name"
    }
    return "a key cannot name the own item of another key: give a free item name, or "
      + "\(ConfiguredSecret.referencePrefix)\(ownItem), and put the value in the Keychain under it"
  }

  /// The message for a person of a refused reference to the own item of
  /// another key: what happened, in one sentence. A person reads no key
  /// path and no item name; the correction gives them to the model.
  static let notOwnItemMessage = "This secret names the Keychain item of another setting."

  /// The dotted key paths of the secret keys of the `cluster` section, such
  /// as `cluster.password`. A write that is not a person's (a model, a tool
  /// call) can give such a key only its own item (``cluster(_:)``): a free
  /// name is refused there (``SettingsStoreError/modelSecretNotOwnItem(keyPath:reference:ownItem:)``).
  /// A file edit does not pass the store: the load refuses a free name that
  /// is not in the record (``SecretAddressEntry/Kind/clusterItem``).
  ///
  /// The reason: the cluster is not bound to its address
  /// (``SecretAddressEntry/Kind/bound``). With a free name, a model could
  /// clear a web API key or an MCP server, give its free item to the
  /// cluster, and change the hosts: the cluster would then send that secret
  /// to the new host. A person's write and a file keep free names (D101).
  static var modelOwnItemKeyPaths: Set<String> {
    Set(clusterOwnItems.keys)
  }

  /// The own item of each secret key of the `cluster` section, by the dotted
  /// key path of the key, such as `cluster.password` → `cluster-password`.
  static let clusterOwnItems = Dictionary(
    uniqueKeysWithValues: clusterSecretKeys.map { key in
      ([clusterPart, key.stringValue].joined(separator: LoadedConfiguration.keyPathSeparator), cluster(key))
    })

  /// The message for a person of a refused reference of a model to an item
  /// that is not the own item of a cluster key: what happened, in one
  /// sentence.
  static let modelNotOwnItemMessage = "This cluster secret must name its own Keychain item."

  /// The correction for a model of a refused reference to an item that is
  /// not the own item of a cluster key: the key path, and the one reference
  /// that the model can give.
  ///
  /// - Parameters:
  ///   - keyPath: The dotted key path of the secret key.
  ///   - ownItem: The own item of the key.
  /// - Returns: The correction.
  static func modelOwnItemCorrection(keyPath: String, ownItem: String) -> String {
    "\(keyPath) can name only its own Keychain item: \(ConfiguredSecret.referencePrefix)\(ownItem). "
      + "Put the value in the Keychain under \(ownItem). Only a person can give it another item name."
  }

  /// The message for a person of a refused reference to an item that
  /// another key names: what happened, in one sentence. A person reads no
  /// key path and no item name; the correction gives them to the model.
  static let sharedItemMessage = "Two settings name the same Keychain item."

  /// The correction for a model of a refused reference to the own item of
  /// another key: the key path, and ``ownItemHint(_:)`` as a sentence.
  ///
  /// - Parameters:
  ///   - keyPath: The dotted key path of the secret key.
  ///   - ownItem: The own item of the key, or `nil` for a key that can name
  ///     no item.
  /// - Returns: The correction.
  static func ownItemCorrection(keyPath: String, ownItem: String?) -> String {
    "\(keyPath) names the own Keychain item of another key. " + sentence(ownItemHint(ownItem))
  }

  /// The correction for a model of a refused reference to an item that
  /// another key names: the two key paths, and ``sharedItemHint`` as a
  /// sentence.
  ///
  /// - Parameters:
  ///   - keyPath: The dotted key path of the secret key of the change.
  ///   - otherKeyPath: The dotted key path of the other key that names the
  ///     item.
  /// - Returns: The correction.
  static func sharedItemCorrection(keyPath: String, otherKeyPath: String) -> String {
    "\(keyPath) and \(otherKeyPath) name the same Keychain item. " + sentence(sharedItemHint)
  }

  /// A hint as a sentence: its first letter in uppercase, and a full stop.
  ///
  /// - Parameter hint: The hint, which starts in lowercase.
  /// - Returns: The sentence.
  private static func sentence(_ hint: String) -> String {
    hint.prefix(1).uppercased() + hint.dropFirst() + "."
  }

  /// The item name of the parts: each part in lowercase, each character
  /// that is not an ASCII letter, an ASCII digit or the separator changed
  /// to the separator, and the parts joined with the separator.
  ///
  /// - Parameter parts: The parts that identify the secret.
  /// - Returns: The item name.
  private static func joined(_ parts: [String]) -> String {
    parts.map { part in
      String(part.lowercased().map { isPermitted($0) ? $0 : separator })
    }
    .joined(separator: String(separator))
  }

  /// Tells if a character of a lowercase part stays in an item name.
  ///
  /// - Parameter character: The character.
  /// - Returns: `true` for a lowercase ASCII letter, an ASCII digit or the
  ///   separator.
  private static func isPermitted(_ character: Character) -> Bool {
    character.isASCII && (character.isLowercase || character.isNumber || character == separator)
  }
}
