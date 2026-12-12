import FolderWatch
import Foundation
import FoundationModelsACP
import FoundationModelsAgents
import FoundationModelsDecision
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsRouter
import FoundationModelsRules

/// The rule files of the agent and the rule gate of each session (card
/// ^bvb4ck3): one `RuleRegistry` and one `RuleChecker` for the process, and
/// the rule book, the `RuleGate` and the `rules` operations (`RulesTool`) of
/// each session.
///
/// The operations are no model tool (step 5 of the tool plan, card
/// ^4gj3a0j). The registry of the session mounts their group `rules`
/// (``CatalogMounts``), and the model lists, shows, adds, edits, disables,
/// enables and removes the rules with the `graphql` tool. The operations give
/// the `rules` GraphQL endpoint (`RulesGraph`), the rule file editor of the
/// host app, and the tunnel reaches it through the group `rules`
/// (``SessionSurface/registryGraphQLGroups``). The model and the tunnel use
/// one engine, thus a write of the model comes as a change on the
/// `rulesChanged` subscription of the tunnel.
///
/// The gate of a session checks each tool call of the model
/// (``RuleGateHook``), each call inside a `runCode` snippet (the inner call
/// check of Multitool, ``RuleGateWork/innerCallCheck(gate:lookup:runShell:)``) and each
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
  ///   - watchService: The dotfolder watch service of the host, or `nil` for no watch.
  /// - Returns: The registry, not loaded.
  static func makeRuleRegistry(
    settingsFolders: SettingsFolders, watchService: DotfolderWatchService?
  ) -> RuleRegistry {
    let processDirectory = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    return RuleRegistry(
      options: RuleRegistryOptions(
        watch: watchService.map(RuleRegistryOptions.Watch.service) ?? .off,
        stack: settingsFolders.stack(for: .rules, workingDirectory: processDirectory),
        agentRulesDirectoryName: SettingsFolders.rulesFolderName,
        hostBundleID: Bundle.main.bundleIdentifier))
  }

  /// Makes and loads the rule registry of the process
  /// (``makeRuleRegistry(settingsFolders:watchService:)``).
  ///
  /// A watch that cannot start does not stop the agent (card `^4nkzmfx`): the load reads the
  /// rules one time, and the catalog of the registry has one `FOLDER_WATCH_FAILED` diagnostic for
  /// each user folder whose watch did not start (Rules 28eefb1). ``FolderWatchDoctor`` gives a row
  /// for each of them. A change of a rule file in such a folder is not read until the agent starts
  /// again.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the agent.
  ///   - watchService: The dotfolder watch service of the host, or `nil` for no watch.
  /// - Returns: The loaded registry.
  /// - Throws: `CancellationError` when the task is cancelled while the registry loads.
  static func loadRuleRegistry(
    settingsFolders: SettingsFolders, watchService: DotfolderWatchService?
  ) async throws -> RuleRegistry {
    let registry = makeRuleRegistry(settingsFolders: settingsFolders, watchService: watchService)
    try await registry.load()
    return registry
  }

  /// Watches the layer roots of the rules stack of the process in ONE call, so the agent start
  /// makes one stream start for the rules (card ^khw8n3t).
  ///
  /// The load of the rule registry watches the user folders, and later the process rule book
  /// watches the project folder of the process directory. Each of the two watches asks for its
  /// own stream start, and the second waits behind the first. A watch of a folder that the
  /// stream already watches makes no new stream (FolderWatch, `watch(folders:)`). So the agent
  /// starts this watch first and keeps it until its shutdown (``ruleRootWatches``).
  ///
  /// A watch that cannot start gives no error here: the registry and the book make the same
  /// watches, and they report a failure as a diagnostic.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders of the agent.
  ///   - folderWatcher: The folder watcher of the agent, or `nil` for no watch.
  /// - Returns: The watches, which the agent stops at its shutdown.
  static func watchRuleRootsTogether(
    settingsFolders: SettingsFolders, folderWatcher: FolderWatcher?
  ) async -> [WatchedFolder] {
    guard let folderWatcher else {
      return []
    }
    let processDirectory = URL(
      fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    let roots = settingsFolders.stack(for: .rules, workingDirectory: processDirectory).layers
      .map(\.root)
    return (try? await folderWatcher.watch(folders: roots)) ?? []
  }

  /// The session key of the process rule book (``processRuleGate``).
  static let processRuleBookKey = "process"

  /// Makes the one checker of the agent (card ^bvb4ck3, C): the judge asks `judgeModel`, or the
  /// decision slot of `profile` (card ^wkqrjmr), and the rank uses the embedding slot of
  /// `profile`.
  ///
  /// The state limit of the judge is the cap of the decision slot of `profile`
  /// (`RoutedDecider.maximumStateTokens` of Router, through ``DecisionStateLimit/init(modelCap:)``):
  /// a decision model can cut a longer state with no error, and the cut can hide an action. Thus
  /// each state of the judge stays within the cap, long code goes in parts, and a decision model
  /// with a cap of 0 denies each check that reaches the judge (`DecisionModelUnusable`). A
  /// decision model with no cap gets no bound.
  ///
  /// The judge has no token budget: a budget needs the tokenizer of the decision model itself,
  /// and the decision slot gives none. With no budget, Rules counts each state in UTF-8 bytes.
  /// The check has no time limit (Rules has none, and the host has no value with a source for
  /// one): a cancel of the turn cancels the check, and the work is then denied.
  ///
  /// - Parameters:
  ///   - profile: The resident profile of the agent.
  ///   - judgeModel: The decision model of the judge, or `nil` for the decision slot of
  ///     `profile`. A test that is not about the rules gives a judge with a fixed answer, so
  ///     that no test depends on a real model judge.
  ///   - judgeStateLimit: The state limit of `judgeModel`: the double is the source of its own
  ///     limit. The default is no cut. It has no effect with no `judgeModel`: the limit then
  ///     comes from the decision slot of `profile`.
  /// - Returns: The checker.
  static func makeRuleChecker(
    profile: LanguageModelProfile, judgeModel: (any DecisionModel)? = nil,
    judgeStateLimit: DecisionStateLimit = .noCut
  ) -> RuleChecker {
    let decider: @Sendable (DecisionState) -> DecisionSession
    let stateLimit: DecisionStateLimit
    if let judgeModel {
      decider = { DecisionSession(model: judgeModel, state: $0) }
      stateLimit = judgeStateLimit
    } else {
      decider = { profile.decision.makeSession(state: $0) }
      stateLimit = DecisionStateLimit(modelCap: profile.decision.maximumStateTokens)
    }
    // The audit records live as long as the checker, which is one for each agent: no count is
    // named, because no source gives one (card ^eww6mv5).
    return RuleChecker(
      judge: RuleJudge(decider: decider, stateLimit: stateLimit),
      embedder: ProfileEmbedding(embedder: profile.embedding), audit: .lifetimeOfChecker)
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
  /// ``ruleRegistry``, its gate and its `rules` operations, both with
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
  /// - Returns: The gate and the operations.
  /// - Throws: `CancellationError` when the task is cancelled, or the error
  ///   of the schema build of the operations or of their endpoint.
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

/// The rules of one session: its gate and its `rules` operations, over one rule
/// book.
struct SessionRules {
  /// The gate of the session.
  let gate: RuleGate

  /// The `rules` operations of the session: the group `rules` and the `rules`
  /// endpoint, no model tool.
  let tool: RulesTool
}
