import FoundationModelsACPAgentTestJudge

/// The judge of a test of the rule gate: it answers the question of each rule from the action of
/// the call. It loads nothing.
struct ScriptedRuleJudge: ScriptedRuleDecisionModel {
  /// The text that starts the action block in the state of a judge call.
  private static let actionMarker = "ACTION <<"

  /// The probability of "yes" for an action, the same for each question.
  private let probability: @Sendable (_ action: String) throws -> Double

  /// The judge for which each rule applies.
  static let always = matching { _ in true }

  /// The judge for which no rule applies.
  static let never = matching { _ in false }

  /// The judge that fails at each call.
  static let failing = ScriptedRuleJudge { _ in throw ScriptedRuleJudgeError() }

  /// The judge for which each rule applies to an action that holds `text`, and no rule applies
  /// to another action.
  ///
  /// - Parameter text: The text of the action.
  /// - Returns: The judge.
  static func objects(to text: String) -> ScriptedRuleJudge {
    matching { $0.contains(text) }
  }

  /// The judge for which each rule applies to an action that `applies` accepts.
  ///
  /// - Parameter applies: Says if the rules apply to the action.
  /// - Returns: The judge.
  private static func matching(
    _ applies: @escaping @Sendable (String) -> Bool
  ) -> ScriptedRuleJudge {
    ScriptedRuleJudge { applies($0) ? 1 : 0 }
  }

  /// The action block of the state of a judge call. The instructions of the judge are not a
  /// part of it, so an example of the instructions matches no test.
  ///
  /// - Parameter state: The state.
  /// - Returns: The text after the start of the action block.
  static func action(in state: String) -> String {
    state.components(separatedBy: actionMarker).dropFirst().joined()
  }

  /// Gives each question the probability of the action.
  ///
  /// - Parameters:
  ///   - questions: The questions, one for each rule.
  ///   - state: The state of the judge, with the action.
  /// - Returns: The probability of "yes" of each question.
  /// - Throws: The error of ``failing``.
  func probabilities(of questions: [String], about state: String) throws -> [Double] {
    let value = try probability(Self.action(in: state))
    return Array(repeating: value, count: questions.count)
  }
}

/// The failure of ``ScriptedRuleJudge/failing``.
struct ScriptedRuleJudgeError: Error {}
