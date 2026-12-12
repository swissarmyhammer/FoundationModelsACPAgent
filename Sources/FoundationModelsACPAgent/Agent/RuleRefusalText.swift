import FoundationModelsRules

/// The text of a rule denial for the model, where this package gives it (card ^jr33jde).
///
/// A denial of a rule is the text of Rules as it is. A check that could not be made
/// (`RuleDenial.Basis.checkFailed`: no verdict of the judge) gets the text of this type: Rules
/// words it as a rule that "may apply" and tells the model to try again, and a call inside a
/// snippet then gets the sentence of Multitool that a retry gives the same result, so the text
/// contradicted itself. This text says what is known: the check could not be made, its coded
/// reason, and that the call did not run. It says nothing about a retry.
enum RuleRefusalText {
  /// The reason when the denial holds none.
  static let unknownReason = "unknown"

  /// The text of a denial for the model.
  ///
  /// - Parameter denial: The denial.
  /// - Returns: The text of Rules for a denial by a rule; the text of a check that could not be
  ///   made, with its coded reason, for `checkFailed`.
  static func message(of denial: RuleDenial) -> String {
    guard denial.basis == .checkFailed else {
      return denial.message
    }
    return "The rules check could not be made (reason: \(denial.errorType ?? unknownReason)). "
      + "The call did not run."
  }
}
