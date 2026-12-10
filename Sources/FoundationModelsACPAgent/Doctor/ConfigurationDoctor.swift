import Foundation
import FoundationModelsExtras

/// The `doctor` component of the configuration (cli-plan.md §5.12, row 1):
/// the configuration loads, every warning the loader returned is listed,
/// and each layer path of §5.10 is reported as it stands on disk.
///
/// The component takes the one load a `doctor` run makes, and the stack
/// that load read. It performs no load of its own and it reads no process
/// environment, so a test drives it over a temporary stack. It reads the
/// file of each layer only for the old name of the key of the marketplaces,
/// because the load gives no warning for that name
/// (``OldMarketplacesKeyCheck``).
///
/// Nothing here throws. A load that failed is one finding with the
/// ``HealthStatus/error`` status, so one broken configuration never stops
/// the other components.
public struct ConfigurationDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "configuration"

  /// The check that states whether the configuration loads.
  private static let loadCheckName = "the configuration loads"

  /// What the load check says when the configuration decodes.
  private static let loadPassed = "the merged configuration decodes"

  /// The fix of a load that failed. It names the command that shows the
  /// merged tree and the layer each key came from.
  private static let loadFix = "run acp-agent config show to see the merged tree"

  /// The check that states one section the schema does not know.
  private static let sectionCheckName = "the configuration schema"

  /// The words this component says about the layers of its own stack.
  ///
  /// A layer that is not on disk is no fault, because the stack works
  /// with no file at all. An unreadable one is reported with the `chmod`
  /// command alone, which is the whole repair.
  private static let layerWording = DotfolderLayerCheck.Wording(
    missingReason: "the stack needs no file")

  // MARK: - Stored state

  /// The layer stack the paths are checked against.
  private let stack: DotfolderStack

  /// What the one load of the run gave.
  private let outcome: ConfigurationLoadOutcome

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = ConfigurationDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = ConfigurationDoctor.category

  /// Makes the component over one stack and the load that read it.
  ///
  /// - Parameters:
  ///   - stack: The layer stack whose paths are checked.
  ///   - outcome: What the one load of the run gave.
  public init(stack: DotfolderStack, outcome: ConfigurationLoadOutcome) {
    self.stack = stack
    self.outcome = outcome
  }

  /// Reports the load, then one finding per loader warning, then one
  /// finding per file that has only the old key of the marketplaces, then
  /// one finding per layer path, lowest precedence first.
  ///
  /// - Returns: The findings, in that order.
  public func runHealthChecks() async -> [HealthCheck] {
    [Self.check(of: outcome)]
      + outcome.warnings.map(Self.check(of:))
      + OldMarketplacesKeyCheck.checks(of: stack, category: Self.category)
      + stack.layers.map(Self.check(of:))
  }

  // MARK: - The load

  /// The finding of the load itself.
  ///
  /// - Parameter outcome: What the load gave.
  /// - Returns: A pass, or the failure with the reason as its message.
  private static func check(of outcome: ConfigurationLoadOutcome) -> HealthCheck {
    switch outcome {
    case .loaded:
      return .ok(name: loadCheckName, message: loadPassed, category: category)
    case .failed(let reason):
      return .error(
        name: loadCheckName, message: reason, fix: loadFix, category: category)
    }
  }

  // MARK: - The warnings

  /// The finding of one loader warning: the warning's own message, and a
  /// fix that names the key and the file it sits in. A secret reference
  /// with no item, or a secret reference whose lookup failed, is one
  /// finding, which names the reference and never a value.
  ///
  /// - Parameter warning: The warning the loader returned.
  /// - Returns: A finding with the ``HealthStatus/warning`` status.
  private static func check(of warning: ConfigurationWarning) -> HealthCheck {
    .warning(
      name: sectionCheckName,
      message: warning.description,
      fix: fix(for: warning),
      category: category)
  }

  /// The fix of one loader warning. A secret reference with no item is
  /// repaired in the secret store, or by the removal of its key. A secret
  /// reference whose lookup failed is repaired when the store can read the
  /// item, or by the removal of its key. A secret reference that names the
  /// own item of another key, or an item that another key names too, is
  /// repaired by an item of its own (``SecretItemName``), or by the removal
  /// of its key. Two MCP servers with one name are repaired by a name for
  /// each one. A project MCP server that the project rules refuse is
  /// repaired by another name or an item of its own, or by its removal. An
  /// entry whose address is not the recorded address is repaired when a
  /// person enters its secret again in the app, or by its removal; the app
  /// has no place for the cluster, thus a changed cluster is repaired by
  /// its removal (a cluster gives no such warning while it is not a bound
  /// kind, ``SecretAddressEntry/Kind/bound``). A cluster secret whose free
  /// item is not in the record is repaired by its own item, by a write of a
  /// person, or by its removal: the correction names the item, and the
  /// message does not. A profile name that no layer
  /// has is repaired by the name of an available profile, or by the removal
  /// of the key. A load with no profile at all is
  /// repaired by the first clone of the marketplace, or by a profile file.
  /// Each other warning is repaired by the removal of its key.
  ///
  /// - Parameter warning: The warning the loader returned.
  /// - Returns: The fix text.
  static func fix(for warning: ConfigurationWarning) -> String {
    let removal = "remove \"\(warning.sectionKeyPath)\" from \(ConfigurationLoader.configFileName)"
    switch warning {
    case .unresolvedSecret(_, let reference):
      return "add an item for the reference \"\(reference)\" to the secret store, or \(removal)"
    case .unreadableSecret(_, let reference):
      return
        "unlock the secret store and let this app read the item for the reference \"\(reference)\", or \(removal)"
    case .otherItemSecret(_, _, let ownItem?):
      return "\(SecretItemName.ownItemHint(ownItem)); or \(removal)"
    case .otherItemSecret(_, _, nil):
      return "\(SecretItemName.ownItemHint(nil)); or \(removal)"
    case .sharedSecret:
      return "\(SecretItemName.sharedItemHint); or \(removal)"
    case .duplicateServerName(let name):
      return
        "give each MCP server a name of its own: keep one server \"\(name)\" in "
        + "\(ConfigurationLoader.configFileName), and enter its secret again in Tools of the app"
    case .projectServerChanged(let name):
      return
        "give the server of the project another name than \"\(name)\", or remove it from the "
        + "\(ConfigurationLoader.configFileName) of the project"
    case .projectUserItem:
      return "give the server of the project a Keychain item of its own, or \(removal)"
    case .secretAddressChanged(_, .cluster, _, _):
      return removal
    case .secretAddressChanged(let keyPath, .clusterItem, _, let item):
      let own = SecretItemName.clusterOwnItems[keyPath].map { "\(ConfiguredSecret.referencePrefix)\($0)" }
      return
        "set \"\(keyPath)\" to \(own ?? "its own Keychain item"), and put the value in the Keychain under "
        + "that name; or, if you chose \"\(ConfiguredSecret.referencePrefix)\(item)\" yourself, write it to "
        + "\"\(keyPath)\" again in the app, which records it; or \(removal)"
    case .secretAddressChanged(let keyPath, _, _, _):
      return
        "enter the secret of \"\(keyPath)\" again in Tools of the app, which ties it to the "
        + "address of now; or \(removal)"
    case .retiredKey(let section, _) where section == AgentConfiguration.CodingKeys.profile.stringValue:
      return removal + ", and select a profile with \"profile: <name>\""
    case .unknownProfile(_, let available, _):
      return "set \"profile\" to one of \(available.joined(separator: ", ")), or \(removal)"
    case .noProfile:
      return
        "start the agent with the network on, so that it clones the marketplace of the default "
        + "profiles; or list a marketplace with a profiles folder in \"tools.marketplaces\"; "
        + "or save a profile file with \"acp-agent profiles save\""
    case .unknownEffort(_, _, let levels, _) where !levels.isEmpty:
      return "set \"\(warning.sectionKeyPath)\" to one of \(levels.joined(separator: ", ")), or \(removal)"
    case .unknownSection, .unknownToolSection, .cannotDisable, .retiredKey, .replacedKey, .retiredSection,
      .unknownEffort:
      return removal
    }
  }

  // MARK: - The layer paths

  /// The finding of one layer path: whether the directory is on disk, and
  /// whether it can be read and written.
  ///
  /// A layer directory that is not on disk passes. The stack is built to
  /// work with no file at all, so a missing user or project directory is
  /// what a fresh install looks like and not a fault.
  ///
  /// - Parameter layer: The layer to check.
  /// - Returns: The finding of that layer.
  private static func check(of layer: DotfolderStack.Layer) -> HealthCheck {
    DotfolderLayerCheck.check(
      of: layer, wording: layerWording, category: category, requiresWrite: true)
  }
}
