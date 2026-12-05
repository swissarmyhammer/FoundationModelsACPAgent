import Foundation
import FoundationModelsAgents
import FoundationModelsRules

/// The rule files of the agent: one `RuleRegistry` for the process, and
/// the `rules` GraphQL endpoint (`RulesGraph`) of each session.
///
/// The endpoint is the rule file editor of the host app. A client lists,
/// shows, adds, changes, disables and removes the rule files through the
/// GraphQL tunnel. Nothing checks an action against the rules yet: the
/// endpoint has no `RuleChecker`, so its `checks` query stays empty. The
/// check point of `runCode`, the judge and the relay of a denial are ACPA-2.
extension RoutedACPAgent {
  /// Makes the rule registry of the process over the rules stack of
  /// `settingsFolders` (D63). The registry watches its folders. The init of
  /// the registry reads no file: the caller calls `load()`.
  ///
  /// The registry is one for each process, thus its project layer is
  /// `<process working directory>/.agents/rules/`. `RuleRegistryOptions`
  /// gives the project folders of each rule book from this one stack, not
  /// from the working folder of the book.
  ///
  /// - Parameter settingsFolders: The settings folders of the agent.
  /// - Returns: The registry, not loaded.
  static func makeRuleRegistry(settingsFolders: SettingsFolders) -> RuleRegistry {
    let processDirectory = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    return RuleRegistry(
      options: RuleRegistryOptions(
        stack: settingsFolders.stack(for: .rules, workingDirectory: processDirectory),
        agentRulesDirectoryName: SettingsFolders.rulesFolderName,
        hostBundleID: Bundle.main.bundleIdentifier,
        watch: true))
  }

  /// Makes the `rules` endpoint of one session: the rule book of the
  /// session over ``ruleRegistry``, with no checker.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - sessionTag: The tag of the session (``SessionToolContext/sessionTag``).
  ///     The session id does not exist when the surface is composed, thus
  ///     the tag is the key of the book.
  ///   - agent: The session agent, or `nil` for the builtin floor. Its
  ///     `_rules/` folder is the agent layer of the book.
  /// - Returns: The endpoint.
  /// - Throws: `CancellationError` when the task is cancelled, or the error
  ///   of the schema build of the endpoint.
  func makeRulesEndpoint(
    workingDirectory: URL, sessionTag: String, agent: AgentDefinition?
  ) async throws -> RulesGraph {
    let book = try await ruleRegistry.ruleBook(
      for: RuleBookContext(
        sessionKey: sessionTag, workingFolder: workingDirectory,
        agent: agent.map { RuleBookContext.Agent(id: $0.id, folder: $0.folderURL) }))
    return try RulesGraph(book: book)
  }
}
