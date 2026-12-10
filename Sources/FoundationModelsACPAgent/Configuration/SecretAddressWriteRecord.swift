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
/// changes or confirms an address key or a secret key of that entry:
///
/// - An entry whose address the write changes.
/// - An entry whose address key or secret key the write names, such as
///   `tools.web.apiKeys.tavily` or `cluster.hosts`: the app writes the key
///   when the person enters the secret again. A write of `cluster.enabled`
///   or `cluster.policy`, or of a whole section that changes no address,
///   records nothing.
/// - A new entry that no entry before had the address of (a server that the
///   person adds).
///
/// A new MCP server with the address of a server that the write removed (a
/// rename), or of a server of the Trash (a restore), gets a record only
/// when the server before it had a record for that address. A restore
/// keeps the record of its name when that record holds its address. A
/// person who removes an entry keeps its record, so that a restore finds
/// it.
struct SecretAddressWriteRecord: Equatable {
  /// The entries that the write records, with their addresses now.
  let written: [SecretAddressEntry]

  /// The entries whose record the write drops.
  let dropped: [SecretAddressEntry]

  /// The entries of one level before and after one write, and the MCP
  /// servers of the merged settings before and after it.
  struct Change {
    /// The entries of the level of the write before the write.
    let before: [SecretAddressEntry]

    /// The entries of the level of the write after the write.
    let after: [SecretAddressEntry]

    /// The servers of the merged `tools.mcp` list before the write.
    let serversBefore: [MCPServerConfiguration]

    /// The servers of the merged `tools.mcp` list after the write.
    let serversAfter: [MCPServerConfiguration]

    /// The servers of the records of the Trash of the level before the
    /// write.
    let trashedBefore: [MCPServerConfiguration]
  }

  /// The change of a write with no person: no record, and the record of
  /// each entry that the write adds, changes or removes is dropped.
  ///
  /// - Parameter change: The entries before and after the write.
  /// - Returns: The change of the record.
  static func ofOtherWrite(_ change: Change) -> Self {
    let changed = change.after.filter { !change.before.contains($0) }
    let removed = change.before.filter { entry in
      !change.after.contains { $0.isSameEntry(as: entry) }
    }
    return Self(written: [], dropped: changed + removed)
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
    let written = change.after.filter { entry in
      guard let old = change.before.first(where: { $0.isSameEntry(as: entry) }) else {
        return recordsNewEntry(entry, change: change, recorded: recorded)
      }
      return old != entry || addressKeyPaths(of: entry).contains { keyPath.starts(with: $0) }
    }
    return Self(written: written, dropped: [])
  }

  /// Tells if a person write records a new entry: an entry with no former
  /// address, or the new name of a server whose former entry had a
  /// record.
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
    let formers = (change.serversBefore.filter { !namesAfter.contains($0.name) }
      + change.trashedBefore).filter { $0.hasSamePlace(as: server) }
    guard !formers.isEmpty else {
      return true
    }
    return change.before.contains { old in
      recorded.contains(old) && formers.contains { $0.name == old.name }
    }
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
    case .webAPIKey:
      [entry.keyPath.components(separatedBy: LoadedConfiguration.keyPathSeparator)]
    case .cluster:
      ClusterConfiguration.addressKeys.map { [ClusterConfiguration.sectionKey, $0.stringValue] }
    }
  }
}
