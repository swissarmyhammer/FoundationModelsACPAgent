import FoundationModelsACPAgentTestJudge

/// A judge that does what one rule says: it matches the rule with the sentence `sentence` each
/// time that Rules asks about it, and no other rule. So the built-in rules deny nothing, and a
/// denial is a denial of the rule of the test.
struct PersonRuleJudgeModel: ScriptedRuleDecisionModel {
  /// The sentence of the rule.
  let sentence: String

  /// Answers "yes" to the question of the rule of the test, and "no" to each other question.
  ///
  /// - Parameters:
  ///   - questions: The questions, one for each rule.
  ///   - state: The state of the judge, with the action.
  /// - Returns: The probability of "yes" of each question.
  func probabilities(of questions: [String], about state: String) -> [Double] {
    questions.map { question in
      question.hasPrefix("Rule: \(sentence)\n") ? 1 : 0
    }
  }
}
