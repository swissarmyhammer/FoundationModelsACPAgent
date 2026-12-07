import FoundationModelsACP
import FoundationModelsExtras

/// The wire form of a rule denial: `SAH.RuleDenial` in `_meta["sah/ruleDenial"]` of the
/// `tool_call_update` of the denied call (ACPA-2, D64).
///
/// A tool that checks the rules puts the plain values of its denial in an
/// `OperationRuleDenial` of FoundationModelsExtras. This type maps those values to the wire
/// type of FoundationModelsACP, with the id of the rule check record of the denial when it has
/// one. The Extras payload has no layer of the denial and no type of an error, so those wire
/// fields stay `nil`.
///
/// The layer of a rule is the `RuleLayer.prefix` of FoundationModelsRules: `builtin`,
/// `user`, `agent` or `project`. The wire kind of the built-in layer is `builtIn`. Each other
/// name is the same on the wire, and a name that the wire does not know stays as its raw text.
/// The basis is the raw value of `RuleDenial.Basis` of FoundationModelsRules, which is the
/// wire value, so it goes through as an open value.
enum RuleDenialMeta {
  /// The Extras name of the built-in layer.
  static let builtInLayerName = "builtin"

  /// The text before the agent id in the full id of an agent rule: `agent:<agentId>/<name>`.
  static let agentRuleIdPrefix = "agent:"

  /// The separator between the agent id and the name in the full id of an agent rule.
  static let agentIdSeparator: Character = "/"

  /// The wire denial of `denial`.
  ///
  /// - Parameters:
  ///   - denial: The denial that the run posted.
  ///   - message: The denial message for the model and the user: the `detail` of the event.
  /// - Returns: The wire denial.
  static func ruleDenial(from denial: OperationRuleDenial, message: String) -> SAH.RuleDenial {
    SAH.RuleDenial(
      rules: denial.rules.map(entry(of:)),
      basis: SAH.RuleDenial.Basis(rawValue: denial.basis),
      checkId: denial.checkID,
      message: message)
  }

  /// The wire entry of one rule that denied the action.
  ///
  /// - Parameter rule: The rule.
  /// - Returns: The wire entry.
  private static func entry(of rule: OperationRuleDenial.DeniedRule) -> SAH.RuleDenial.Entry {
    SAH.RuleDenial.Entry(
      id: rule.id, layer: layer(of: rule), sentence: rule.sentence, reason: rule.reason)
  }

  /// The wire layer of one rule. An agent layer takes its agent id from the full id of the
  /// rule, because the Extras layer name does not hold it.
  ///
  /// - Parameter rule: The rule.
  /// - Returns: The wire layer.
  private static func layer(of rule: OperationRuleDenial.DeniedRule) -> SAH.RuleDenial.Layer {
    let kind =
      rule.layer == builtInLayerName
      ? SAH.RuleDenial.Layer.Kind.builtIn : SAH.RuleDenial.Layer.Kind(rawValue: rule.layer)
    guard kind == .agent else {
      return SAH.RuleDenial.Layer(kind: kind)
    }
    return SAH.RuleDenial.Layer(kind: kind, agentId: agentId(inRuleId: rule.id))
  }

  /// The agent id in the full id of an agent rule.
  ///
  /// - Parameter ruleId: The full id of the rule, for example `agent:reviewer/no-deletes`.
  /// - Returns: The agent id, or `nil` when the id is not the full id of an agent rule.
  private static func agentId(inRuleId ruleId: String) -> String? {
    guard ruleId.hasPrefix(agentRuleIdPrefix) else {
      return nil
    }
    let rest = ruleId.dropFirst(agentRuleIdPrefix.count)
    guard let separator = rest.firstIndex(of: agentIdSeparator), separator != rest.startIndex
    else {
      return nil
    }
    return String(rest[..<separator])
  }
}
