import Foundation
import FoundationModelsMultitool

import enum FoundationModelsExtras.ToolMode

/// The transports of an MCP server after an edit of the registry (card `^zwscner`; Multitool
/// 144b4947): the maker that `MCPSessionConnections(logger:transports:)` calls, so that an edit of
/// a server changes the server of each running session at once, and no connection keeps the old
/// address or the old secret.
///
/// Each connect attempt gets the value of each `keychain:` reference of the edited entry from the
/// secret store of the settings store. The registry writes `tools.mcp` at the user level
/// (``SettingsMCPServerStorage``); the maker gets an entry and no session, and the session level of
/// a folder does not apply (a decision of the lead, card `^zwscner`).
enum MCPEditTransports {
  /// The maker of the transport factory of an edited entry.
  ///
  /// - Parameters:
  ///   - settings: The settings store whose user level holds the servers.
  ///   - mode: The tool mode that a stdio process gets.
  /// - Returns: The maker.
  static func maker(settings: SettingsStore, mode: ToolMode)
    -> MCPSessionConnections.TransportFactoryMaker
  {
    { entry in
      {
        let resolved = resolvedServer(of: entry, settings: settings)
        return try await MCPComposition.transportFactory(of: resolved, mode: mode)()
      }
    }
  }

  /// The server of an entry with the value of each `keychain:` reference from the secret store.
  /// A reference with no value stays out, as in a load.
  ///
  /// - Parameters:
  ///   - entry: The edited entry, with each secret as a `keychain:` reference or a literal.
  ///   - settings: The settings store.
  /// - Returns: The server of `entry` with its secrets.
  static func resolvedServer(of entry: MCPServerEntry, settings: SettingsStore)
    -> MCPServerConfiguration
  {
    var warnings: [ConfigurationWarning] = []
    return MCPServerConfiguration(entry).resolvingSecrets(
      through: settings.secretStore, warnings: &warnings)
  }
}

extension MCPServerConfiguration {
  /// The server of an entry of the registry, with no secret resolved: a `keychain:` reference has
  /// no value, so a connect leaves it out (``ConfiguredSecret/resolvedValues``).
  ///
  /// - Parameter entry: The entry.
  init(_ entry: MCPServerEntry) {
    func secrets(_ values: [String: String]) -> [String: ConfiguredSecret] {
      values.mapValues { text in
        text.hasPrefix(ConfiguredSecret.referencePrefix)
          ? ConfiguredSecret(reference: String(text.dropFirst(ConfiguredSecret.referencePrefix.count)))
          : ConfiguredSecret(text)
      }
    }
    let transport: Transport =
      switch entry.transport {
      case .stdio(let command, let args, let env):
        .stdio(command: command, args: args, env: secrets(env))
      case .http(let url, let headers):
        .http(url: url, headers: secrets(headers))
      }
    self.init(name: entry.name, transport: transport, enabled: entry.enabled, tags: entry.tags)
  }
}
