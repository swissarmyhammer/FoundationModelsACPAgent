import Foundation
import FoundationModelsExtras

/// The rules of a configuration load for the `keychain:` references that
/// span more than one key (card ^42v3rrv), read from the merged levels.
///
/// - An item that two or more keys of the merged settings name is not
///   resolved for any of them (fail closed): a web API key acts as not set,
///   and an MCP server is not connected
///   (``ConfigurationWarning/sharedSecret(keyPath:reference:)``).
/// - When two or more servers of the `tools.mcp` list have one name, no
///   server of that name gets a secret: each one with a reference is not
///   connected (``ConfigurationWarning/duplicateServerName(name:)``). The
///   record of the addresses knows a server by its name only.
/// - When the `tools.mcp` list comes from the project level, a server that
///   has the name of a server of a lower level (the user level, or the
///   defaults layer) and another address does not connect
///   (``ConfigurationWarning/projectServerChanged(name:)``), and a server that
///   names an item that a server of a lower level owns or names does not
///   connect (``ConfigurationWarning/projectUserItem(keyPath:reference:)``).
///   A file of a cloned repository can then not send the token of the user
///   to its own host.
/// - An entry whose address now is not in the record of the addresses of
///   the secrets (``SecretAddressBook``, card ^m9df7c5) gets no secret: an
///   MCP server does not connect, and a web API key acts as not set
///   (``ConfigurationWarning/secretAddressChanged(keyPath:kind:name:address:)``).
///
/// The rule of the own item of another key is
/// ``SecretItemName/namesOtherItem(_:ownItem:)``.
struct SecretReferenceGuard: Sendable {
  /// The names of the items that two or more keys name.
  let sharedNames: Set<String>

  /// The names that two or more MCP servers of the merged list have.
  private let repeatedServerNames: Set<String>

  /// The entries of the load whose address now is not in the record, by
  /// their dotted key path.
  private let unrecorded: [String: SecretAddressEntry]

  /// The servers of the levels below the project level, when the merged
  /// `tools.mcp` list comes from the project level; else none.
  private let lowerServers: [MCPServerConfiguration]

  /// The items that a server of the levels below the project level owns or
  /// names, when the merged `tools.mcp` list comes from the project level;
  /// else none.
  private let lowerItems: Set<String>

  /// Reads the rules from the merged levels.
  ///
  /// - Parameters:
  ///   - settings: The merged levels of the load.
  ///   - unrecorded: The entries of the load whose address now is not in
  ///     the record of the addresses of the secrets.
  init(settings: MergedSettings, unrecorded: [SecretAddressEntry]) {
    sharedNames = SettingsSecretKeys.sharedReferenceNames(in: settings.root)
    repeatedServerNames = MCPToolSection.repeatedNames(in: settings.root)
    self.unrecorded = Dictionary(
      unrecorded.map { ($0.keyPath, $0) }, uniquingKeysWith: { first, _ in first })
    guard settings.source(of: SecretAddressEntries.mcpKeyPath) == .project else {
      lowerServers = []
      lowerItems = []
      return
    }
    let lowerRoots = settings.levels.filter { $0.source != .project }.map(\.root)
    let servers = lowerRoots.flatMap(MCPToolSection.servers(in:))
    lowerServers = servers
    lowerItems = Set(
      lowerRoots.flatMap { root in
        SettingsSecretKeys.slots(in: root, at: []).compactMap(\.referenceName)
      } + servers.flatMap(\.ownItems))
  }

  /// The warnings of a server with a reference whose name another server
  /// of the merged `tools.mcp` list has too, or none.
  ///
  /// - Parameter server: The server.
  /// - Returns: The warnings: a non-empty list means the server does not
  ///   connect.
  func duplicateRefusals(of server: MCPServerConfiguration) -> [ConfigurationWarning] {
    guard repeatedServerNames.contains(server.name), !server.secretReferences.isEmpty else {
      return []
    }
    return [.duplicateServerName(name: server.name)]
  }

  /// The warnings of a server of the merged `tools.mcp` list that does not
  /// connect by the rules of the project level, or none.
  ///
  /// - Parameter server: The server.
  /// - Returns: The warnings: a non-empty list means the server does not
  ///   connect.
  func projectRefusals(of server: MCPServerConfiguration) -> [ConfigurationWarning] {
    let changed = lowerServers.contains { lower in
      lower.name == server.name && !lower.hasSameAddress(as: server)
    }
    if changed {
      return [.projectServerChanged(name: server.name)]
    }
    return server.secretReferences.filter { lowerItems.contains($0.reference) }.map { secret in
      .projectUserItem(keyPath: secret.keyPath, reference: secret.reference)
    }
  }

  /// The warning of an entry whose address now is not in the record, or
  /// `nil` for an entry that the record holds, or that holds no reference.
  ///
  /// - Parameter keyPath: The dotted key path of the entry, such as
  ///   `tools.mcp.github` or `tools.web.apiKeys.tavily`.
  /// - Returns: The warning: the entry gets no secret.
  func addressRefusal(of keyPath: String) -> ConfigurationWarning? {
    unrecorded[keyPath]?.changedWarning
  }
}
