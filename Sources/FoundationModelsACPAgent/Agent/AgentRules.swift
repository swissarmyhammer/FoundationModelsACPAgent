import FolderWatch
import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsAgents
import FoundationModelsHooks
import FoundationModelsRouter
import FoundationModelsRules

/// The rule files of the agent and the rule gate of each session (card
/// ^bvb4ck3): one `RuleRegistry` and one `RuleChecker` for the process, and
/// the rule book, the `RuleGate` and the `rules` tool (`RulesTool`) of each
/// session.
///
/// The tool is a top-level tool of the session (D100). The model lists,
/// shows, adds, edits, disables, enables and removes the rules with it. The
/// tool gives the `rules` GraphQL endpoint (`RulesGraph`), the rule file
/// editor of the host app, and the tunnel takes the endpoint from the tool
/// as from each other `GraphQLEndpointTool` (D75, D76). The tool and the
/// endpoint use one engine, thus a write of the tool comes as a change on
/// the `changes` subscription of the endpoint.
///
/// The gate of a session checks each tool call of the model
/// (``RuleGateHook``), each call inside a `runCode` snippet (the inner call
/// check of Multitool, ``RuleGateWork/innerCallCheck(gate:)``) and each
/// marked GraphQL field of the tunnel (`RuleGateFieldCheck`). The tool and
/// the gate share the checker of the agent, so the audit of the tool and
/// the `checks` query of the endpoint give the checks of the gate.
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

  /// The session key of the process rule book (``processRuleGate``).
  static let processRuleBookKey = "process"

  /// Makes the one checker of the agent (card ^bvb4ck3, C): the judge is
  /// `judgeModel`, or the flash slot of `profile`, and the rank uses the
  /// embedding slot of `profile`.
  ///
  /// The judge model of the flash slot loads at the first check that needs
  /// the judge, not here: each judge call is one Router session on the flash
  /// slot (``RoutedSelectionModel``), and Router loads the slot one time for
  /// all its sessions. The check has no time limit (Rules has none, and the
  /// host has no value with a source for one): a cancel of the turn
  /// cancels the check, and the work is then denied.
  ///
  /// - Parameters:
  ///   - profile: The resident profile of the agent.
  ///   - judgeModel: The model of the judge, or `nil` for the flash slot of
  ///     `profile`. A test that is not about the rules gives a judge with a
  ///     fixed answer, so that no test depends on a real model judge. A
  ///     composition over the stub model source gives ``NoMatchRuleJudgeModel``
  ///     (``ComposedAgent/ruleJudgeModel(_:for:)``).
  /// - Returns: The checker.
  static func makeRuleChecker(
    profile: LanguageModelProfile, judgeModel: (any LanguageModel)? = nil
  ) -> RuleChecker {
    RuleChecker(
      judge: RuleJudge(model: judgeModel ?? RoutedSelectionModel(profile: profile)),
      embedder: ProfileEmbedding(embedder: profile.embedding))
  }

  /// Makes the gate of a call with no session (Q3): the built-in, user and
  /// project layers of a book for the working directory of the process,
  /// with the checker of the agent.
  ///
  /// - Parameters:
  ///   - registry: The rule registry of the agent.
  ///   - checker: The checker of the agent.
  /// - Returns: The gate.
  /// - Throws: `CancellationError`, or the error of the folder watch of the
  ///   book.
  static func makeProcessRuleGate(registry: RuleRegistry, checker: RuleChecker) async throws
    -> RuleGate
  {
    let processDirectory = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let book = try await registry.ruleBook(
      for: RuleBookContext(
        sessionKey: processRuleBookKey, workingFolder: processDirectory, agent: nil))
    return RuleGate(book: book, checker: checker)
  }

  /// Makes the rules of one session: the rule book of the session over
  /// ``ruleRegistry``, its gate and its `rules` tool, both with
  /// ``ruleChecker``. A removed rule goes to the Trash of its layer in
  /// FoundationModelsRules.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - sessionTag: The tag of the session (``SessionToolContext/sessionTag``).
  ///     The session id does not exist when the surface is composed, thus
  ///     the tag is the key of the book.
  ///   - agent: The session agent, or `nil` for the builtin floor. Its
  ///     `_rules/` folder is the agent layer of the book.
  /// - Returns: The gate and the tool.
  /// - Throws: `CancellationError` when the task is cancelled, or the error
  ///   of the schema build of the tool or of its endpoint.
  func makeSessionRules(
    workingDirectory: URL, sessionTag: String, agent: AgentDefinition?
  ) async throws -> SessionRules {
    let book = try await ruleRegistry.ruleBook(
      for: RuleBookContext(
        sessionKey: sessionTag, workingFolder: workingDirectory,
        agent: agent.map { RuleBookContext.Agent(id: $0.id, folder: $0.folderURL) }))
    return SessionRules(
      gate: RuleGate(book: book, checker: ruleChecker),
      tool: try RulesTool(book: book, checker: ruleChecker))
  }

  /// The rule gate and the top-level tools of the session of a hook event.
  ///
  /// The session is the Router session of the event, else its root session.
  /// A session with no gate, and an event of no session of the agent, get
  /// ``processRuleGate``: a call is never allowed with no check.
  ///
  /// - Parameter session: The session of the event.
  /// - Returns: The gate and the tools.
  func ruleGateScope(of session: HookSession) -> RuleGateScope {
    let active = [session.sessionID, session.rootSessionID].lazy
      .compactMap { self.sessions[SessionId(rawValue: $0)] }.first
    return RuleGateScope(
      gate: active?.surface.ruleGate ?? processRuleGate, tools: active?.surface.tools ?? [])
  }

  /// The rule gate of a call of the GraphQL tunnel: the gate of its
  /// session, or ``processRuleGate`` for a call with no session or with a
  /// session that has no gate.
  ///
  /// - Parameter sessionId: The session of the call, or `nil`.
  /// - Returns: The gate.
  func tunnelRuleGate(of sessionId: SessionId?) -> RuleGate {
    sessionId.flatMap { sessions[$0]?.surface.ruleGate } ?? processRuleGate
  }
}

/// The rules of one session: its gate and its `rules` tool, over one rule
/// book.
struct SessionRules {
  /// The gate of the session.
  let gate: RuleGate

  /// The `rules` tool of the session.
  let tool: RulesTool
}
