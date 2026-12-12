import Foundation
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestJudge
import Synchronization

/// The count of the calls of a ``CountingRuleJudgeModel``: one for each decision call.
///
/// A test makes one counter, gives it to the judge, and reads ``count`` after its calls. The
/// counter is a reference, so the copy of the judge that the agent holds counts into the counter
/// of the test.
public final class RuleJudgeCallCounter: Sendable {
  /// The judge calls so far, in the order of the calls.
  private let calls = Mutex<[String]>([])

  /// Makes a counter at zero.
  public init() {}

  /// The number of judge calls so far.
  public var count: Int {
    calls.withLock { $0.count }
  }

  /// The judge calls so far, in the order of the calls, so that the message of a failed
  /// count names the work that went to the judge.
  public var prompts: [String] {
    calls.withLock { $0 }
  }

  /// Counts one judge call.
  ///
  /// - Parameter prompt: The state and the questions of the call.
  func record(prompt: String) {
    calls.withLock { $0.append(prompt) }
  }
}

/// The judge of the rules for a test that counts the judge calls: it answers as
/// ``NoMatchRuleJudgeModel`` (no rule applies), and counts each decision call in its
/// ``RuleJudgeCallCounter``. A test then shows which calls go to the judge, for example that a
/// setting edit of a person goes to no judge, and that an edit that can send a secret goes to
/// one.
public struct CountingRuleJudgeModel: ScriptedRuleDecisionModel {
  /// The counter of the judge calls.
  public let counter: RuleJudgeCallCounter

  /// Makes the judge over a counter.
  ///
  /// - Parameter counter: The counter of the test.
  public init(counter: RuleJudgeCallCounter) {
    self.counter = counter
  }

  /// Counts the call, and answers it as ``NoMatchRuleJudgeModel``.
  ///
  /// - Parameters:
  ///   - questions: The questions.
  ///   - state: The state.
  /// - Returns: A probability of "yes" of zero for each question.
  public func probabilities(of questions: [String], about state: String) -> [Double] {
    counter.record(prompt: ([state] + questions).joined(separator: "\n"))
    return NoMatchRuleJudgeModel().probabilities(of: questions, about: state)
  }
}
