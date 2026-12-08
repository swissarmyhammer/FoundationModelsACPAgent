import FolderWatch
import Foundation
import FoundationModelsAgents
import FoundationModelsRules

/// The rule files of the agent: one `RuleRegistry` for the process, and
/// the `rules` tool (`RulesTool`) of each session.
///
/// The tool is a top-level tool of the session (D100). The model lists,
/// shows, adds, edits, disables, enables and removes the rules with it. The
/// tool gives the `rules` GraphQL endpoint (`RulesGraph`), the rule file
/// editor of the host app, and the tunnel takes the endpoint from the tool
/// as from each other `GraphQLEndpointTool` (D75, D76). The tool and the
/// endpoint use one engine, thus a write of the tool comes as a change on
/// the `changes` subscription of the endpoint. Nothing checks an action
/// against the rules: the tool has no `RuleChecker`, so its audit and the
/// `checks` query of the endpoint stay empty.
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
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the agent.
  ///   - folderWatcher: The one folder watcher of the host, or `nil` for no watch.
  /// - Returns: The registry, not loaded.
  static func makeRuleRegistry(
    settingsFolders: SettingsFolders, folderWatcher: FolderWatcher?
  ) -> RuleRegistry {
    let processDirectory = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    return RuleRegistry(
      options: RuleRegistryOptions(
        stack: settingsFolders.stack(for: .rules, workingDirectory: processDirectory),
        agentRulesDirectoryName: SettingsFolders.rulesFolderName,
        hostBundleID: Bundle.main.bundleIdentifier,
        folderWatcher: folderWatcher))
  }

  /// Makes and loads the rule registry of the process
  /// (``makeRuleRegistry(settingsFolders:folderWatcher:)``).
  ///
  /// A watch that cannot start does not stop the agent (card `^4nkzmfx`). Then this function
  /// makes a registry with no watch and loads it: the registry reads the rules one time, and a
  /// change of a rule file is not read until the agent starts again. The Rules package gives no
  /// load with no watch, thus the fallback is here. The books of that registry watch no folder
  /// too.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the agent.
  ///   - folderWatcher: The one folder watcher of the host, or `nil` for no watch.
  /// - Returns: The loaded registry, and the watch that could not start, or `nil` when the watch
  ///   started.
  /// - Throws: `CancellationError` when the task is cancelled while the registry loads.
  static func loadRuleRegistry(
    settingsFolders: SettingsFolders, folderWatcher: FolderWatcher?
  ) async throws -> (registry: RuleRegistry, failedWatch: FolderWatchDoctor.FailedWatch?) {
    let registry = makeRuleRegistry(settingsFolders: settingsFolders, folderWatcher: folderWatcher)
    do {
      try await registry.load()
      return (registry, nil)
    } catch let error as FolderWatchError {
      let unwatched = makeRuleRegistry(settingsFolders: settingsFolders, folderWatcher: nil)
      try await unwatched.load()
      return (
        unwatched,
        FolderWatchDoctor.FailedWatch(name: FolderWatchDoctor.ruleFoldersWatchName, error: error)
      )
    }
  }

  /// Makes the `rules` tool of one session: the rule book of the session
  /// over ``ruleRegistry``, with no checker. The tool and its endpoint give
  /// the file of a removed rule to ``ruleTrash``.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - sessionTag: The tag of the session (``SessionToolContext/sessionTag``).
  ///     The session id does not exist when the surface is composed, thus
  ///     the tag is the key of the book.
  ///   - agent: The session agent, or `nil` for the builtin floor. Its
  ///     `_rules/` folder is the agent layer of the book.
  /// - Returns: The tool.
  /// - Throws: `CancellationError` when the task is cancelled, or the error
  ///   of the schema build of the tool or of its endpoint.
  func makeRulesTool(
    workingDirectory: URL, sessionTag: String, agent: AgentDefinition?
  ) async throws -> RulesTool {
    let book = try await ruleRegistry.ruleBook(
      for: RuleBookContext(
        sessionKey: sessionTag, workingFolder: workingDirectory,
        agent: agent.map { RuleBookContext.Agent(id: $0.id, folder: $0.folderURL) }))
    return try RulesTool(book: book, checker: nil, trash: ruleTrash)
  }
}
