import FoundationModelsExtras

/// The key of the marketplace list in `config.yaml`: `tools.marketplaces`,
/// and its old name `tools.skills.marketplaces`.
///
/// The old key stays as an alias. Each reader of the settings puts the list of
/// the old key at the new key of the same layer before it merges the layers
/// (``resolving(_:)``). Thus the list of a higher layer wins over the list of a
/// lower layer, with each of the two keys in each layer. A layer that has the
/// two keys uses the new key, and the load gives a
/// ``ConfigurationWarning/replacedKey(keyPath:newKeyPath:layer:)`` warning. A
/// layer that has only the old key gives no warning in the load, and one in the
/// doctor (``OldMarketplacesKeyCheck``).
///
/// The text of a file changes only with a write of the list: the write goes to
/// the new key, and it removes the old key from the file of its level.
enum MarketplacesSettingKey {
  /// The key path of the list.
  static let keyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue,
    ToolsConfiguration.CodingKeys.marketplaces.stringValue,
  ]

  /// The key path of the Trash of the list (card ^xpkx32w): the records of
  /// `TrashStorage`, beside the list.
  static let trashKeyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue,
    ToolsConfiguration.CodingKeys.marketplacesTrash.stringValue,
  ]

  /// The old key path of the list.
  static let oldKeyPath = [
    AgentConfiguration.CodingKeys.tools.stringValue, ToolsConfiguration.skillsKey,
    ToolsConfiguration.CodingKeys.marketplaces.stringValue,
  ]

  /// Gives the key path that a read or a write of a key path uses.
  ///
  /// - Parameter requested: The key path of the caller.
  /// - Returns: The same path below ``keyPath`` for a path at or below
  ///   ``oldKeyPath``, and `requested` for each other path.
  static func canonical(_ requested: [String]) -> [String] {
    requested.starts(with: oldKeyPath)
      ? keyPath + requested.dropFirst(oldKeyPath.count) : requested
  }

  /// The marketplace list that one layer stores at each key, also a list that
  /// does not apply because the layer has the two keys.
  ///
  /// - Parameter root: The tree of the layer.
  /// - Returns: The list of the new key and the list of the old key. A list is
  ///   `nil` when the layer does not have its key.
  static func storedLists(in root: YAMLValue) -> [YAMLValue?] {
    [keyPath, oldKeyPath].map { root.value(at: $0) }
  }

  /// Tells if a change of a key path can change the list: the key of the list,
  /// its old key, a key below them, or a parent of them.
  ///
  /// - Parameter changed: The key path of the change.
  /// - Returns: `true` when the change can change the list.
  static func isRelated(_ changed: [String]) -> Bool {
    [keyPath, oldKeyPath].contains { $0.starts(with: changed) || changed.starts(with: $0) }
  }

  /// Puts the list of the old key of one layer at the new key.
  ///
  /// - Parameter root: The tree of the layer.
  /// - Returns: The tree with no old key, and `true` when the layer has the
  ///   two keys. Then the list of the new key stays, and the list of the old
  ///   key goes. A `tools.skills` mapping with no other key goes too.
  static func resolving(_ root: YAMLValue) -> (root: YAMLValue, hasBothKeys: Bool) {
    let toolsKey = keyPath[0]
    let listKey = keyPath[1]
    guard case .dictionary(var sections) = root, case .dictionary(var tools)? = sections[toolsKey],
      case .dictionary(var skills)? = tools[ToolsConfiguration.skillsKey],
      let oldList = skills.removeValue(forKey: listKey)
    else {
      return (root: root, hasBothKeys: false)
    }
    tools[ToolsConfiguration.skillsKey] = skills.isEmpty ? nil : .dictionary(skills)
    let hasBothKeys = tools[listKey] != nil
    if !hasBothKeys {
      tools[listKey] = oldList
    }
    sections[toolsKey] = .dictionary(tools)
    return (root: .dictionary(sections), hasBothKeys: hasBothKeys)
  }
}
