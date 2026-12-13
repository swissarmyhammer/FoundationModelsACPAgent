import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool

/// The storage port of the MCP server registry of Multitool
/// (`MCPServerStorage`) over the settings of the agent: the list
/// `tools.mcp` at the USER level.
///
/// The registry changes one server at a time and keeps the list consistent;
/// this port reads and writes the whole list. A write goes through the
/// settings store, thus it passes the schema check, it keeps the template
/// constructs of the file, and the store logs one change of `tools.mcp`.
///
/// Each env and header value is a string: a plain value, or a
/// `keychain:<name>` reference (D101). The port does not resolve a
/// reference: the configuration load does.
///
/// The storage is also the settings Trash of the list (`TrashStorage` of
/// Extras, card ^qjhygat): the records of the Trash are the list
/// `tools.mcpTrash` at the USER level, and one write saves the live list and
/// the Trash. A secret is an item of the Keychain that the app owns: the list
/// holds only its `keychain:<name>` reference, and a save never writes, moves
/// or deletes an item.
struct SettingsMCPServerStorage: MCPServerStorage, TrashStorage {
  /// The key path of the list.
  static let keyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue, ToolsConfiguration.CodingKeys.mcp.stringValue,
  ]

  /// The key path of the Trash of the list: the records of `TrashStorage`,
  /// beside the list.
  static let trashKeyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue,
    ToolsConfiguration.CodingKeys.mcpTrash.stringValue,
  ]

  /// The key of a record of the Trash that holds the server.
  static let trashRecordItemKey = "item"

  /// The settings store of the agent.
  let store: SettingsStore

  /// The servers of `tools.mcp` at the USER level, in their stored order.
  /// A section that is turned off (`tools.mcp: false`) holds no server.
  ///
  /// - Returns: The servers.
  /// - Throws: What the store throws for the user file, or the decode
  ///   error of the list.
  func loadServers() async throws -> [MCPServerEntry] {
    guard let setting = try await store.value(at: Self.keyPath, cwd: nil) else {
      return []
    }
    let section: MCPToolSection = try setting.value.decoded()
    guard case .enabled(let servers) = section else {
      return []
    }
    return servers.map(MCPServerEntry.init)
  }

  /// Writes the servers to `tools.mcp` at the USER level. The Trash does not
  /// change.
  ///
  /// - Parameter servers: The servers, in order.
  /// - Throws: What ``SettingsStore/set(_:level:)`` throws.
  func saveServers(_ servers: [MCPServerEntry]) async throws {
    try await save(servers: servers, trash: nil)
  }

  /// Writes the live list and the Trash in one write of the settings store.
  ///
  /// - Parameters:
  ///   - servers: The live servers, or `nil` to keep the live list as it is.
  ///   - trash: The records of the Trash, or `nil` to keep the Trash as it
  ///     is.
  /// - Throws: What the store throws.
  private func save(servers: [MCPServerEntry]?, trash: [TrashedItem<MCPServerEntry>]?) async throws {
    try await write(servers: servers, trash: trash)
  }

  /// Writes the live list, the Trash, or both, in one write of the settings
  /// store at the USER level.
  ///
  /// - Parameters:
  ///   - servers: The live servers, or `nil` to keep the live list.
  ///   - trash: The records of the Trash, or `nil` to keep the Trash.
  /// - Throws: What ``SettingsStore/set(_:level:)`` throws.
  private func write(servers: [MCPServerEntry]?, trash: [TrashedItem<MCPServerEntry>]?)
    async throws
  {
    var values: [(keyPath: [String], value: YAMLValue)] = []
    if let servers {
      values.append((Self.keyPath, .array(servers.map(\.yamlValue))))
    }
    if let trash {
      values.append((Self.trashKeyPath, .array(trash.map(\.yamlValue))))
    }
    try await store.set(values, level: .user)
  }
}

extension SettingsMCPServerStorage {
  /// The records of the Trash, as the last ``save(live:trash:)`` wrote them.
  /// A file with no Trash list has no record.
  ///
  /// - Returns: The records.
  /// - Throws: What the store throws for the user file, or the decode error
  ///   of the Trash list.
  func loadTrash() async throws -> [TrashedItem<MCPServerEntry>] {
    let records: [TrashedItem<MCPServerConfiguration>] =
      try await store.storedValue(at: Self.trashKeyPath, level: .user)?.decoded() ?? []
    return records.map { record in
      TrashedItem(
        trashID: record.trashID, item: MCPServerEntry(record.item), index: record.index,
        trashed: record.trashed)
    }
  }

  /// Writes the live list and the Trash in one write of the settings store.
  ///
  /// - Parameters:
  ///   - live: The live servers, or `nil` to keep the live list as it is.
  ///   - trash: The records of the Trash.
  /// - Throws: What the write throws.
  func save(live: [MCPServerEntry]?, trash: [TrashedItem<MCPServerEntry>]) async throws {
    try await save(servers: live, trash: trash)
  }
}

extension TrashedItem where Item == MCPServerEntry {
  /// The record in the YAML form of one entry of `tools.mcpTrash`: `trashID`,
  /// `item` (the entry of the list), `index` and `trashed`, the time as
  /// ISO 8601 text, which the decode of a `Date` reads.
  var yamlValue: YAMLValue {
    .dictionary([
      "trashID": .string(trashID), SettingsMCPServerStorage.trashRecordItemKey: item.yamlValue,
      "index": .int(index),
      "trashed": .string(trashed.formatted(.iso8601)),
    ])
  }
}

extension MCPServerEntry {
  /// The entry of a server of the configuration. A secret keeps its
  /// stored form: a plain value, or the `keychain:<name>` reference.
  ///
  /// - Parameter configuration: The server of `tools.mcp`.
  init(_ configuration: MCPServerConfiguration) {
    let transport: Transport =
      switch configuration.transport {
      case .stdio(let command, let args, let env):
        .stdio(command: command, args: args, env: env.mapValues(\.plainForm))
      case .http(let url, let headers):
        .http(url: url, headers: headers.mapValues(\.plainForm))
      }
    self.init(
      name: configuration.name, transport: transport, enabled: configuration.enabled,
      tags: configuration.tags)
  }

  /// The server of the configuration that this entry is.
  ///
  /// - Returns: The server.
  /// - Throws: The decode error of an entry that is no valid server.
  func configuration() throws -> MCPServerConfiguration {
    try yamlValue.decoded()
  }

  /// The entry in the YAML form of one server of `tools.mcp`. The key
  /// `enabled` is written only for a server that is turned off, and the key
  /// `tags` only for a server that has a tag.
  var yamlValue: YAMLValue {
    typealias Keys = MCPServerConfiguration.CodingKeys
    var fields: [String: YAMLValue] = [Keys.name.stringValue: .string(name)]
    switch transport {
    case .stdio(let command, let args, let env):
      fields[Keys.command.stringValue] = .string(command)
      fields[Keys.args.stringValue] = .array(args.map(YAMLValue.string))
      fields[Keys.env.stringValue] = .dictionary(env.mapValues(YAMLValue.string))
    case .http(let url, let headers):
      fields[Keys.url.stringValue] = .string(url)
      fields[Keys.headers.stringValue] = .dictionary(headers.mapValues(YAMLValue.string))
    }
    if !enabled {
      fields[Keys.enabled.stringValue] = .bool(false)
    }
    if !tags.isEmpty {
      fields[Keys.tags.stringValue] = .array(tags.map(YAMLValue.string))
    }
    return .dictionary(fields)
  }
}
