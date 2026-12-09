import FoundationModelsRules

@testable import FoundationModelsACPAgent

/// The scripted answers of the rule judge on the flash slot of a stub profile: the one form of
/// the steps that a test plays for a judge prompt.
enum ScriptedRuleJudge {
  /// A text that only the prompt of a judge call holds: the start of its action block.
  static let marker = "ACTION <<"

  /// The reason of each entry of a scripted answer.
  static let reason = "scripted"

  /// The answer of the judge for the labels `R1` to `R<count>`.
  ///
  /// - Parameters:
  ///   - count: The number of labels of the prompt.
  ///   - matches: The verdict of each label.
  /// - Returns: The JSON text of the answer.
  static func answer(count: Int, matches: Bool) -> String {
    let entries = (1...count).map {
      #"{"label":"R\#($0)","reason":"\#(reason)","matches":\#(matches)}"#
    }
    return #"{"rules":[\#(entries.joined(separator: ","))]}"#
  }

  /// The steps that answer a judge prompt with `matches` for each of its labels: the branch of
  /// the highest label of the prompt plays.
  ///
  /// - Parameters:
  ///   - matches: The verdict of each label.
  ///   - mostRules: The most rules of one judge call: the built-in rules and the rules of the
  ///     test.
  /// - Returns: The steps.
  static func steps(matches: Bool, mostRules: Int) -> [ScriptedPassStep] {
    (1...mostRules).reversed().map { count in
      .onPrompt(
        containing: "[R\(count)]",
        play: [.textDelta(answer(count: count, matches: matches)), .endPass])
    }
  }

  /// The step that plays the judge for each judge prompt of a script.
  ///
  /// - Parameters:
  ///   - matches: The verdict of each label.
  ///   - testRules: The number of the rules of the test, beside the built-in rules.
  /// - Returns: The step.
  static func step(matches: Bool, testRules: Int) -> ScriptedPassStep {
    .onPrompt(
      containing: marker,
      play: steps(matches: matches, mostRules: BuiltInRules.rules.count + testRules))
  }
}
