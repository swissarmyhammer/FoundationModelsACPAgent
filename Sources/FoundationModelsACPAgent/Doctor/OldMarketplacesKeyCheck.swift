import Foundation
import FoundationModelsExtras

/// The finding of a `config.yaml` that has the marketplace list only at the old
/// name of its key (``MarketplacesSettingKey``).
///
/// The old name still works, thus a load gives no warning for it. Only the
/// doctor tells a person to move the list.
///
/// A file that has the two names gives no finding here: the load gives its
/// ``ConfigurationWarning/replacedKey(keyPath:newKeyPath:layer:)`` warning, and
/// ``ConfigurationDoctor`` shows it. Thus one file gives one finding.
enum OldMarketplacesKeyCheck {
  /// The name of the finding.
  private static let checkName = "the key of the marketplaces"

  /// The findings of the layers of a stack.
  ///
  /// - Parameters:
  ///   - stack: The configuration stack.
  ///   - category: The group that the findings belong to.
  /// - Returns: One finding with the ``HealthStatus/warning`` status for each
  ///   file that has only the old key, lowest precedence first.
  static func checks(of stack: DotfolderStack, category: String) -> [HealthCheck] {
    stack.layers.filter { hasOnlyOldKey($0, partials: stack) }.map { layer in
      let path = layer.root.appendingPathComponent(ConfigurationLoader.configFileName).path
      let oldKey = SettingsTreeDifference.id(of: MarketplacesSettingKey.oldKeyPath)
      let newKey = SettingsTreeDifference.id(of: MarketplacesSettingKey.keyPath)
      return .warning(
        name: checkName,
        message:
          "\(path): the key \"\(oldKey)\" is the old name of \"\(newKey)\"; the old name still works",
        fix: "move the list of \"\(oldKey)\" to \"\(newKey)\" in \(path)",
        category: category)
    }
  }

  /// Tells whether the file of a layer has the old key and not the new key.
  ///
  /// - Parameters:
  ///   - layer: The layer.
  ///   - partials: The stack that gives the partials of the templates.
  /// - Returns: `false` also for a file that cannot be read, rendered or
  ///   parsed, because the load check of the doctor gives that error.
  private static func hasOnlyOldKey(_ layer: DotfolderStack.Layer, partials: DotfolderStack) -> Bool
  {
    guard
      let root = try? ConfigurationLoader.root(
        of: layer, engine: TemplateEngine(partials: partials))
    else {
      return false
    }
    return root.value(at: MarketplacesSettingKey.oldKeyPath) != nil
      && root.value(at: MarketplacesSettingKey.keyPath) == nil
  }
}
