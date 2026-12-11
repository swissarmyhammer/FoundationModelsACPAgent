/// The judge of the rules that matches no rule: a decision model that loads nothing, and answers
/// "no" to the question of each rule. Thus the gate allows each call that only a judged rule can
/// deny. A rule that denies with no judge still denies.
///
/// It is ONLY for a test build, and it lives in the test-support product
/// `FoundationModelsACPAgentTestJudge`, not in the library: a Release binary that links the
/// library does not hold it. A host gives it ONLY from test code, through the `ruleJudgeModel:`
/// parameter of `ComposedAgent.compose`, for example the code of a UI test of an app, which
/// links this product and cannot link the test support. The library never chooses it: no model
/// source, setting, launch argument or environment value gives it, so a release build has no
/// switch that turns the rules off. `makeStubAgent` and
/// `composeStubAgent` of the test support give it by default, so a test that is not about the
/// rules does not depend on a real model judge. The test-only `acp-agent-stub` binary gives it
/// by default too. A test of the rules gives its own judge, or `nil` for the decision slot
/// (`ACP_AGENT_STUB_NO_JUDGE` of the stub binary).
public struct NoMatchRuleJudgeModel: ScriptedRuleDecisionModel {
  /// Makes the judge.
  public init() {}

  /// Answers "no" to each question.
  ///
  /// - Parameters:
  ///   - questions: The questions.
  ///   - state: The state, which the judge does not read.
  /// - Returns: A probability of "yes" of zero for each question.
  public func probabilities(of questions: [String], about state: String) -> [Double] {
    Array(repeating: 0, count: questions.count)
  }
}
