import Foundation
import FoundationModelsMultitool

import enum FoundationModelsExtras.ToolMode

/// The transports of an MCP server after an edit of the registry (card `^zwscner`; Multitool
/// 144b4947): the maker that `MCPSessionConnections(logger:transports:)` calls, so that an edit of
/// a server changes the server of each running session at once, and no connection keeps the old
/// address or the old secret.
///
/// The registry writes `tools.mcp` at the user level (``SettingsMCPServerStorage``), so the maker
/// reads the user level only: the maker gets an entry and no session, and the session level of a
/// folder does not apply (a decision of the lead, card `^zwscner`). Each connect
/// attempt loads the user level again (``SettingsStore/mergedUserLevel()``), so a secret gets
/// through the same guards as a load: the rules of the references that span more than one key, and
/// the record of the addresses of the secrets (card `^m9df7c5`). The attempt uses the resolved
/// server of the load only when it has the address of the edited entry. In each other case the
/// server connects with no secret: only the literal values of the entry. Thus a model's edit of the
/// `url`, `command` or `args` of a server, which records no address, connects with no secret; a
/// person who enters the token again records the address, and the server connects with it.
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
        let resolved = await resolvedServer(of: entry, settings: settings)
        return try await MCPComposition.transportFactory(of: resolved, mode: mode)()
      }
    }
  }

  /// The server of an entry with each secret that the guards of a load allow.
  ///
  /// - Parameters:
  ///   - entry: The edited entry, with each secret as a `keychain:` reference or a literal.
  ///   - settings: The settings store.
  /// - Returns: The resolved server of the load when it has the address of `entry`; else `entry`
  ///   with its literal values only.
  static func resolvedServer(of entry: MCPServerEntry, settings: SettingsStore) async
    -> MCPServerConfiguration
  {
    let unresolved = MCPServerConfiguration(entry)
    let loaded = try? await settings.mergedUserLevel()
    if case .enabled(let servers)? = loaded?.configuration.tools.mcp,
      let server = servers.first(where: { $0.name == entry.name }),
      server.hasSameAddress(as: unresolved)
    {
      return server
    }
    return unresolved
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
