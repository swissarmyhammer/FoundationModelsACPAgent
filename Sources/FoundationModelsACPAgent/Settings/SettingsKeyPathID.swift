import FoundationModelsExtras

/// The id of a setting in the group `settings`: its dotted key path, for
/// example `compaction.trigger`, the form that the messages of the settings
/// use.
enum SettingsKeyPathID {
  /// The text that joins the keys of a key path.
  static let separator: Character = "."

  /// The key path of an id.
  ///
  /// - Parameter id: The id, for example `compaction.trigger`.
  /// - Returns: The keys, from the root.
  /// - Throws: ``SettingsGraphError/invalidKeyPath(detail:)`` for an empty id
  ///   or an id with an empty key.
  static func keyPath(of id: ToolkitID) throws -> [String] {
    let keys = id.text.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
    guard !keys.contains(where: \.isEmpty) else {
      throw SettingsGraphError.invalidKeyPath(
        detail: "the id \"\(id.text)\" is not a dotted key path, for example compaction.trigger")
    }
    return keys
  }
}
