import FoundationModels
import FoundationModelsACPAgentTestJudge

/// A judge that does what one rule says: it matches the rule with the sentence `sentence` each
/// time that Rules asks about it, and no other rule. So the built-in rules deny nothing, and a
/// denial is a denial of the rule of the test.
struct PersonRuleJudgeModel: LanguageModel {
  /// The executor that answers each judge prompt.
  typealias Executor = PersonRuleJudgeExecutor

  /// The sentence of the rule.
  let sentence: String

  /// The text that the action of the question must hold, or `nil` for each action.
  let namedInAction: String?

  /// Guided generation, because the judge asks for its `Generable` answer.
  var capabilities: LanguageModelCapabilities {
    LanguageModelCapabilities([.guidedGeneration])
  }

  /// The cache key of the executor: the sentence of the rule.
  var executorConfiguration: PersonRuleJudgeExecutor.Configuration {
    PersonRuleJudgeExecutor.Configuration(sentence: sentence, namedInAction: namedInAction)
  }
}

/// The executor of ``PersonRuleJudgeModel``.
struct PersonRuleJudgeExecutor: LanguageModelExecutor {
  /// The cache key of the executor.
  struct Configuration: Sendable, Hashable {
    /// The sentence of the rule.
    let sentence: String

    /// The text that the action of the question must hold, or `nil`.
    let namedInAction: String?
  }

  /// The model that this executor runs for.
  typealias Model = PersonRuleJudgeModel

  /// The sentence of the rule.
  private let sentence: String

  /// The text that the action of the question must hold, or `nil`.
  private let namedInAction: String?

  /// Makes an executor.
  ///
  /// - Parameter configuration: The cache key.
  init(configuration: Configuration) throws {
    sentence = configuration.sentence
    namedInAction = configuration.namedInAction
  }

  /// Answers the judge prompt of the call: `matches: true` for the label of the rule of the
  /// test, and `false` for each other label.
  ///
  /// - Parameters:
  ///   - request: The generation request with the full transcript.
  ///   - model: The model.
  ///   - channel: The channel that the answer goes into.
  func respond(
    to request: LanguageModelExecutorGenerationRequest,
    model: PersonRuleJudgeModel,
    streamingInto channel: LanguageModelExecutorGenerationChannel
  ) async throws {
    let prompt = NoMatchRuleJudgeExecutor.promptText(in: request.transcript)
    let action = prompt.components(separatedBy: "ACTION <<").dropFirst().joined()
    let names = namedInAction.map(action.contains) ?? true
    let entries = prompt.matches(of: /\[(R\d+)\]/).map { String($0.output.1) }.map { label in
      let matches = names && prompt.contains("[\(label)] \(sentence)")
      return #"{"label":"\#(label)","reason":"scripted","matches":\#(matches)}"#
    }
    let text = #"{"rules":[\#(entries.joined(separator: ","))]}"#
    await channel.send(.response(action: .appendText(text, tokenCount: 1)))
  }
}
