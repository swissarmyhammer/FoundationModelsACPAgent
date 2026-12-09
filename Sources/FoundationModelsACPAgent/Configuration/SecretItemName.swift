import Foundation
import FoundationModelsMultitool

/// The name of the Keychain item that each secret key of the configuration
/// owns (card ^42v3rrv). A `keychain:<name>` reference of a secret key can
/// name only this item: a reference to the item of another key is refused
/// at each write of the settings store, and the configuration load does not
/// resolve it. Thus a key that a model or a file points at a new host can
/// never send the secret of another key to that host.
///
/// The names are the names that the writers of the items already give:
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
enum SecretItemName {
  /// The separator between two parts of a web or cluster item name.
  private static let separator: Character = "-"

  /// The first part of the item of a web API key.
  private static let webPart = ToolsConfiguration.CodingKeys.web.stringValue

  /// The separator of the parts of the item of an MCP server. A server name
  /// that holds it owns no item.
  private static let mcpSeparator: Character = "."

  /// The first part of the item of a cluster secret.
  private static let clusterPart = ClusterConfiguration.sectionKey

  /// The item of one web API key: `web-<name>`.
  ///
  /// - Parameter name: The name of the key.
  /// - Returns: The item name.
  static func webAPIKey(_ name: WebAPIKeyName) -> String {
    joined([webPart, name.rawValue])
  }

  /// The item of one header or env value of an MCP server: the item of
  /// Multitool.
  ///
  /// - Parameters:
  ///   - server: The name of the server.
  ///   - key: The header or the env variable.
  /// - Returns: The item name.
  static func mcpServer(_ server: String, _ key: MCPSecretKey) -> String {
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
    server.contains(mcpSeparator) ? nil : mcpServer(server, key)
  }

  /// Tells if a reference names an item that is not the own item of its
  /// key: the one rule of the endpoint, the store and the load.
  ///
  /// - Parameters:
  ///   - reference: The reference name: the `<name>` part of
  ///     `keychain:<name>`.
  ///   - ownItem: The own item of the key, or `nil` for a key that can name
  ///     no item.
  /// - Returns: `true` when the reference names another item.
  static func namesOtherItem(_ reference: String, ownItem: String?) -> Bool {
    reference != ownItem
  }

  /// The item of one secret of the `cluster` section: `cluster-<key>`.
  ///
  /// - Parameter key: The key of the secret.
  /// - Returns: The item name.
  static func cluster(_ key: ClusterConfiguration.CodingKeys) -> String {
    joined([clusterPart, key.stringValue])
  }

  /// The hint that names the own item of a key, for an error and a
  /// warning.
  ///
  /// - Parameter ownItem: The own item of the key, or `nil` for a key that
  ///   can name no item.
  /// - Returns: The hint.
  static func ownItemHint(_ ownItem: String?) -> String {
    guard let ownItem else {
      return "this key can name no Keychain item; for an MCP server, use a name with no \".\""
    }
    return "a key can name only its own item: give \(ConfiguredSecret.referencePrefix)\(ownItem), "
      + "and put the value in the Keychain under \(ownItem)"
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
