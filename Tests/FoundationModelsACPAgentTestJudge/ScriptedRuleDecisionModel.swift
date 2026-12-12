import FoundationModelsDecision

/// A judge of the rules with no model behind it: a `DecisionModel` that answers the yes-or-no
/// questions of the rule judge from code. It loads nothing.
///
/// The judge of FoundationModelsRules makes one decision call for each check: its state holds the
/// instructions and the action, and each question names one rule. A conforming type gives the
/// probability of "yes" of each question. Each test judge of this package conforms, so they share
/// one executor.
public protocol ScriptedRuleDecisionModel: DecisionModel {
  /// The probability of "yes" of each question of one call.
  ///
  /// - Parameters:
  ///   - questions: The instructions of each question, in order: one for each rule.
  ///   - state: The text of the state: the instructions of the judge and the action.
  /// - Returns: One probability for each question, in the order of `questions`.
  /// - Throws: An error for a judge that fails.
  func probabilities(of questions: [String], about state: String) throws -> [Double]
}

extension ScriptedRuleDecisionModel {
  /// The name of the type.
  public var modelID: String { String(describing: Self.self) }

  /// No limits.
  public var capabilities: DecisionCapabilities { DecisionCapabilities() }

  /// Makes the executor of one session.
  ///
  /// - Returns: An executor that answers from ``probabilities(of:about:)``.
  public func makeExecutor() -> any DecisionModelExecutor {
    ScriptedRuleDecisionExecutor(model: self)
  }
}

/// The executor of a ``ScriptedRuleDecisionModel``.
private struct ScriptedRuleDecisionExecutor: DecisionModelExecutor {
  /// The judge that answers.
  let model: any ScriptedRuleDecisionModel

  /// Answers each question with the probability that ``model`` gives.
  ///
  /// - Parameters:
  ///   - questions: The questions.
  ///   - state: The state.
  /// - Returns: One binary answer for each question.
  /// - Throws: ``DecisionError/unsupportedQuestion(index:reason:)`` for a question that is not a
  ///   yes-or-no question, ``DecisionError/invalidResponse(_:)`` for a state that is not text,
  ///   or the error of ``model``.
  func decide(_ questions: [Question], about state: DecisionState) async throws
    -> DecisionSession.Response
  {
    guard case .text(let text) = state else {
      throw DecisionError.invalidResponse("The rule judge gives a text state.")
    }
    let instructions = try questions.enumerated().map { index, question in
      guard case .binary(let instructions, _) = question else {
        throw DecisionError.unsupportedQuestion(
          index: index, reason: "The rule judge asks yes-or-no questions only.")
      }
      return instructions
    }
    let probabilities = try model.probabilities(of: instructions, about: text)
    return DecisionSession.Response(
      modelID: model.modelID, answers: probabilities.map { .binary(probability: $0) })
  }
}
