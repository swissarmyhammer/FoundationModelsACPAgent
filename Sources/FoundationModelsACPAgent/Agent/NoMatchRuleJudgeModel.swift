import Foundation
import FoundationModels

/// The judge of the rules that matches no rule: a FoundationModels `LanguageModel` that loads
/// nothing, and says that no rule applies.
///
/// Each judge prompt of FoundationModelsRules names its rules with the labels `[R1]`, `[R2]`,
/// and so on. The model answers each label of the prompt with `matches: false`. Thus the gate
/// allows each call that only a judged rule can deny. A rule that denies with no judge still
/// denies.
///
/// It is ONLY for a test build. A host gives it ONLY from test code, through the
/// `ruleJudgeModel:` parameter of
/// ``ComposedAgent/compose(name:workingDirectory:home:mode:sandboxProbe:openTestudoDownloadURL:agentName:environment:modelSource:stubChunkGate:stubScript:secretStore:userDeviceTokens:huggingFaceTokenProvider:modelStorage:sessionToolFactories:reporting:marketplaceLaunch:profileFitSource:readableFolder:sessionShareHost:importRoots:modelLoader:ruleJudgeModel:)``,
/// for example the code of a UI test of an app, which cannot link the test support. The library
/// never chooses it: no model source, setting, launch argument or environment value gives it,
/// so a release build has no switch that turns the rules off. `makeStubAgent` and
/// `composeStubAgent` of the test support give it by default, so a test that is not about the
/// rules does not depend on a real model judge. A test of the rules gives its own judge, or
/// `nil` for the flash slot.
public struct NoMatchRuleJudgeModel: LanguageModel {
  /// The executor that answers each judge prompt.
  public typealias Executor = NoMatchRuleJudgeExecutor

  /// Makes the judge.
  public init() {}

  /// Guided generation, because the judge asks for its `Generable` answer.
  public var capabilities: LanguageModelCapabilities {
    LanguageModelCapabilities([.guidedGeneration])
  }

  /// The cache key of the executor. The executor keeps no state, thus all judges share one key.
  public var executorConfiguration: NoMatchRuleJudgeExecutor.Configuration {
    NoMatchRuleJudgeExecutor.Configuration()
  }
}

/// The executor of ``NoMatchRuleJudgeModel``.
public struct NoMatchRuleJudgeExecutor: LanguageModelExecutor {
  /// The cache key of the executor. It holds no value, because the executor keeps no state.
  public struct Configuration: Sendable, Hashable {}

  /// The model that this executor runs for.
  public typealias Model = NoMatchRuleJudgeModel

  /// Makes an executor.
  ///
  /// - Parameter configuration: The cache key.
  /// - Throws: Never. `throws` comes from the `LanguageModelExecutor` requirement.
  public init(configuration: Configuration) throws {}

  /// Answers the judge prompt of the call with `matches: false` for each of its labels, as one
  /// text fragment.
  ///
  /// - Parameters:
  ///   - request: The generation request with the full transcript.
  ///   - model: The model.
  ///   - channel: The channel that the answer goes into.
  public func respond(
    to request: LanguageModelExecutorGenerationRequest,
    model: NoMatchRuleJudgeModel,
    streamingInto channel: LanguageModelExecutorGenerationChannel
  ) async throws {
    let text = Self.answer(toPrompt: Self.promptText(in: request.transcript))
    await channel.send(.response(action: .appendText(text, tokenCount: 1)))
  }

  /// The answer to a judge prompt: one entry with `matches: false` for each label, in the order
  /// of the prompt.
  ///
  /// - Parameter prompt: The text of the judge prompt.
  /// - Returns: The JSON answer.
  public static func answer(toPrompt prompt: String) -> String {
    // The pattern of one rule label in a judge prompt: `[R` and a number, then `]`.
    let labelPattern = /\[(R\d+)\]/
    var seen = Set<String>()
    let labels = prompt.matches(of: labelPattern).map { String($0.output.1) }
      .filter { seen.insert($0).inserted }
    let entries = labels.map {
      #"{"label":"\#($0)","reason":"The judge matches no rule.","matches":false}"#
    }
    return #"{"rules":[\#(entries.joined(separator: ","))]}"#
  }

  /// The text of the prompt entries of `transcript`, joined.
  ///
  /// - Parameter transcript: The transcript of the call.
  /// - Returns: The text.
  public static func promptText(in transcript: Transcript) -> String {
    transcript.compactMap { entry -> String? in
      guard case .prompt(let prompt) = entry else { return nil }
      return prompt.segments.compactMap { segment -> String? in
        guard case .text(let text) = segment else { return nil }
        return text.content
      }.joined()
    }.joined(separator: "\n\n")
  }
}
