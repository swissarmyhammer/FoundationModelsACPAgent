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
/// - A free item of a secret key of the cluster is recorded only by a write
///   that names that key, or by a write of the `cluster` section that
///   changes the reference of the key. A write of another key never records
///   it, also when the write ends the sharing of the item and so gives the
///   key an entry for the first time.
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
///
/// A write never records a key path that two entries have, before or after
/// the write: two MCP servers with one name, or two records of the Trash
/// with one ID.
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

    /// The item of each secret key of the `cluster` section before the
    /// write, by the dotted key path of the key.
    let clusterItemsBefore: [String: String]

    /// The item of each secret key of the `cluster` section after the
    /// write, by the dotted key path of the key.
    let clusterItemsAfter: [String: String]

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
    let repeated = change.before.repeatedKeyPaths.union(change.after.repeatedKeyPaths)
    // The record of a name that two servers have tells nothing of either one.
    let trusted = recorded.filter { !repeated.contains($0.keyPath) }
    let live = change.after.filter { entry in
      !repeated.contains(entry.keyPath)
        && records(entry, change: change, at: keyPath, recorded: trusted)
    }
    let trashed = removed(from: change.trashEntriesAfter, in: change.trashEntriesBefore)
      .filter { trashEntry in
        change.before.contains { old in
          trusted.contains(old) && old.name.hasSameBytes(as: trashEntry.name)
            && !change.after.contains { $0.isSameEntry(as: old) }
        }
      }
      .withUniqueKeyPaths
    return Self(
      written: live + trashed,
      dropped: removed(from: change.before, in: change.after)
        + removed(from: change.trashEntriesBefore, in: change.trashEntriesAfter))
  }

  /// Tells if a person write records one entry of the merged settings
  /// after the write, by the rule of its kind.
  ///
  /// - Parameters:
  ///   - entry: The entry after the write.
  ///   - change: The entries before and after the write.
  ///   - keyPath: The key path of the write.
  ///   - recorded: The recorded entries before the write.
  /// - Returns: `true` when the write records the entry.
  private static func records(
    _ entry: SecretAddressEntry, change: Change, at keyPath: [String],
    recorded: Set<SecretAddressEntry>
  ) -> Bool {
    let old = change.before.first { $0.isSameEntry(as: entry) }
    switch entry.kind {
    case .cluster:
      return recordsCluster(entry, old: old, at: keyPath)
    case .clusterItem:
      return recordsClusterItem(entry, change: change, at: keyPath)
    case .mcpServer, .webAPIKey:
      guard let old else {
        return recordsNewEntry(entry, change: change, recorded: recorded)
      }
      return old != entry || names(keyPath, aKeyOf: entry)
    }
  }

  /// Tells if a person write records the free item of a secret key of the
  /// cluster: only a write that names the key, or a write of the `cluster`
  /// section that changes the reference of the key. An entry that is new
  /// because another key let go of the item is not recorded.
  ///
  /// - Parameters:
  ///   - entry: The entry of the item after the write.
  ///   - change: The entries before and after the write.
  ///   - keyPath: The key path of the write.
  /// - Returns: `true` when the write records the item.
  private static func recordsClusterItem(
    _ entry: SecretAddressEntry, change: Change, at keyPath: [String]
  ) -> Bool {
    if names(keyPath, aKeyOf: entry) {
      return true
    }
    return keyPath == [ClusterConfiguration.sectionKey]
      && change.clusterItemsBefore[entry.keyPath] != change.clusterItemsAfter[entry.keyPath]
  }

  /// Tells if the key path of a write is an address key or a secret key of
  /// an entry, or inside one.
  ///
  /// - Parameters:
  ///   - keyPath: The key path of the write.
  ///   - entry: The entry.
  /// - Returns: `true` when the write names such a key.
  private static func names(_ keyPath: [String], aKeyOf entry: SecretAddressEntry) -> Bool {
    addressKeyPaths(of: entry).contains { keyPath.starts(with: $0) }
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
    if names(keyPath, aKeyOf: entry) {
      return true
    }
    return [ClusterConfiguration.sectionKey].starts(with: keyPath) && old != entry
  }

  /// Tells if a person write records a new entry of an MCP server or a web
  /// API key: an entry with no former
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
      .filter { $0.hasEquivalentPlace(as: server) }
    let idsAfter = Set(change.trashAfter.map(\.id))
    let restored = change.trashBefore.filter { !idsAfter.contains($0.id) }
      .filter { $0.server.name == server.name && $0.server.hasEquivalentPlace(as: server) }
    guard !renamed.isEmpty || !restored.isEmpty else {
      return true
    }
    let renamedRecorded = change.before.contains { old in
      recorded.contains(old) && renamed.contains { $0.name.hasSameBytes(as: old.name) }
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
