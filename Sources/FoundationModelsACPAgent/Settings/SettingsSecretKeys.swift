import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool

/// The keys of the configuration whose value is a secret, and the rules of
/// the `settings` engine for them (ACPA-17, ACPA-18, D101).
///
/// A secret key holds only a `keychain:<name>` reference
/// (``ConfiguredSecret/referencePrefix``), or a `null` that clears it. The
/// value of the reference stays in the ``SecretStore`` of the agent. Thus no
/// value goes through the `settings` endpoint or ``SettingsTool``: a change
/// that gives a literal value for a secret key is refused, and a read shows
/// a literal that a file holds as ``ConfiguredSecret/redactedForm``.
///
/// The secret keys are each key of `tools.web.apiKeys`, each key of the
/// `headers` and of the `env` of each MCP server in the `tools.mcp` list and
/// in the records of its Trash (`tools.mcpTrash`), and the three passwords of
/// the `cluster` section: `cluster.password`, `cluster.adminPassword` and
/// `cluster.sshKeyPassphrase`. Each one is a ``ConfiguredSecret`` of the
/// configuration, and its section declares it next to its coding keys. An `env` value can hold a
/// token, thus it is a secret key of the endpoint (card ^42v3rrv): a read
/// shows a literal `env` value, such as `PATH`, as the redacted form, and a
/// change writes only a reference. The codec of the configuration still
/// keeps a literal `env` value that a file holds (``MCPServerConfiguration``).
/// Thus a person writes an MCP server with a plain `env` value through the
/// `mcpServers` endpoint, not as a whole `tools.mcp` list through the
/// `settings` endpoint: a read of the list gives each `env` value as the
/// redacted form, and a write of that form is refused.
///
/// Each secret key of the live configuration names only its own Keychain
/// item (``SecretItemName``, card ^42v3rrv): ``otherItemSlots(addedBy:to:)``
/// finds a reference to the item of another key that a write adds. A record
/// of the Trash is never loaded or connected, and its items move with it
/// (``SettingsMCPServerStorage``), thus it has no own-item rule.
enum SettingsSecretKeys {
  /// One secret key inside a settings value.
  struct Slot: Equatable, Sendable {
    /// The dotted key path of the secret key from the root. The name of
    /// an MCP server stands in place of its index in the `tools.mcp`
    /// list, the same as in a configuration warning.
    let keyPath: String

    /// The value of the secret key.
    let value: YAMLValue

    /// `true` when the key has the own-item rule: a reference of the key
    /// can name only ``ownItem``.
    let checksOwnItem: Bool

    /// The one Keychain item that a reference of the key can name
    /// (``SecretItemName``), or `nil` when the key can name no item, for
    /// example a web API key whose name is not a provider.
    let ownItem: String?

    /// `true` when ``value`` is a reference that names an item that is not
    /// ``ownItem``. A key with no own-item rule has no such reference.
    var namesOtherItem: Bool {
      guard checksOwnItem, let referenceName else {
        return false
      }
      return SecretItemName.namesOtherItem(referenceName, ownItem: ownItem)
    }

    /// `true` when a write that is not a person's cannot give ``value``: the
    /// key is a secret key of the `cluster` section
    /// (``SecretItemName/modelOwnItemKeyPaths``), and ``value`` is a
    /// reference to another item than ``ownItem``.
    var refusesModelReference: Bool {
      guard SecretItemName.modelOwnItemKeyPaths.contains(keyPath), let referenceName else {
        return false
      }
      return ownItem.map { !referenceName.hasSameBytes(as: $0) } ?? true
    }

    /// The key path and the reference name of the slot, which tell two
    /// references apart.
    var identity: [[UInt8]] {
      [keyPath.exactBytes, (referenceName ?? "").exactBytes]
    }

    /// The reference name of ``value``: the `<name>` part of
    /// `keychain:<name>`, or `nil` when the value is not a reference.
    var referenceName: String? {
      SettingsSecretKeys.referenceName(of: value)
    }

    /// `true` when ``value`` holds no secret value: a `keychain:<name>`
    /// reference, or a `null` that clears the key. A read shows such a
    /// value, and a change can write it. Each other value is a literal.
    var holdsNoSecretValue: Bool {
      referenceName != nil || value == .null
    }
  }

  /// One step of the path of a secret key from the root.
  private enum Step {
    /// The key with this name.
    case key(String)

    /// Each key of a mapping.
    case anyKey

    /// Each item of a list.
    case anyItem
  }

  /// The path of a group of secret keys from the root, and the rule of the
  /// own item of each key of the group.
  private struct Path: Sendable {
    /// The steps from the root to each secret key.
    let steps: [Step]

    /// Gives the own item of one secret key from the dotted key path of the
    /// key, split into its keys. `nil` for a group with no own-item rule.
    let ownItem: (@Sendable ([String]) -> String?)?
  }

  /// The steps from the root to the `tools.mcp` list.
  private static let mcpListSteps: [Step] = [
    .key(AgentConfiguration.CodingKeys.tools.stringValue),
    .key(ToolsConfiguration.CodingKeys.mcp.stringValue),
  ]

  /// The steps from the root to a server of a record of the Trash of the
  /// `tools.mcp` list.
  private static let mcpTrashServerSteps: [Step] = [
    .key(AgentConfiguration.CodingKeys.tools.stringValue),
    .key(ToolsConfiguration.CodingKeys.mcpTrash.stringValue),
    .anyItem,
    .key(SettingsMCPServerStorage.trashRecordItemKey),
  ]

  /// The paths of the secret keys from the root. Each section declares its own secret keys next
  /// to its coding keys (``WebToolOptions/secretMapKeys``,
  /// ``MCPServerConfiguration/secretMapKeys`` and ``ClusterConfiguration/secretKeys``); a test
  /// fails when a ``ConfiguredSecret`` field of the configuration is not one of them.
  private static let paths: [Path] =
    WebToolOptions.secretMapKeys.map { mapKey in
      Path(
        steps: [
          .key(AgentConfiguration.CodingKeys.tools.stringValue),
          .key(ToolsConfiguration.CodingKeys.web.stringValue),
          .key(mapKey.stringValue),
          .anyKey,
        ],
        ownItem: { keys in
          keys.last.flatMap(WebAPIKeyName.init(rawValue:)).map(SecretItemName.webAPIKey)
        })
    }
    + mcpMaps.flatMap { map in
      [
        Path(steps: mcpListSteps + [.anyItem, .key(map.key.stringValue), .anyKey]) { keys in
          mcpOwnItem(of: keys, map.secretKey)
        },
        Path(steps: mcpTrashServerSteps + [.key(map.key.stringValue), .anyKey], ownItem: nil),
      ]
    }
    + ClusterConfiguration.secretKeys.map { key in
      Path(
        steps: [.key(AgentConfiguration.CodingKeys.cluster.stringValue), .key(key.stringValue)],
        ownItem: { _ in SecretItemName.cluster(key) })
    }

  /// The maps of an MCP server whose values are secret keys, and the kind
  /// of the secret of each one.
  private static let mcpMaps:
    [(key: MCPServerConfiguration.CodingKeys, secretKey: @Sendable (String) -> MCPSecretKey)] =
      MCPServerConfiguration.secretMapKeys.map { key in
        (key, mcpSecretKind(ofMap: key))
      }

  /// The kind of the secret of each key of a secret map of an MCP server.
  ///
  /// - Parameter key: A key of ``MCPServerConfiguration/secretMapKeys``.
  /// - Returns: Makes the kind of the secret from the key of the map.
  private static func mcpSecretKind(
    ofMap key: MCPServerConfiguration.CodingKeys
  ) -> @Sendable (String) -> MCPSecretKey {
    switch key {
    case .headers: MCPSecretKey.header
    case .env: MCPSecretKey.env
    case .name, .command, .args, .url, .enabled, .tags:
      preconditionFailure("The key \(key.stringValue) of an MCP server is no secret map.")
    }
  }

  /// The own item of one header or env value of a server of the `tools.mcp`
  /// list.
  ///
  /// - Parameters:
  ///   - keys: The keys of the dotted key path: `tools`, `mcp`, the name of
  ///     the server, the map and the key of the map.
  ///   - secretKey: Makes the kind of the secret from the key of the map.
  /// - Returns: The item, or `nil` when the key path is not that shape or
  ///   the server owns no item.
  private static func mcpOwnItem(of keys: [String], _ secretKey: (String) -> MCPSecretKey)
    -> String?
  {
    let serverIndex = mcpListSteps.count
    guard keys.count == serverIndex + mcpKeysBelowList, let name = keys.last else {
      return nil
    }
    return SecretItemName.mcpServerOwnItem(keys[serverIndex], secretKey(name))
  }

  /// The number of keys of the key path of an MCP secret below the
  /// `tools.mcp` list: the name of the server, the map (`headers` or `env`)
  /// and the key of the map.
  private static let mcpKeysBelowList = 3

  /// The paths of the `args` lists of the MCP servers of the live list and
  /// of the Trash. An argument is not a secret key, but it can hold a token,
  /// thus a settings read redacts it (D100 (d)). A write keeps it as it is.
  private static let argumentPaths: [Path] = [mcpListSteps + [.anyItem], mcpTrashServerSteps]
    .map { server in
      Path(
        steps: server + [.key(MCPServerConfiguration.CodingKeys.args.stringValue), .anyItem],
        ownItem: nil)
    }

  /// The key of an MCP server entry that names the server.
  private static let serverNameKey = MCPServerConfiguration.CodingKeys.name.stringValue

  // MARK: - Reads

  /// Gives each secret key inside a value.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - keyPath: The key path of `value` from the root.
  /// - Returns: The secret keys, in the order of the paths and then of the
  ///   sorted keys and the list items.
  static func slots(in value: YAMLValue, at keyPath: [String]) -> [Slot] {
    var slots: [Slot] = []
    _ = mapping(value, at: keyPath) { slot in
      slots.append(slot)
      return slot.value
    }
    return slots
  }

  /// Gives a value with each secret key that holds a literal replaced by
  /// ``ConfiguredSecret/redactedForm``. A reference and a `null` stay
  /// (``Slot/holdsNoSecretValue``), the same rule as
  /// ``requireReferences(in:at:)``. Each argument of an MCP server is
  /// replaced too, because it can hold a token.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - keyPath: The key path of `value` from the root.
  /// - Returns: The value that a read can show.
  static func redacted(_ value: YAMLValue, at keyPath: [String]) -> YAMLValue {
    let secretsRedacted = mapping(value, at: keyPath) { slot in
      slot.holdsNoSecretValue ? slot.value : .string(ConfiguredSecret.redactedForm)
    }
    return mapping(secretsRedacted, at: keyPath, over: argumentPaths) { _ in
      .string(ConfiguredSecret.redactedForm)
    }
  }

  /// Checks that each secret key inside a value is a `keychain:<name>`
  /// reference or a `null` (``Slot/holdsNoSecretValue``), the same rule as
  /// ``redacted(_:at:)``. A `null` clears the key and holds no secret
  /// value, thus a change can write it.
  ///
  /// - Parameters:
  ///   - value: The value that a change writes.
  ///   - keyPath: The key path of `value` from the root.
  /// - Throws: ``SettingsGraphError/secretNeedsReference(keyPath:)`` for the
  ///   first secret key that holds a literal. The error names the key, and
  ///   not the value.
  static func requireReferences(in value: YAMLValue, at keyPath: [String]) throws {
    let literal = slots(in: value, at: keyPath).first { slot in !slot.holdsNoSecretValue }
    if let literal {
      throw SettingsGraphError.secretNeedsReference(keyPath: literal.keyPath)
    }
  }

  /// Gives each secret key of a tree after a write that holds a reference
  /// that the tree before the write did not hold at the same key. A
  /// reference that a file holds already is not a fault of the write: the
  /// configuration load does not resolve a reference that breaks a rule.
  ///
  /// - Parameters:
  ///   - before: The tree of the level before the write.
  ///   - after: The tree of the level after the write.
  /// - Returns: The secret keys whose reference the write adds or changes.
  static func addedReferenceSlots(addedBy before: YAMLValue, to after: YAMLValue) -> [Slot] {
    let old = Set(slots(in: before, at: []).filter { $0.referenceName != nil }.map(\.identity))
    return slots(in: after, at: []).filter { slot in
      slot.referenceName != nil && !old.contains(slot.identity)
    }
  }

  /// Gives each item that two or more secret keys of a tree name (card
  /// ^42v3rrv). Such an item is refused for each key that names it: a key
  /// that a model or a file points at a new host could otherwise send the
  /// secret of the other key there. A record of the Trash is not a key of
  /// the configuration, thus it does not count.
  ///
  /// - Parameter root: The tree from the root.
  /// - Returns: The names of the shared items.
  static func sharedReferenceNames(in root: YAMLValue) -> Set<String> {
    slots(in: root, at: []).filter(\.checksOwnItem).compactMap(\.referenceName).repeatedElements
  }

  /// Gives the dotted key path of another secret key of a tree that names a
  /// shared item (``sharedReferenceNames(in:)``), for the error that names
  /// the two keys.
  ///
  /// - Parameters:
  ///   - name: The name of the shared item.
  ///   - slot: The secret key of the change that names the item.
  ///   - root: The tree from the root.
  /// - Returns: The key path of the first other key that names the item.
  ///   When each key that names it has the key path of `slot` (two MCP
  ///   servers with the same name), it is the key path of `slot`.
  static func otherKeyPath(naming name: String, besides slot: Slot, in root: YAMLValue) -> String {
    let namingKeyPaths = slots(in: root, at: []).filter(\.checksOwnItem)
      .filter { $0.referenceName == name }.map(\.keyPath)
    return namingKeyPaths.first { $0 != slot.keyPath } ?? slot.keyPath
  }

  /// Gives the reference name of a value.
  ///
  /// - Parameter value: The value of a secret key.
  /// - Returns: The `<name>` part of `keychain:<name>`, or `nil` when the
  ///   value is not a string with the prefix and a name.
  static func referenceName(of value: YAMLValue) -> String? {
    guard case .string(let text) = value, text.hasPrefix(ConfiguredSecret.referencePrefix) else {
      return nil
    }
    let name = String(text.dropFirst(ConfiguredSecret.referencePrefix.count))
    return name.isEmpty ? nil : name
  }

  // MARK: - The walk

  /// Gives a value with each key of a group of paths inside it changed by
  /// `transform`.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - keyPath: The key path of `value` from the root.
  ///   - walkedPaths: The paths to the keys: the secret keys by default.
  ///   - transform: Gives the new value of one key.
  /// - Returns: The changed value.
  /// - Throws: What `transform` throws.
  private static func mapping(
    _ value: YAMLValue, at keyPath: [String], over walkedPaths: [Path] = paths,
    _ transform: (Slot) throws -> YAMLValue
  ) rethrows -> YAMLValue {
    try walkedPaths.reduce(value) { changed, path in
      guard let rest = remainder(of: path.steps, after: keyPath) else {
        return changed
      }
      return try walk(changed, steps: rest[...], dotted: keyPath, ownItem: path.ownItem, transform)
    }
  }

  /// Gives the steps of a path that come after a key path.
  ///
  /// - Parameters:
  ///   - path: The path of a secret key.
  ///   - keyPath: The key path of a value.
  /// - Returns: The steps after `keyPath`, or `nil` when `keyPath` is not on
  ///   the path. A key path goes through mappings only, thus it is not on a
  ///   path where the path goes into a list item.
  private static func remainder(of path: [Step], after keyPath: [String]) -> [Step]? {
    guard keyPath.count <= path.count else {
      return nil
    }
    let matches = zip(path, keyPath).allSatisfy { step, key in
      switch step {
      case .key(let name):
        name == key
      case .anyKey:
        true
      case .anyItem:
        false
      }
    }
    return matches ? Array(path.dropFirst(keyPath.count)) : nil
  }

  /// Changes each secret key below one value.
  ///
  /// - Parameters:
  ///   - value: The value.
  ///   - steps: The steps of the path from `value` to a secret key.
  ///   - dotted: The keys from the root to `value`, for the key path of a
  ///     slot.
  ///   - ownItem: The own-item rule of the path, or `nil` for none.
  ///   - transform: Gives the new value of one secret key.
  /// - Returns: The changed value.
  /// - Throws: What `transform` throws.
  private static func walk(
    _ value: YAMLValue, steps: ArraySlice<Step>, dotted: [String],
    ownItem: (@Sendable ([String]) -> String?)?, _ transform: (Slot) throws -> YAMLValue
  ) rethrows -> YAMLValue {
    guard let step = steps.first else {
      return try transform(
        Slot(
          keyPath: dotted.joined(separator: LoadedConfiguration.keyPathSeparator), value: value,
          checksOwnItem: ownItem != nil, ownItem: ownItem.flatMap { rule in rule(dotted) }))
    }
    let rest = steps.dropFirst()
    switch (step, value) {
    case (.key(let name), .dictionary(var keys)):
      guard let child = keys[name] else {
        return value
      }
      keys[name] = try walk(
        child, steps: rest, dotted: dotted + [name], ownItem: ownItem, transform)
      return .dictionary(keys)
    case (.anyKey, .dictionary(let keys)):
      return .dictionary(
        try keys.mapValuesWithKeys { key, child in
          try walk(child, steps: rest, dotted: dotted + [key], ownItem: ownItem, transform)
        })
    case (.anyItem, .array(let items)):
      return .array(
        try items.enumerated().map { index, item in
          try walk(
            item, steps: rest, dotted: dotted + [itemName(of: item, at: index)], ownItem: ownItem,
            transform)
        })
    default:
      return value
    }
  }

  /// Gives the name of one item of the `tools.mcp` list for a key path.
  ///
  /// - Parameters:
  ///   - item: The item.
  ///   - index: The index of the item in the list.
  /// - Returns: The `name` of the server, or the index when the item has no
  ///   name.
  private static func itemName(of item: YAMLValue, at index: Int) -> String {
    guard case .dictionary(let keys) = item, case .string(let name)? = keys[serverNameKey] else {
      return String(index)
    }
    return name
  }
}

extension Dictionary where Key == String {
  /// Gives this dictionary with each value changed by a function that also
  /// reads the key. The function gets the keys in sorted order, thus a
  /// function with a side effect sees the same order each time.
  ///
  /// - Parameter transform: Gives the new value of one key.
  /// - Returns: The changed dictionary.
  /// - Throws: What `transform` throws.
  fileprivate func mapValuesWithKeys<NewValue>(
    _ transform: (String, Value) throws -> NewValue
  ) rethrows -> [String: NewValue] {
    [String: NewValue](
      uniqueKeysWithValues: try sorted { $0.key < $1.key }.map { key, value in
        (key, try transform(key, value))
      })
  }
}
