import FoundationModelsHooks

/// The text that the rule gate gets for a lifecycle event that has an outcome and no text of its
/// own: the end of a prompt and the end of a compaction. The judge of a rule reads the text.
enum RuleGateText {
  /// The text of the outcome of a prompt.
  ///
  /// - Parameter outcome: How the prompt ended.
  /// - Returns: The text.
  static func describing(_ outcome: PromptOutcome) -> String {
    switch outcome {
    case .answered: "The prompt was answered."
    case .failed(let message): "The prompt failed: \(message)"
    case .cancelled: "The prompt was cancelled."
    case .blocked(let reason): "The prompt was blocked: \(reason)"
    }
  }

  /// The text of the outcome of a compaction.
  ///
  /// - Parameter outcome: How the compaction ended.
  /// - Returns: The text.
  static func describing(_ outcome: CompactionOutcome) -> String {
    switch outcome {
    case .completed(let tokensBefore, let tokensAfter):
      "The compaction completed: \(tokensBefore) tokens before, \(tokensAfter) tokens after."
    case .failed(let message): "The compaction failed: \(message)"
    case .cancelled: "The compaction was cancelled."
    }
  }
}
