import Foundation
import FoundationModels
import FoundationModelsACPAgent
import Synchronization

/// The count of the calls of a ``CountingRuleJudgeModel``: one for each judge prompt.
///
/// A test makes one counter, gives it to the judge, and reads ``count`` after its calls. The
/// counter is a reference, so the executor that the framework makes from the configuration of
/// the model counts into the counter of the test.
public final class RuleJudgeCallCounter: Sendable, Hashable {
  /// The judge prompts so far, in the order of the calls.
  private let calls = Mutex<[String]>([])

  /// Makes a counter at zero.
  public init() {}

  /// The number of judge prompts so far.
  public var count: Int {
    calls.withLock { $0.count }
  }

  /// The judge prompts so far, in the order of the calls, so that the message of a failed
  /// count names the work that went to the judge.
  public var prompts: [String] {
    calls.withLock { $0 }
  }

  /// Counts one judge prompt.
  ///
  /// - Parameter prompt: The text of the prompt.
  func record(prompt: String) {
    calls.withLock { $0.append(prompt) }
  }

  /// Two counters are equal when they are the same counter.
  public static func == (lhs: RuleJudgeCallCounter, rhs: RuleJudgeCallCounter) -> Bool {
    lhs === rhs
  }

  /// Hashes the identity of the counter.
  public func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self))
  }
}

/// The judge of the rules for a test that counts the judge calls: it answers as
/// ``NoMatchRuleJudgeModel`` (no rule applies), and counts each judge prompt in its
/// ``RuleJudgeCallCounter``. A test then shows which calls go to the judge, for example that a
/// setting edit of a person goes to no judge, and that an edit that can send a secret goes to
/// one.
public struct CountingRuleJudgeModel: LanguageModel {
  /// The executor that answers and counts each judge prompt.
  public typealias Executor = CountingRuleJudgeExecutor

  /// The counter of the judge prompts.
  public let counter: RuleJudgeCallCounter

  /// Makes the judge over a counter.
  ///
  /// - Parameter counter: The counter of the test.
  public init(counter: RuleJudgeCallCounter) {
    self.counter = counter
  }

  /// Guided generation, because the judge asks for its `Generable` answer.
  public var capabilities: LanguageModelCapabilities {
    LanguageModelCapabilities([.guidedGeneration])
  }

  /// The cache key of the executor: the counter, so each test gets its own executor.
  public var executorConfiguration: CountingRuleJudgeExecutor.Configuration {
    CountingRuleJudgeExecutor.Configuration(counter: counter)
  }
}

/// The executor of ``CountingRuleJudgeModel``.
public struct CountingRuleJudgeExecutor: LanguageModelExecutor {
  /// The cache key of the executor: the counter of the test.
  public struct Configuration: Sendable, Hashable {
    /// The counter of the judge prompts.
    let counter: RuleJudgeCallCounter
  }

  /// The model that this executor runs for.
  public typealias Model = CountingRuleJudgeModel

  /// The counter of the judge prompts.
  private let counter: RuleJudgeCallCounter

  /// Makes an executor.
  ///
  /// - Parameter configuration: The cache key, with the counter.
  /// - Throws: Never. `throws` comes from the `LanguageModelExecutor` requirement.
  public init(configuration: Configuration) throws {
    counter = configuration.counter
  }

  /// Counts the judge prompt of the call, and answers it as ``NoMatchRuleJudgeExecutor``.
  ///
  /// - Parameters:
  ///   - request: The generation request with the full transcript.
  ///   - model: The model.
  ///   - channel: The channel that the answer goes into.
  public func respond(
    to request: LanguageModelExecutorGenerationRequest,
    model: CountingRuleJudgeModel,
    streamingInto channel: LanguageModelExecutorGenerationChannel
  ) async throws {
    let prompt = NoMatchRuleJudgeExecutor.promptText(in: request.transcript)
    counter.record(prompt: prompt)
    let text = NoMatchRuleJudgeExecutor.answer(toPrompt: prompt)
    await channel.send(.response(action: .appendText(text, tokenCount: 1)))
  }
}
