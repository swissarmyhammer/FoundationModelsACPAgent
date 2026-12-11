import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import GraphQL

/// The rule check of a field of the GraphQL tunnel, which gives the rule
/// gate no secret value (card ^jnmg5gs).
///
/// A rule can be judged by a model, so the arguments of a field go to the
/// rule gate with each secret value removed
/// (`SecretArgumentPaths.redaction(of:)` of Multitool). The redaction can
/// also hide a text that is not only a secret value (`hidesText`). A rule
/// cannot read what the mark replaced. So when a rule must judge such a
/// field, the check refuses it (fail closed).
struct SecretFreeRuleCheck: GraphQLFieldCheck {
  /// The code of a field that hides a text that a rule needs, as the doors
  /// of Multitool give it.
  static let refusalCode = "SECRET_VALUE_REFUSED"

  /// The message of such a field.
  private static let refusalMessage =
    "The arguments hold a text that can be a secret value, and a rule must read that text. "
    + "Remove the name of the secret field from the text, or give the secret value only in its field."

  /// The key of the arguments that the redaction hides as a whole: a check
  /// gets a JSON object.
  private static let hiddenArgumentsKey = "arguments"

  /// The rule gate of the call.
  let gate: RuleGate

  /// Checks one field.
  ///
  /// - Parameter work: The field, its operation and its arguments.
  /// - Returns: `nil` when the field runs, or the denial.
  func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    for arguments in [work.fieldArgumentsJSON, work.rootArgumentsJSON] {
      if let refusal = ModelJSONText.refusal(of: arguments) {
        return refusal
      }
    }
    let field = Self.redaction(of: work.fieldArgumentsJSON)
    let root = work.isRootField ? field : Self.redaction(of: work.rootArgumentsJSON)
    let redacted = GraphQLFieldWork(
      endpoint: work.endpoint, field: work.field, operation: work.operation,
      fieldArgumentsJSON: field.argumentsJSON, rootArgumentsJSON: root.argumentsJSON,
      viewer: work.viewer, groupPath: work.groupPath,
      otherOperations: Array(work.operations.dropFirst()))
    if field.hidesText || root.hidesText, await RuleFileFieldCheck(gate: ruleProbe).check(work) != nil {
      return Self.refusal
    }
    return await RuleFileFieldCheck(gate: gate).check(redacted)
  }

  /// Checks one mutation field with no operation.
  ///
  /// - Parameter work: The field and its arguments.
  /// - Returns: `nil` when the field runs, or the denial.
  func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
    if let refusal = ModelJSONText.refusal(of: work.argumentsJSON) {
      return refusal
    }
    let redaction = Self.redaction(of: work.argumentsJSON)
    if redaction.hidesText, await RuleFileFieldCheck(gate: ruleProbe).checkUnresolved(work) != nil {
      return Self.refusal
    }
    return await RuleFileFieldCheck(gate: gate).checkUnresolved(
      GraphQLUnresolvedFieldWork(
        endpoint: work.endpoint, field: work.field, argumentsJSON: redaction.argumentsJSON,
        viewer: work.viewer, groupPath: work.groupPath))
  }

  /// The denial of a field that hides a text that a rule needs.
  private static var refusal: GraphQLFieldDenial {
    GraphQLFieldDenial(code: refusalCode, message: refusalMessage)
  }

  /// The gate that tells if a rule must read the arguments of a field: the
  /// rules of ``gate``, with no judge and no embedder. It denies each field
  /// that a rule must judge, or that the hard check refuses, and no text
  /// goes to a model.
  private var ruleProbe: RuleGate {
    RuleGate(
      book: gate.book,
      checker: RuleChecker(judge: nil, embedder: nil, home: gate.checker.home))
  }

  /// The arguments of a field with no secret value. A text with a zero byte,
  /// or that is not JSON, cannot be searched for a secret value, so it counts
  /// as a text that hides one (fail closed).
  ///
  /// - Parameter argumentsJSON: The arguments, as the caller sent them.
  /// - Returns: The arguments for the rule gate, and whether the mark hides
  ///   a text.
  static func redaction(of argumentsJSON: String) -> (argumentsJSON: String, hidesText: Bool) {
    let hidden = (#"{"\#(hiddenArgumentsKey)":"\#(SecretArgumentPaths.mark)"}"#, true)
    guard !argumentsJSON.utf8.contains(0),
      (try? JSONSerialization.jsonObject(with: Data(argumentsJSON.utf8))) != nil
    else {
      return hidden
    }
    let redaction = SecretArgumentPaths.redaction(of: .string(argumentsJSON))
    guard case .string(let text) = redaction.value, text != SecretArgumentPaths.mark else {
      return hidden
    }
    return (text, redaction.hidesText)
  }
}
