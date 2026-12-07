import Foundation
import FoundationModelsExtras
import FoundationModelsSkills

/// The storage port of the marketplace registry of
/// FoundationModelsMarketplaces (`MarketplaceSourceStorage`) over the settings of the agent: the list
/// `tools.marketplaces` of ONE level (D190): the USER level, or the project
/// level of one working directory. The host makes one value for each level, and
/// `FolderMarketplaceStore` selects the list in force.
///
/// The registry changes one marketplace at a time and keeps the list
/// consistent; this port reads and writes the whole list. A write goes
/// through the settings store, thus it passes the schema check, it keeps the
/// template constructs of the file, and the store logs one change of the
/// list.
///
/// A child agent run cannot change the list: a save and a reset from it
/// throw ``MarketplaceChangeRefusal/childRun`` (D193).
///
/// With no list in the settings, a load of the USER level gives
/// ``ToolsConfiguration/defaultMarketplaces``, the list that a session reads, and
/// a load of a project level gives no source. ``storedSources()`` tells a level
/// that has no list from a level with an empty list. A reset removes the list.
struct SettingsMarketplaceSourceStorage: MarketplaceSourceStorage {
  /// The key path of the list.
  static let keyPath = MarketplacesSettingKey.keyPath

  /// The text of the refusal of a change from a child agent run.
  static let childRunRefusal =
    "A child agent run cannot change the marketplace list: it is configuration of the user. "
    + "Use `list marketplaces` or `show marketplace` to read it, and ask the user or the parent "
    + "session to change it."

  /// The settings store of the agent.
  let store: SettingsStore

  /// The level of the list.
  var level: SettingsLevel = .user

  /// Tells if the call runs in a child agent run: a tool call whose session
  /// has a parent session. A test gives its own answer.
  var isChildRun: @Sendable () -> Bool = ChildAgentRun.isCurrent

  /// The sources of the list in the file of ``level``, with no merge.
  ///
  /// - Returns: The sources, `nil` when the file has no list, or none for an
  ///   empty list.
  /// - Throws: What the store throws for the file, or the decode error of the
  ///   list.
  func storedSources() async throws -> [MarketplaceSource]? {
    try await store.storedValue(at: Self.keyPath, level: level)?.decoded()
  }

  /// The sources of the list of ``level``, in their stored order. With no list
  /// at the USER level, the list of the defaults layer or the default list
  /// applies. With no list at a project level, there is no source.
  ///
  /// - Returns: The sources.
  /// - Throws: What the store throws for the user file, or the decode
  ///   error of the list.
  func loadSources() async throws -> [MarketplaceSource] {
    guard level == .user else {
      return try await storedSources() ?? []
    }
    guard let setting = try await store.value(at: Self.keyPath, cwd: nil) else {
      return ToolsConfiguration.defaultMarketplaces
    }
    return try setting.value.decoded()
  }

  /// Writes the sources to `tools.marketplaces` at ``level``.
  ///
  /// - Parameter sources: The sources, in order.
  /// - Throws: What ``SettingsStore/set(_:at:level:keepsMarketplaces:)`` throws.
  func saveSources(_ sources: [MarketplaceSource]) async throws {
    try refuseChildRun()
    try await store.set(
      .array(sources.map(\.yamlValue)), at: Self.keyPath, level: level, keepsMarketplaces: false)
  }

  /// Removes `tools.marketplaces` from ``level``, and gives the list that the
  /// level has after that (``loadSources()``). `FolderMarketplaceStore` then
  /// selects the USER list for a folder that has no project list.
  ///
  /// - Returns: The list after the reset.
  /// - Throws: What ``SettingsStore/clear(at:level:keepsMarketplaces:)`` throws, or the load
  ///   error of the list.
  func resetSources() async throws -> [MarketplaceSource] {
    try refuseChildRun()
    try await store.clear(at: Self.keyPath, level: level, keepsMarketplaces: false)
    return try await loadSources()
  }
}

extension SettingsMarketplaceSourceStorage {
  /// Refuses a change from a child agent run (D193). The marketplace list
  /// is configuration of the user, as the MCP servers are, and a child run
  /// has no `mcpServers` tool either. The read operations still work.
  ///
  /// The `marketplaces` endpoint refuses such a change before it calls this
  /// port. This check is for each other caller of the registry.
  ///
  /// - Throws: ``MarketplaceChangeRefusal/childRun`` in a child run.
  func refuseChildRun() throws {
    if isChildRun() {
      throw MarketplaceChangeRefusal.childRun
    }
  }
}

/// Why the agent refused a change of the marketplace list.
enum MarketplaceChangeRefusal: Error, Equatable, LocalizedError, CustomStringConvertible {
  /// The change came from a child agent run.
  case childRun

  /// The corrective text for the model.
  var errorDescription: String? {
    SettingsMarketplaceSourceStorage.childRunRefusal
  }

  /// The corrective text for the model.
  var description: String {
    SettingsMarketplaceSourceStorage.childRunRefusal
  }
}

extension MarketplaceSource {
  /// The source in the YAML form of one entry of
  /// `tools.marketplaces`. An optional field is written only when it
  /// has a value; `select` only when it is not `all`, and `autoUpdate` and
  /// `enabled` only when they are off.
  var yamlValue: YAMLValue {
    var fields: [String: YAMLValue] = ["url": .string(url)]
    let optional: [(String, String?)] = [("ref", ref), ("sha", sha), ("path", path), ("alias", alias)]
    for (key, value) in optional {
      if let value {
        fields[key] = .string(value)
      }
    }
    if case .skills(let names) = select {
      fields["select"] = .dictionary(["skills": .array(names.map(YAMLValue.string))])
    }
    for (key, isOn) in [("autoUpdate", autoUpdate), ("enabled", enabled)] where !isOn {
      fields[key] = .bool(false)
    }
    return .dictionary(fields)
  }
}
