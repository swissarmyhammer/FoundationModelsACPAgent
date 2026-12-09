import Foundation
import FoundationModelsExtras

/// The rules of a configuration load for the `keychain:` references that
/// span more than one key (card ^42v3rrv), read from the merged levels.
///
/// - An item that two or more keys of the merged settings name is not
///   resolved for any of them (fail closed): a web API key acts as not set,
///   and an MCP server is not connected
///   (``ConfigurationWarning/sharedSecret(keyPath:reference:)``).
/// - When the `tools.mcp` list comes from the project level, a server that
///   has the name of a server of a lower level (the user level, or the
///   defaults layer) and another address does not connect
///   (``ConfigurationWarning/projectServerChanged(name:)``), and a server that
///   names an item that a server of a lower level owns or names does not
///   connect (``ConfigurationWarning/projectUserItem(keyPath:reference:)``).
///   A file of a cloned repository can then not send the token of the user
///   to its own host.
///
/// The rule of the own item of another key is
/// ``SecretItemName/namesOtherItem(_:ownItem:)``.
struct SecretReferenceGuard: Sendable {
  /// The key path of the MCP server list.
  private static let mcpKeyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue, ToolsConfiguration.CodingKeys.mcp.stringValue,
  ]

  /// The names of the items that two or more keys name.
  let sharedNames: Set<String>

  /// The servers of the levels below the project level, when the merged
  /// `tools.mcp` list comes from the project level; else none.
  private let lowerServers: [MCPServerConfiguration]

  /// The items that a server of the levels below the project level owns or
  /// names, when the merged `tools.mcp` list comes from the project level;
  /// else none.
  private let lowerItems: Set<String>

  /// Reads the rules from the merged levels.
  ///
  /// - Parameter settings: The merged levels of the load.
  init(settings: MergedSettings) {
    sharedNames = SettingsSecretKeys.sharedReferenceNames(in: settings.root)
    guard settings.source(of: Self.mcpKeyPath) == .project else {
      lowerServers = []
      lowerItems = []
      return
    }
    let lowerRoots = settings.levels.filter { $0.source != .project }.map(\.root)
    let servers = lowerRoots.flatMap(Self.servers(in:))
    lowerServers = servers
    lowerItems = Set(
      lowerRoots.flatMap { root in
        SettingsSecretKeys.slots(in: root, at: []).compactMap(\.referenceName)
      } + servers.flatMap(\.ownItems))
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

  /// The MCP servers of the `tools.mcp` list of one level.
  ///
  /// - Parameter root: The tree of the level.
  /// - Returns: The servers, or none when the level has no list or its list
  ///   does not decode.
  private static func servers(in root: YAMLValue) -> [MCPServerConfiguration] {
    guard let list = root.value(at: mcpKeyPath),
      case .enabled(let servers)? = try? list.decoded(as: MCPToolSection.self)
    else {
      return []
    }
    return servers
  }
}
