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
/// With a writable secret store, a save also keeps the store in step with
/// the list. The agent owns only the items of the MCP scheme
/// (`mcp.<server>.header.<n>`, `mcp.<server>.env.<n>`):
///
/// - A save first moves the items of a server that gets a new owner (a
///   rename, a trash or a restore) to that owner, and changes the
///   references (``MCPSecretMoves``). A server that keeps its name keeps its
///   references (card ^m9df7c5): a change of its switch, its tags or its
///   address moves no item, so a reference that a hand edit gave it stays
///   refused.
/// - After the save, it deletes each item of the old lists that no server
///   and no record of the Trash of the new lists uses (an empty of the
///   Trash, or a secret that a change replaced or dropped).
///
/// It never deletes a reference out of the MCP scheme: the user owns it.
///
/// The storage is also the settings Trash of the list (`TrashStorage` of
/// Extras, card ^qjhygat): the records of the Trash are the list
/// `tools.mcpTrash` at the USER level, and one write saves the live list and
/// the Trash. A secret of a record is an item of its trash ID
/// (`mcp.trash.<trashID>.header.<n>`): a trash moves the items of the server
/// there, so a new live server of the same name never reads them, and a
/// restore moves them back. An empty of the Trash deletes the items of each
/// record that goes.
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

  /// The owner part of the secret items of a record of the Trash: the items
  /// are `mcp.<owner>.header.<n>` and `mcp.<owner>.env.<n>`.
  ///
  /// - Parameter trashID: The trash ID of the record.
  /// - Returns: The owner, `trash.<trashID>`.
  static func trashOwner(of trashID: String) -> String {
    "trash.\(trashID)"
  }

  /// The text of the refusal of a change of the Trash from a child run.
  static let childRunRefusal =
    "A child agent run cannot move an MCP server to the Trash, put it back or empty the Trash: "
    + "the MCP servers are configuration of the user. Ask the user or the parent session to change them."

  /// The settings store of the agent.
  let store: SettingsStore

  /// The secret store that the save keeps in step with the list, or `nil`
  /// for a host whose store cannot write.
  var secrets: (any SecretStore & SecretWriter)? = nil

  /// Tells if the call runs in a child agent run: a tool call whose session
  /// has a parent session. A test gives its own answer.
  var isChildRun: @Sendable () -> Bool = ChildAgentRun.isCurrent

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
  /// - Throws: What ``SettingsStore/set(_:level:byChildRun:)`` throws.
  func saveServers(_ servers: [MCPServerEntry]) async throws {
    try await save(servers: servers, trash: nil)
  }

  /// Writes the live list and the Trash in one write of the settings store,
  /// and keeps the secret store in step with them (see the type).
  ///
  /// - Parameters:
  ///   - servers: The live servers, or `nil` to keep the live list as it is.
  ///   - trash: The records of the Trash, or `nil` to keep the Trash as it
  ///     is.
  /// - Throws: What the store throws. After a failure, each secret item
  ///   that the call wrote is removed again.
  private func save(servers: [MCPServerEntry]?, trash: [TrashedItem<MCPServerEntry>]?) async throws {
    guard let secrets else {
      try await write(servers: servers, trash: trash)
      return
    }
    let oldServers = try await loadServers()
    let oldTrash = try await loadTrash()
    try Self.requireMovableItems(
      of: Self.entries(servers: servers, trash: trash, oldTrash: oldTrash),
      before: oldServers + oldTrash.map(\.item),
      after: (servers ?? oldServers) + (trash ?? oldTrash).map(\.item))
    let moves = MCPSecretMoves(
      servers: oldServers, trash: oldTrash,
      keptNames: Set((servers ?? oldServers).map(\.name)),
      keptTrashIDs: Set((trash ?? oldTrash).map(\.trashID)))
    let oldNames = Set(oldServers.map(\.name))
    let oldTrashIDs = Set(oldTrash.map(\.trashID))
    var written: [String] = []
    var movedServers: [MCPServerEntry]?
    var movedTrash: [TrashedItem<MCPServerEntry>]?
    do {
      movedServers = try servers?.map { server in
        // A server that keeps its name keeps its references: an item that a
        // hand edit gave it stays where the load refuses it (card ^m9df7c5).
        // No item moves to a name that owns no item: the item name of such a
        // server can be the item of another server.
        guard !oldNames.contains(server.name), SecretItemName.mcpItemOwner(server.name) != nil
        else {
          return server
        }
        return try server.movingSecrets(
          moves.items(into: server), to: server.name, in: secrets, written: &written)
      }
      movedTrash = try trash?.map { record in
        guard !oldTrashIDs.contains(record.trashID) else {
          return record
        }
        return try record.movingSecrets(
          moves.items(into: record.item), in: secrets, written: &written)
      }
      try await write(servers: movedServers, trash: movedTrash)
    } catch {
      for name in written {
        try? secrets.removeValue(forReference: name)
      }
      throw error
    }
    let used = Self.schemeItems(of: movedServers ?? oldServers, movedTrash ?? oldTrash)
    for item in Self.schemeItems(of: oldServers, oldTrash).subtracting(used) {
      // The save is done; an item that the store cannot delete stays, and
      // the change still applies.
      try? secrets.removeValue(forReference: item)
    }
  }

  /// One entry that a save writes, and the owner of its items after the
  /// save: the name of a live server, or the trash owner of a new record of
  /// the Trash.
  private typealias OwnedEntry = (entry: MCPServerEntry, owner: String, keyPath: [String])

  /// The entries that a save writes and can move items into: each live
  /// server, and each record of the Trash that the save adds.
  ///
  /// - Parameters:
  ///   - servers: The live servers of the save, or `nil` for no change.
  ///   - trash: The records of the Trash of the save, or `nil` for no change.
  ///   - oldTrash: The records of the Trash before the save.
  /// - Returns: The entries, with their owners and key paths.
  private static func entries(
    servers: [MCPServerEntry]?, trash: [TrashedItem<MCPServerEntry>]?,
    oldTrash: [TrashedItem<MCPServerEntry>]
  ) -> [OwnedEntry] {
    let oldIDs = Set(oldTrash.map(\.trashID))
    let live = (servers ?? []).map { server in (server, server.name, keyPath + [server.name]) }
    let trashed = (trash ?? []).filter { !oldIDs.contains($0.trashID) }.map { record in
      (record.item, trashOwner(of: record.trashID), trashKeyPath + [record.trashID])
    }
    return live + trashed
  }

  /// Refuses a save that would move the Keychain item of another key into
  /// an entry (card ^42v3rrv). An entry can name an item of another owner
  /// only when the item moves with its entry: the entries before the save
  /// named it (a rename, a trash or a restore), and no other entry after the
  /// save names it. Thus a new or changed reference to the item of a live
  /// server, of a record that stays in the Trash, or of a removed server is
  /// refused, and its value is never copied into the own item of the entry.
  /// An entry that the save does not change is not checked: an old file
  /// does not stop the change of another server.
  ///
  /// - Parameters:
  ///   - entries: The entries of the save that can get moved items.
  ///   - before: Each server and each server of a record before the save.
  ///   - after: Each server and each server of a record after the save.
  /// - Throws: ``SettingsStoreError/secretNotOwnItem(keyPath:reference:ownItem:)``
  ///   for the first reference that names the item of another key.
  private static func requireMovableItems(
    of entries: [OwnedEntry], before: [MCPServerEntry], after: [MCPServerEntry]
  ) throws {
    let held = Set(before.flatMap { $0.schemeItems.map(\.item) })
    for (entry, owner, keyPath) in entries where !before.contains(entry) {
      for (key, item, itemOwner) in entry.schemeItems where itemOwner != owner {
        let holders = after.filter { $0.schemeItems.contains { $0.item == item } }.count
        let movesWithItsEntry = held.contains(item) && holders == 1
        guard !movesWithItsEntry else {
          continue
        }
        throw SettingsStoreError.secretNotOwnItem(
          keyPath: (keyPath + key.keyPathParts).joined(
            separator: LoadedConfiguration.keyPathSeparator),
          reference: item, ownItem: SecretItemName.mcpServerOwnItem(owner, key))
      }
    }
  }

  /// The secret items of the MCP scheme that the servers and the records
  /// of the Trash use.
  ///
  /// - Parameters:
  ///   - servers: The live servers.
  ///   - trash: The records of the Trash.
  /// - Returns: The names of the items.
  private static func schemeItems(
    of servers: [MCPServerEntry], _ trash: [TrashedItem<MCPServerEntry>]
  ) -> Set<String> {
    Set((servers + trash.map(\.item)).flatMap { $0.schemeItems.map(\.item) })
  }

  /// Writes the live list, the Trash, or both, in one write of the settings
  /// store at the USER level.
  ///
  /// - Parameters:
  ///   - servers: The live servers, or `nil` to keep the live list.
  ///   - trash: The records of the Trash, or `nil` to keep the Trash.
  /// - Throws: What ``SettingsStore/set(_:level:byChildRun:)`` throws.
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
    try await store.set(values, level: .user, byChildRun: false)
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
  /// - Throws: ``MCPServerChangeRefusal/childRun`` in a child run, or what
  ///   the write throws.
  func save(live: [MCPServerEntry]?, trash: [TrashedItem<MCPServerEntry>]) async throws {
    if isChildRun() {
      throw MCPServerChangeRefusal.childRun
    }
    try await save(servers: live, trash: trash)
  }
}

/// Why the agent refused a change of the Trash of the MCP servers.
///
/// It is a coded error, thus the `mcpServers` endpoint gives its code, and
/// not `INTERNAL`.
enum MCPServerChangeRefusal: CodedError, Equatable, LocalizedError, CustomStringConvertible {
  /// The change came from a child agent run.
  case childRun

  /// The code of the refusal: the code of each refusal of a child run.
  var code: String {
    ChildAgentRun.refusalCode
  }

  /// The text for a person: what happened, in one sentence.
  var message: String {
    "A child agent run cannot change the MCP Trash."
  }

  /// The text for the model: the corrective text of the refusal.
  var correction: String? {
    SettingsMCPServerStorage.childRunRefusal
  }

  /// The corrective text for the model.
  var errorDescription: String? {
    SettingsMCPServerStorage.childRunRefusal
  }

  /// The corrective text for the model.
  var description: String {
    SettingsMCPServerStorage.childRunRefusal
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

  /// This record after its trash: each given secret item of its server goes
  /// to the item of its trash ID
  /// (``SettingsMCPServerStorage/trashOwner(of:)``), and the record holds
  /// the new reference.
  ///
  /// - Parameters:
  ///   - items: The items that move (``MCPSecretMoves/items(into:)``).
  ///   - secrets: The secret store.
  ///   - written: The items that this call writes, for an undo.
  /// - Returns: The record with the new references.
  /// - Throws: The error of the store.
  func movingSecrets(
    _ items: Set<String>, in secrets: any SecretStore & SecretWriter, written: inout [String]
  ) throws -> TrashedItem<MCPServerEntry> {
    let owner = SettingsMCPServerStorage.trashOwner(of: trashID)
    return TrashedItem(
      trashID: trashID,
      item: try item.movingSecrets(items, to: owner, in: secrets, written: &written),
      index: index, trashed: trashed)
  }
}

extension MCPSecretKey {
  /// The keys of the key path of this secret below its server: the map and
  /// the key of the map, such as `headers` and `Authorization`.
  var keyPathParts: [String] {
    switch self {
    case .header(let name): [MCPServerConfiguration.CodingKeys.headers.stringValue, name]
    case .env(let name): [MCPServerConfiguration.CodingKeys.env.stringValue, name]
    }
  }
}

extension MCPServerEntry {
  /// Each secret of this server whose reference names an item of the MCP
  /// scheme (`mcp.<owner>.header.<n>` or `mcp.<owner>.env.<n>`), with the
  /// owner part of the item name.
  var schemeItems: [(key: MCPSecretKey, item: String, owner: String)] {
    let pairs: [(MCPSecretKey, String)] =
      switch transport {
      case .stdio(_, _, let env): env.map { (.env($0.key), $0.value) }
      case .http(_, let headers): headers.map { (.header($0.key), $0.value) }
      }
    return pairs.compactMap { key, value in
      guard MCPSecretKey.isReference(value) else {
        return nil
      }
      let item = String(value.dropFirst(MCPSecretKey.keychainPrefix.count))
      let probe = "\u{0}"
      let parts = key.keychainItemName(server: probe).components(separatedBy: probe)
      guard parts.count == 2, item.hasPrefix(parts[0]), item.hasSuffix(parts[1]),
        item.count > parts[0].count + parts[1].count
      else {
        return nil
      }
      let owner = String(item.dropFirst(parts[0].count).dropLast(parts[1].count))
      return (key, item, owner)
    }
  }

  /// This server after a change of the owner of its items: each given item
  /// of the MCP scheme goes to the item name of `target`, and the entry
  /// holds the new reference. A live server gives its own name (a rename, or
  /// a restore from the Trash), and a record of the Trash gives the owner of
  /// its trash ID.
  ///
  /// - Parameters:
  ///   - items: The items that move (``MCPSecretMoves/items(into:)``).
  ///   - target: The owner of the items after the call.
  ///   - secrets: The secret store.
  ///   - written: The items that this call writes, for an undo.
  /// - Returns: The server with the new references.
  /// - Throws: The error of the store.
  func movingSecrets(
    _ items: Set<String>, to target: String, in secrets: any SecretStore & SecretWriter,
    written: inout [String]
  ) throws -> MCPServerEntry {
    var references: [MCPSecretKey: String] = [:]
    for (key, item, owner) in schemeItems where owner != target && items.contains(item) {
      guard let value = try secrets.value(forReference: item) else {
        continue
      }
      let targetItem = key.keychainItemName(server: target)
      if try secrets.value(forReference: targetItem) == nil {
        written.append(targetItem)
      }
      try secrets.setValue(value, forReference: targetItem)
      references[key] = key.keychainReference(server: target)
    }
    guard !references.isEmpty else {
      return self
    }
    var entry = self
    switch transport {
    case .stdio(let command, let args, var env):
      for case (.env(let variable), let reference) in references {
        env[variable] = reference
      }
      entry.transport = .stdio(command: command, args: args, env: env)
    case .http(let url, var headers):
      for case (.header(let header), let reference) in references {
        headers[header] = reference
      }
      entry.transport = .http(url: url, headers: headers)
    }
    return entry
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
