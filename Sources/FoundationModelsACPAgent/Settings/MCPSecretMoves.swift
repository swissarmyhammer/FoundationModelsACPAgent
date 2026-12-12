import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool

/// The secret items that a save of the MCP servers moves
/// (``SettingsMCPServerStorage``, card ^m9df7c5).
///
/// The item name of a secret holds the name of its server
/// (`mcp.<server>.header.<n>`), so a save moves an item with the server that
/// holds it, to its new owner: a rename, a trash or a restore. An item moves
/// into an entry when one server or record of the Trash held the item before
/// the save, the item is one of the holder's own (`mcp.<holder>.…`), the
/// save removes that holder, and no live server has the name that owns the
/// item.
struct MCPSecretMoves {
  /// One server that held items before the save: a live server, or a record
  /// of the Trash.
  private struct Holder {
    /// The server.
    let entry: MCPServerEntry

    /// The owner part of the items of the holder: the name of a live
    /// server, or the trash owner of a record.
    let owner: String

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
        entry: server, owner: server.name, leaves: !keptNames.contains(server.name))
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
  func items(into entry: MCPServerEntry) -> Set<String> {
    Set(
      entry.schemeItems.filter { _, item, itemOwner in
        let holding = holders.filter { $0.entry.schemeItems.contains { $0.item == item } }
        guard holding.count == 1, let holder = holding.first, holder.leaves,
          !keptNames.contains(itemOwner)
        else {
          return false
        }
        return holder.owner == itemOwner
      }.map(\.item))
  }
}
