import Foundation

/// The change that one write of the settings makes to the record of the
/// addresses of the secrets (``SecretAddressBook``, card ^m9df7c5): the
/// entries that it records, and the entries whose record it drops.
///
/// A write with no person (a model, a tool call) records nothing, and drops
/// the record of each entry that it adds, changes or removes. Thus a model
/// that removes a recorded server and adds it again, or that moves the
/// token of one server into the item of a removed one, leaves the entry
/// with no record.
///
/// A write of a person records an entry only when the write itself sets,
/// changes or confirms an address key or a secret key of that entry. (The
/// rules of the `cluster` section below wait behind
/// ``SecretAddressEntry/Kind/bound``: the entries of a write hold no
/// cluster entry while the cluster is not bound.)
///
/// - An entry whose address the write changes. The `cluster` section is
///   recorded only by a write that sets one of its address keys (`hosts`,
///   `user`, `sshKey`), or by a write of the whole section that changes it;
///   a write of its secret key only never records it.
/// - A web API key, or a secret key of the cluster with a free item
///   (``SecretAddressEntry/Kind/clusterItem``), whose key the write names: the
///   app writes the key when the person enters the secret again. A write of `cluster.enabled` or
///   `cluster.policy`, or of a whole section that changes no address,
///   records nothing.
/// - A new entry that no entry before had the address of (a server that the
///   person adds).
///
/// A rename (a new MCP server with the address of a server that the write
/// removed) gets a record only when the server before it had one. A move to
/// the Trash keys the record of the server to its Trash ID
/// (`tools.mcpTrash.<id>`), with the address of the Trash record; a restore
/// records the server only when its Trash record still has that address
/// (the same url, command, args, env and references). A person who removes
/// an entry drops its record.
struct SecretAddressWriteRecord: Equatable {
  /// The entries that the write records, with their addresses now.
  let written: [SecretAddressEntry]

  /// The entries whose record the write drops.
  let dropped: [SecretAddressEntry]

  /// One record of the Trash of the MCP servers: its Trash ID and its
  /// server.
  typealias TrashRecord = (id: String, server: MCPServerConfiguration)

  /// The entries of one level before and after one write, and the MCP
  /// servers of the merged settings and of the Trash before and after it.
  struct Change {
    /// The entries of the level of the write before the write.
    let before: [SecretAddressEntry]

    /// The entries of the level of the write after the write.
    let after: [SecretAddressEntry]

    /// The servers of the merged `tools.mcp` list before the write.
    let serversBefore: [MCPServerConfiguration]

    /// The servers of the merged `tools.mcp` list after the write.
    let serversAfter: [MCPServerConfiguration]

    /// The records of the Trash of the level before the write.
    let trashBefore: [TrashRecord]

    /// The records of the Trash of the level after the write.
    let trashAfter: [TrashRecord]

    /// The entries of the records of the Trash before the write.
    var trashEntriesBefore: [SecretAddressEntry] {
      trashBefore.compactMap(SecretAddressWriteRecord.entry(of:))
    }

    /// The entries of the records of the Trash after the write.
    var trashEntriesAfter: [SecretAddressEntry] {
      trashAfter.compactMap(SecretAddressWriteRecord.entry(of:))
    }
  }

  /// The key of the Trash of the MCP servers, for the key path of a record
  /// of the Trash.
  private static let trashKeyPath = SettingsMCPServerStorage.trashKeyPath.joined(
    separator: LoadedConfiguration.keyPathSeparator)

  /// The entry of a record of the Trash: the key path `tools.mcpTrash.<id>`
  /// and the address of its server, or `nil` for a server with no
  /// reference.
  ///
  /// - Parameter record: The record of the Trash.
  /// - Returns: The entry, or `nil`.
  static func entry(of record: TrashRecord) -> SecretAddressEntry? {
    guard !record.server.secretReferences.isEmpty else {
      return nil
    }
    return SecretAddressEntry(
      scope: .user, keyPath: trashKeyPath + LoadedConfiguration.keyPathSeparator + record.id,
      kind: .mcpServer, name: record.server.name, address: record.server.secretAddress)
  }

  /// The change of a write with no person: no record, and the record of
  /// each entry and each record of the Trash that the write adds, changes
  /// or removes is dropped.
  ///
  /// - Parameter change: The entries before and after the write.
  /// - Returns: The change of the record.
  static func ofOtherWrite(_ change: Change) -> Self {
    Self(
      written: [],
      dropped: changedOrRemoved(change.before, change.after)
        + changedOrRemoved(change.trashEntriesBefore, change.trashEntriesAfter))
  }

  /// The entries that a write adds or changes, and the entries that it
  /// removes.
  ///
  /// - Parameters:
  ///   - before: The entries before the write.
  ///   - after: The entries after the write.
  /// - Returns: The entries.
  private static func changedOrRemoved(
    _ before: [SecretAddressEntry], _ after: [SecretAddressEntry]
  ) -> [SecretAddressEntry] {
    after.filter { !before.contains($0) } + removed(from: before, in: after)
  }

  /// The entries of `before` whose key is not in `after`.
  ///
  /// - Parameters:
  ///   - before: The entries before the write.
  ///   - after: The entries after the write.
  /// - Returns: The removed entries.
  private static func removed(from before: [SecretAddressEntry], in after: [SecretAddressEntry])
    -> [SecretAddressEntry]
  {
    before.filter { entry in !after.contains { $0.isSameEntry(as: entry) } }
  }

  /// The change of a write of a person.
  ///
  /// - Parameters:
  ///   - change: The entries before and after the write.
  ///   - keyPath: The key path of the write.
  ///   - recorded: The recorded entries before the write.
  /// - Returns: The change of the record.
  static func ofPersonWrite(
    _ change: Change, at keyPath: [String], recorded: Set<SecretAddressEntry>
  ) -> Self {
    let live = change.after.filter { entry in
      let old = change.before.first { $0.isSameEntry(as: entry) }
      guard entry.kind != .cluster else {
        return recordsCluster(entry, old: old, at: keyPath)
      }
      guard let old else {
        return recordsNewEntry(entry, change: change, recorded: recorded)
      }
      return old != entry || addressKeyPaths(of: entry).contains { keyPath.starts(with: $0) }
    }
    let trashed = removed(from: change.trashEntriesAfter, in: change.trashEntriesBefore)
      .filter { trashEntry in
        change.before.contains { old in
          recorded.contains(old) && old.name == trashEntry.name
            && !change.after.contains { $0.isSameEntry(as: old) }
        }
      }
    return Self(
      written: live + trashed,
      dropped: removed(from: change.before, in: change.after)
        + removed(from: change.trashEntriesBefore, in: change.trashEntriesAfter))
  }

  /// Tells if a person write records the `cluster` section: only a write
  /// that sets an address key of the section (`hosts`, `user`, `sshKey`)
  /// records it, and a write of the whole section records it when it adds
  /// or changes the section. A write of a secret key only (`password`,
  /// `adminPassword`, `sshKeyPassphrase`) never records it: a model can
  /// first clear the secret and change the hosts.
  ///
  /// - Parameters:
  ///   - entry: The entry of the section after the write.
  ///   - old: The entry before the write, or `nil` for none.
  ///   - keyPath: The key path of the write.
  /// - Returns: `true` when the write records the section.
  private static func recordsCluster(
    _ entry: SecretAddressEntry, old: SecretAddressEntry?, at keyPath: [String]
  ) -> Bool {
    if addressKeyPaths(of: entry).contains(where: { keyPath.starts(with: $0) }) {
      return true
    }
    return [ClusterConfiguration.sectionKey].starts(with: keyPath) && old != entry
  }

  /// Tells if a person write records a new entry: an entry with no former
  /// address, the new name of a server whose former entry had a record, or
  /// a server restored from a Trash record that kept its recorded address.
  ///
  /// - Parameters:
  ///   - entry: The new entry.
  ///   - change: The entries before and after the write.
  ///   - recorded: The recorded entries before the write.
  /// - Returns: `true` when the write records the entry.
  private static func recordsNewEntry(
    _ entry: SecretAddressEntry, change: Change, recorded: Set<SecretAddressEntry>
  ) -> Bool {
    guard entry.kind == .mcpServer,
      let server = change.serversAfter.first(where: { $0.name == entry.name })
    else {
      return true
    }
    let namesAfter = Set(change.serversAfter.map(\.name))
    let renamed = change.serversBefore.filter { !namesAfter.contains($0.name) }
      .filter { $0.hasSamePlace(as: server) }
    let idsAfter = Set(change.trashAfter.map(\.id))
    let restored = change.trashBefore.filter { !idsAfter.contains($0.id) }
      .filter { $0.server.name == server.name && $0.server.hasSamePlace(as: server) }
    guard !renamed.isEmpty || !restored.isEmpty else {
      return true
    }
    let renamedRecorded = change.before.contains { old in
      recorded.contains(old) && renamed.contains { $0.name == old.name }
    }
    let restoredRecorded = restored.compactMap(entry(of:)).contains { recorded.contains($0) }
    return renamedRecorded || restoredRecorded
  }

  /// The key paths of the address keys and the secret keys of an entry: a
  /// write at one of them, or inside one, confirms the entry. An MCP server
  /// is an item of a list, so a write names none of its keys.
  ///
  /// - Parameter entry: The entry.
  /// - Returns: The key paths.
  private static func addressKeyPaths(of entry: SecretAddressEntry) -> [[String]] {
    switch entry.kind {
    case .mcpServer:
      []
    case .webAPIKey, .clusterItem:
      [entry.keyPath.components(separatedBy: LoadedConfiguration.keyPathSeparator)]
    case .cluster:
      ClusterConfiguration.addressKeys.map { [ClusterConfiguration.sectionKey, $0.stringValue] }
    }
  }
}
