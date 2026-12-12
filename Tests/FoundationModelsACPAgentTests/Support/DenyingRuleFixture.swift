import Foundation

@testable import FoundationModelsACPAgent

/// A project rule that selects each read: a call that does not resolve to a declared operation, for
/// example a `runCode` snippet, has each fact, so the rule is a candidate. The rule gate then asks the judge about the snippet,
/// and a judge that cannot judge (the decision slot of the stub profile) makes the gate refuse it.
/// The rule gate checks one event for each top-level call. A call inside a snippet has no check of
/// its own, so a test that needs a refusal of a question puts the rule on the top-level call that
/// asks.
enum DenyingRuleFixture {
  /// The name of the rule file, without its extension.
  private static let ruleName = "never-ask"

  /// The sentence of the rule.
  private static let text = """
    ---
    actions: [read]
    ---
    Never ask the person a question.

    """

  /// Writes the rule into the project rules folder of a working directory.
  ///
  /// - Parameter workingDirectory: The working directory of the session.
  /// - Throws: The error of a directory or file write.
  static func write(under workingDirectory: URL) throws {
    let rules = workingDirectory.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try text.write(
      to: rules.appendingPathComponent("\(ruleName).md", isDirectory: false), atomically: true,
      encoding: .utf8)
  }
}
