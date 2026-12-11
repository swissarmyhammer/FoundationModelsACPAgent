import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool

/// The rule of the secret items that a save of the MCP servers can move
/// (``SettingsMCPServerStorage``, card ^m9df7c5).
///
/// A save moves an item only with the server that holds it, from an old
/// owner to a new owner: a rename, a trash or a restore. An item moves into
/// an entry only when all of this is true:
///
/// - One server or record of the Trash held the item before the save, and
///   the save removes that holder.
/// - The holder has the same place as the entry: the same address and the
///   same literal environment (``MCPServerConfiguration/hasSamePlace(as:)``).
/// - The item is the holder's own item (`mcp.<holder>.…`). A live server
///   whose name holds a `.` owns no item
///   (``SecretItemName/mcpItemOwner(_:)``).
/// - No live server has the name that owns the item.
///
/// Thus a server that a hand edit gave the item of another name never gets
/// that item under its own name, also when a person recorded the server
/// after the edit: a person who enters one token of a server confirms the
/// address of the server, not the owner of each item that it names.
struct MCPSecretMoves {
  /// One server that held items before the save: a live server, or a record
  /// of the Trash.
  private struct Holder {
    /// The server.
    let entry: MCPServerEntry

    /// The owner part of the own items of the holder: the name of a live
    /// server, or the trash owner of a record. `nil` for a holder that owns
    /// no item.
    let owner: String?

    /// `true` when the save removes the holder.
    let leaves: Bool
  }

  /// The servers and the records before the save.
  private let holders: [Holder]

  /// The names of the live servers after the save.
  private let keptNames: Set<String>

  /// Reads the holders of the items before a save.
  ///
  /// - Parameters:
  ///   - servers: The live servers before the save.
  ///   - trash: The records of the Trash before the save.
  ///   - keptNames: The names of the live servers after the save.
  ///   - keptTrashIDs: The IDs of the records of the Trash after the save.
  init(
    servers: [MCPServerEntry], trash: [TrashedItem<MCPServerEntry>], keptNames: Set<String>,
    keptTrashIDs: Set<String>
  ) {
    let live = servers.map { server in
      Holder(
        entry: server, owner: SecretItemName.mcpItemOwner(server.name),
        leaves: !keptNames.contains(server.name))
    }
    let trashed = trash.map { record in
      Holder(
        entry: record.item, owner: SettingsMCPServerStorage.trashOwner(of: record.trashID),
        leaves: !keptTrashIDs.contains(record.trashID))
    }
    holders = live + trashed
    self.keptNames = keptNames
  }

  /// The items that move into an entry that gets a new owner.
  ///
  /// - Parameter entry: The renamed or restored server, or the server of a
  ///   new record of the Trash, with the references that it has now.
  /// - Returns: The names of the items.
  /// - Throws: The decode error of a server that is not valid.
  func items(into entry: MCPServerEntry) throws -> Set<String> {
    let place = try entry.configuration()
    return Set(
      try entry.schemeItems.filter { _, item, itemOwner in
        let holding = holders.filter { $0.entry.schemeItems.contains { $0.item == item } }
        guard holding.count == 1, let holder = holding.first, holder.leaves,
          !keptNames.contains(itemOwner)
        else {
          return false
        }
        return try holder.owner.map(itemOwner.hasSameBytes) ?? false
          && holder.entry.configuration().hasSamePlace(as: place)
      }.map(\.item))
  }
}
