import Foundation
import FoundationModels
import FoundationModelsAgents
import FoundationModelsCodeContext
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRanker
import FoundationModelsRouter
import FoundationModelsRules
import FoundationModelsSkills

/// The surface one session mounts: the composed
/// tools in mount order, and the pool that holds every MCP server, spawned
/// subprocess and the attached surface refresher.
///
/// The session lifecycle owns the pool: after the session sweep it calls
/// `MCPServerPool.shutdownAll()`, which stops the refresher first, then
/// disconnects each server and ends each subprocess. A surface with no MCP
/// server holds an empty pool, whose `shutdownAll()` does nothing.
public struct SessionSurface: Sendable {
  /// The composed tools, in mount order.
  public let tools: [any FoundationModels.Tool]

  /// The pool the session lifecycle shuts down after the session sweep.
  public let serverPool: MCPServerPool

  /// The mounted `tools.files.read` verb, or `nil` when the files
  /// section is off. The prompt's resource-link resolver reads
  /// through it, so a linked file is bounded by the same
  /// root set the model reads under.
  public let filesReadVerb: (any FoundationModels.Tool)?

  /// The host-owned live shell output stream, or
  /// `nil` when the shell section is off. The session start hands it
  /// to the terminal projection, the prompt reads settlements
  /// through its `snapshot(for:)`, and the session-close task calls
  /// its `finish()` at teardown.
  public let shellOutput: ShellOutputChunkStream?

  /// The lease of the session on the shared code context of its working
  /// directory, or `nil` when the `codeContext:` section is off.
  /// ``shutdown()`` gives the lease back.
  let codeContextLease: CodeContextLease?

  /// The lease of the session on the shared shell store of its store
  /// directory, or `nil` when the shell section is off. ``shutdown()``
  /// gives the lease back.
  let shellStoreLease: ShellStoreLease?

  /// The background connect of the MCP servers of the session, or `nil` for a surface that the
  /// catalog did not compose. The session does not wait for the servers: the first prompt does
  /// (``MCPBackgroundConnect/waitUntilSettled()``).
  let mcpConnect: MCPBackgroundConnect?

  /// The outcome of each MCP server of the session now, in mount order: the
  /// config-derived servers first, then the client-supplied servers, then
  /// the refused client-supplied servers that have a name. A server that still
  /// connects has the result `connecting`. The MCP server status report of the session
  /// reads the table and its changes.
  var mcpServerOutcomes: [MCPComposition.ServerOutcome] {
    mcpConnect?.outcomes ?? []
  }

  /// The MCP servers of the session that connect or are connected, in mount order. A server that
  /// failed is not one of them. Only a read needs them, for example the check of their user
  /// presence; the ``serverPool`` owns their shutdown.
  var mcpServers: [FoundationModelsMultitool.MCPServer] {
    mcpConnect?.attachableServers ?? []
  }

  /// Waits until no MCP server of the session connects, or until the task is cancelled.
  ///
  /// - Throws: `CancellationError` after a cancel of the task.
  func waitForMCPServers() async throws {
    try await mcpConnect?.waitUntilSettled()
  }

  /// The settle period of the root session of this surface, in seconds:
  /// the ``CatalogContext/inlineSettleGrace`` that the surface also gave
  /// the agent environment. The session lifecycle gives it to
  /// `RoutedLLM.makeBudgetedSession(...inlineSettleGrace:)`, thus a
  /// `start agent` call of the root session and the background calls of
  /// each agent run wait for the same period.
  public let inlineSettleGrace: TimeInterval

  /// The mounted `agents` tool, its runner and its environment, or `nil`
  /// for a surface that the catalog did not compose, such as the empty
  /// surface of a replay-only session.
  let agents: AgentsMount?

  /// The join of each tool run of the session to its SDK tool call (tasks
  /// ^9xk3xf4 and ^zbcrex8). The surface owns it, because the shell output
  /// stream and the agent environment of the surface live for the whole
  /// session. The projection of each prompt writes the entries of the root
  /// runs, the agent environment writes the entries of the runs of each
  /// agent run, and the terminal stream of the session reads each entry.
  let runCallJoins: RunCallJoinTable

  /// The staging of the root `runCode`, which applies the selection of the
  /// session agent to each staged registry (``SessionRegistryStaging``), or
  /// `nil` for a surface that the catalog did not compose.
  let registryStaging: SessionRegistryStaging?

  /// The rule gate of the session (card ^bvb4ck3), or `nil` for a surface
  /// that the catalog composed with no gate, such as the empty surface of a
  /// replay-only session. The hook of the gate and the GraphQL tunnel read
  /// it; a nested session reads the gate of the surface of its parent.
  let ruleGate: RuleGate?

  /// The close of each mount of the session tool factories
  /// (``SessionOperationMount/close``), in mount order. The surface owns
  /// them, so ``shutdown()`` awaits each one.
  let mountCloses: [@Sendable () async -> Void]

  /// Makes a session surface with no MCP server outcome and no `agents`
  /// tool.
  ///
  /// - Parameters:
  ///   - tools: The composed tools, in mount order.
  ///   - serverPool: The pool the session lifecycle shuts down.
  ///   - filesReadVerb: The mounted read verb, or `nil` when the
  ///     files section is off.
  ///   - shellOutput: The host-owned live shell output stream, or
  ///     `nil` when the shell section is off.
  ///   - inlineSettleGrace: The settle period of the root session.
  ///     Defaults to ``CatalogContext/defaultInlineSettleGrace``.
  public init(
    tools: [any FoundationModels.Tool],
    serverPool: MCPServerPool,
    filesReadVerb: (any FoundationModels.Tool)? = nil,
    shellOutput: ShellOutputChunkStream? = nil,
    inlineSettleGrace: TimeInterval = CatalogContext.defaultInlineSettleGrace
  ) {
    self.init(
      tools: tools, serverPool: serverPool, filesReadVerb: filesReadVerb,
      shellOutput: shellOutput, codeContextLease: nil, shellStoreLease: nil,
      mcpConnect: nil, inlineSettleGrace: inlineSettleGrace, agents: nil,
      runCallJoins: RunCallJoinTable())
  }

  /// Makes a session surface.
  ///
  /// - Parameters:
  ///   - tools: The composed tools, in mount order.
  ///   - serverPool: The pool the session lifecycle shuts down.
  ///   - filesReadVerb: The mounted read verb, or `nil` when the
  ///     files section is off.
  ///   - shellOutput: The host-owned live shell output stream, or
  ///     `nil` when the shell section is off.
  ///   - codeContextLease: The lease of the session on the code context
  ///     of its working directory, or `nil` when the code context section
  ///     is off.
  ///   - shellStoreLease: The lease of the session on the shell store of
  ///     its store directory, or `nil` when the shell section is off.
  ///   - mcpConnect: The background connect of the MCP servers, or `nil` for none.
  ///   - inlineSettleGrace: The settle period of the root session.
  ///   - agents: The mounted `agents` tool, or `nil` for a surface that
  ///     the catalog did not compose.
  ///   - runCallJoins: The join table of the session, which the agent
  ///     environment of `agents` writes.
  ///   - registryStaging: The staging of the root `runCode`, or `nil` for
  ///     none. `nil` by default.
  ///   - ruleGate: The rule gate of the session, or `nil` for none. `nil`
  ///     by default.
  ///   - mountCloses: The close of each mount of the session tool
  ///     factories. Empty by default.
  init(
    tools: [any FoundationModels.Tool],
    serverPool: MCPServerPool,
    filesReadVerb: (any FoundationModels.Tool)?,
    shellOutput: ShellOutputChunkStream?,
    codeContextLease: CodeContextLease?,
    shellStoreLease: ShellStoreLease?,
    mcpConnect: MCPBackgroundConnect?,
    inlineSettleGrace: TimeInterval,
    agents: AgentsMount?,
    runCallJoins: RunCallJoinTable,
    registryStaging: SessionRegistryStaging? = nil,
    ruleGate: RuleGate? = nil,
    mountCloses: [@Sendable () async -> Void] = []
  ) {
    self.mountCloses = mountCloses
    self.ruleGate = ruleGate
    self.registryStaging = registryStaging
    self.tools = tools
    self.serverPool = serverPool
    self.filesReadVerb = filesReadVerb
    self.shellOutput = shellOutput
    self.codeContextLease = codeContextLease
    self.shellStoreLease = shellStoreLease
    self.mcpConnect = mcpConnect
    self.inlineSettleGrace = inlineSettleGrace
    self.agents = agents
    self.runCallJoins = runCallJoins
  }

  /// This surface with `hostTools` after its own tools
  /// (``RoutedACPAgent/registerHostTools(_:)``). Each other part does not
  /// change.
  ///
  /// - Parameter hostTools: The tools of the host, in order.
  /// - Returns: The surface with the host tools.
  func appending(hostTools: [any FoundationModels.Tool]) -> SessionSurface {
    guard !hostTools.isEmpty else { return self }
    return replacing(tools: tools + hostTools, agents: agents)
  }

  /// This surface with `tools` and `agents` in place of its own. Each other
  /// part does not change.
  ///
  /// - Parameters:
  ///   - tools: The tools of the new surface, in mount order.
  ///   - agents: The `agents` mount of the new surface.
  /// - Returns: The new surface.
  func replacing(tools: [any FoundationModels.Tool], agents: AgentsMount?) -> SessionSurface {
    SessionSurface(
      tools: tools,
      serverPool: serverPool,
      filesReadVerb: filesReadVerb,
      shellOutput: shellOutput,
      codeContextLease: codeContextLease,
      shellStoreLease: shellStoreLease,
      mcpConnect: mcpConnect,
      inlineSettleGrace: inlineSettleGrace,
      agents: agents,
      runCallJoins: runCallJoins,
      registryStaging: registryStaging,
      ruleGate: ruleGate,
      mountCloses: mountCloses)
  }

  /// This surface as the entry of a closed session keeps it: no tool, no endpoint of a registry
  /// mount, no close of a mount and no staging. Each of them holds the
  /// graph of a group or the registry of the session, and the closed session needs none of them.
  /// The `agents` mount, the shell stream, the pool and each other part stay, so a read of the
  /// closed entry (its stopped runs, its MCP outcomes) still works.
  ///
  /// - Returns: The surface of the closed session.
  func closedCopy() -> SessionSurface {
    SessionSurface(
      tools: [],
      serverPool: serverPool,
      filesReadVerb: filesReadVerb,
      shellOutput: shellOutput,
      codeContextLease: codeContextLease,
      shellStoreLease: shellStoreLease,
      mcpConnect: mcpConnect,
      inlineSettleGrace: inlineSettleGrace,
      agents: agents,
      runCallJoins: runCallJoins,
      ruleGate: ruleGate)
  }

  /// Makes a surface that mounts nothing: no tool, no MCP server, no
  /// shell and no code context. A replay-only session gets it, because
  /// its working directory does not exist and each mount can make it.
  ///
  /// - Returns: The empty surface.
  static func makeEmpty() -> SessionSurface {
    SessionSurface(tools: [], serverPool: MCPServerPool())
  }

  /// Cancels each agent run of the surface, waits for each run to close
  /// its session, and starts no more runs. Then it stops the tasks of the
  /// `agents` tool that follow the reloads of the agent registry.
  ///
  /// `RoutedSession.close()` does not know the runs that a `start agent`
  /// call started, thus the session lifecycle calls this before it closes
  /// the root session. The announcer of the runs stops first, so no
  /// announcement leaves for a session that is closing. A second call does
  /// nothing more.
  ///
  /// A user close of a session cancels the runs of that session first, with
  /// `AgentRunner.cancelRuns(caller:)`: each run marks its session as ended with the reason
  /// cancelled. A shutdown of the process gives no caller. Then only `stop()` runs: it marks no
  /// run as ended and posts no result, so a restart restores the run. The shutdown never calls
  /// `cancelRuns`.
  ///
  /// The follow tasks of the tool end here too (`AgentsTool.stopFollowing()`). A cancel alone
  /// ends such a task later, and until then it can hold the runner, the environment of the runs
  /// and the graph of each group.
  ///
  /// - Parameter callers: The sessions whose runs a user ends. The default is none.
  public func stopAgentRuns(cancellingCallers callers: [ULID] = []) async {
    await agents?.announcer.stop()
    for caller in callers {
      await agents?.runner.cancelRuns(caller: caller)
    }
    await agents?.runner.stop()
    await agents?.tool.stopFollowing()
  }

  /// Releases what the surface holds outside the session: it stops the
  /// agent runs, the watch of the agent registry, the watch of the skills
  /// registry and the watch of the rule book of the session (the book stays
  /// readable; the agent keeps the entry of a closed session), then it
  /// closes each mount of the session tool factories (``mountCloses``), then
  /// gives back its leases on the code context and on the shell store, then
  /// it shuts the server pool down. The agent registry and
  /// the skills registry keep their last catalogs. The code context stops,
  /// and the shell store registry drops the shell store, when this was its
  /// last lease; another session of the same working directory keeps each one.
  /// The session lifecycle calls this after the session sweep: a pool
  /// shutdown before the sweep drops the transports that the settling runs
  /// still need.
  public func shutdown() async {
    await stopAgentRuns()
    await StartedSessionParts(
      agentRegistry: agents?.registry, skillsRegistry: agents?.environment.skills,
      ruleBook: ruleGate?.book, marketplaces: agents?.marketplaces,
      codeContextLease: codeContextLease,
      shellStoreLease: shellStoreLease, serverPool: serverPool, mountCloses: mountCloses
    ).stop()
  }
}

/// The tool catalog: the one place where this package
/// composes the tool surface a session mounts.
///
/// ══════════════════════════════════════════════════════════════════
///   ADD NEW CAPABILITIES HERE — and only here.
///   1. Decode the module's config section (a ``ToolSection`` in ``ToolsConfiguration``).
///   2. Append its `with…()` call to `makeRegistry(context:)` below.
///   3. Add a row to the table in README.md § Tools.
///   Nothing else in this package needs to change.
/// ══════════════════════════════════════════════════════════════════
///
/// The enable and disable rule is honored here. Each built-in capability
/// is on unless its section sets it off, so absence enables. A
/// capability whose section decodes as off gets no `with…()` call, is not
/// constructed, and never reaches the model.
public enum ToolCatalog {
  /// The dotfolder name the skills stack roots at:
  /// `<workingDirectory>/.skills` for the project layer. The user layer
  /// is `$XDG_CONFIG_HOME/skills` of an XDG home, and `<synced>/skills`
  /// of a custom home (``SettingsFolders``, ``AgentHome``).
  static let skillsDotfolderName = "skills"

  /// The dotfolder name the agents stack roots at:
  /// `<workingDirectory>/.agents` for the project layer. The user layer
  /// is `$XDG_CONFIG_HOME/agents` of an XDG home, and `<synced>/` of a
  /// custom home (``SettingsFolders``, ``AgentHome``). Each layer holds the agent folders
  /// `<id>/AGENT.md` and `agents/<id>/AGENT.md`, and its root `AGENT.md`
  /// is the default agent.
  static let agentsDotfolderName = "agents"

  /// The surface path of the files read verb, the door the prompt's
  /// resource-link resolver reads through.
  static let filesReadVerbPath = "files.read"

  /// The noun the `code` tool of the code context mounts under (CodeContext
  /// step 5: one tool in place of `code_search`, `code_navigation` and
  /// `code_index`). Multitool gives each operation of its model view its own
  /// verb, so they render at `tools.code.<verb>`: `search`, `searchSymbols`
  /// and `detectProjects`. The tool also gives the GraphQL group `code` of
  /// the one `codeContext` endpoint of the session, under the same noun
  /// (``composeCodeContext(into:context:)``); each other operation is a field
  /// of that group.
  static let codeContextGroupName = CodeTool.name

  /// The name of the `agents` tool of a session.
  static let agentsToolName = "agents"

  /// The Multitool group of the files capability. The group gives no
  /// endpoint, thus the `tools:` and `disallowedTools:` keys of an agent can
  /// remove it, as they remove `shell` or `web` (decision of 2026-11-14).
  /// The read verb of the resource links of a prompt
  /// (``SessionSurface/filesReadVerb``) comes from the full registry, and
  /// stays when the agent removes the group.
  static let filesGroupName = "files"

  /// The tool group of the MCP tools in the skills template values
  /// (``skillsTemplateContext(_:mode:sessionAgent:)``).
  static let mcpGroupName = "mcp"

  /// The tools that give an endpoint (D90 (c)). The `tools:` and
  /// `disallowedTools:` keys of a session agent cannot remove them
  /// (``SessionToolSelection``). `settings` and `kanban` are nouns in the
  /// registry of `runCode`; `sessions` is a top-level tool
  /// (``makeSessionsTool(context:)``); `rules` is a group of the registry of
  /// each session and no model tool (``CatalogMounts``, card ^4gj3a0j), so the
  /// name keeps that group.
  /// `files` is not one of them (``filesGroupName``).
  static let endpointToolNames: Set<String> = [
    agentsToolName, SkillOutputProtection.skillsToolName, "sessions", "kanban", RulesTool.toolName,
    SettingsGraph.endpointName, ModelsGraph.endpointName, NoOpToolCall.runCodeToolName,
    MarketplacesGraph.endpointName, mcpServersToolName,
  ]

  /// The discovery half of `runCode`. The description of `runCode` tells the
  /// model to call it, thus it stays when `runCode` stays.
  static let searchToolsName = "searchTools"

  /// The model tool `graphql` of Multitool (M5): it runs one GraphQL
  /// document on the composed `sah` endpoint of the session. Each session
  /// mounts it beside `runCode` (`MultiTool.Registry.makeSessionToolsAndStaging`),
  /// and the rule gate checks each marked field of it
  /// (``makeRegistry(context:catalog:)``). No host tool of ours has this name.
  static let graphQLToolName = "graphql"

  /// The tools that a session agent cannot remove: the endpoint tools,
  /// `searchTools` and `graphql`.
  static let alwaysOnToolNames = endpointToolNames.union([searchToolsName, graphQLToolName])

  /// How a registry build treats the MCP servers.
  enum MCPConnecting: Sendable {
    /// The build connects the servers, waits until each one settled, and mounts the connected
    /// ones in the registry. A caller that reads the finished registry uses this form, for example
    /// a test or the `doctor` probe.
    case waitForServers

    /// The build mounts no MCP server and connects none. The session surface starts the connect
    /// in the background after it made its refresher (``ToolCatalog/composeSurface(context:built:parts:started:)``).
    case inBackground
  }

  /// One built registry and the MCP composition around it: the recorded
  /// registrations for a rebuild, the pool that owns the servers, the
  /// connected servers for the refresher, and the outcome of each server.
  struct BuiltRegistry {
    /// The built registry, whose session tools a session mounts.
    let registry: MultiTool.Registry

    /// The recorded registrations of the build, which a surface
    /// rebuild renders again.
    let source: MultiTool.RegistrySource

    /// The pool that holds every MCP server the build recorded and
    /// every subprocess the composition spawned.
    let pool: MCPServerPool

    /// The background connect of the MCP servers of the composition: the table of the outcomes
    /// of the servers, and the servers themselves.
    let mcpConnect: MCPBackgroundConnect

    /// The MCP servers that connected, in mount order. A build that waited for the servers
    /// (``MCPConnecting/waitForServers``) has each connected server here.
    var mcpServers: [FoundationModelsMultitool.MCPServer] {
      mcpConnect.connectedServers
    }

    /// The outcome of each MCP server of the composition, in mount
    /// order, now.
    var mcpServerOutcomes: [MCPComposition.ServerOutcome] {
      mcpConnect.outcomes
    }

    /// The host-owned live shell output stream the build handed to
    /// `withShell(outputChunkStream:)`, or `nil`
    /// when the shell section is off.
    let shellOutput: ShellOutputChunkStream?

    /// The lease of the build on the code context of the working
    /// directory, or `nil` when the `codeContext:` section is off.
    let codeContextLease: CodeContextLease?

    /// The lease of the build on the shared shell store of its store
    /// directory, or `nil` when the shell section is off.
    let shellStoreLease: ShellStoreLease?

    /// The `ask` tool that the build mounts under the noun `ask`, or `nil`
    /// in a headless session (``makeAskTool(context:)``). The session gives
    /// the same instance as a direct tool.
    let askTool: AskTool?
  }

  /// What the shell mount of one session holds: the live output stream
  /// and the lease on the shared store.
  struct ShellMount: Sendable {
    /// The host-owned live view of every shell run of the session.
    let output: ShellOutputChunkStream

    /// The lease of the session on the shared shell store.
    let storeLease: ShellStoreLease
  }

  /// Builds the composed session surface: the Multitool session tools —
  /// `searchTools` and `runCode`, in that mount order — the
  /// appended standalone `skills` tool, the appended
  /// standalone `agents` tool (``AgentsComposition``), and the server pool
  /// behind the mounted MCP verbs.
  ///
  /// A session with a person also gets the standalone `ask` tool, the same
  /// instance that the registry mounts under the noun `ask`
  /// (``makeAskTool(context:)``); a headless session has none.
  ///
  /// The `skills` tool and the `agents` tool are always on. The `skills`
  /// tool of the root session is `AgentEnvironment.skillsTool`: the session
  /// makes it from the one skills registry of the session
  /// (``SessionSkillsTool``), the environment gets it, and each agent run
  /// gets the same tool.
  ///
  /// The catalog parts come before the registry (cards ^hc9q8th, ^z45pcx5):
  /// the skills source, the `skills` tool, the agent registry, the
  /// `marketplaces` endpoint, the `mcpServers` tool and the `sessions` tool.
  /// The registry mounts the catalog nouns of the session (``CatalogMounts``),
  /// so the model tool `graphql` reads the group of each one, and the same
  /// `skills`, `mcpServers` and `sessions` tools are top-level tools of the
  /// session. The `marketplaces` endpoint has no model tool (Marketplaces
  /// step 5): the registry mounts its group, and the tunnel reaches that
  /// group (``SessionSurface/registryGraphQLGroups``).
  ///
  /// The MCP servers connect inside ``makeRegistry(context:catalog:)``, before
  /// the registry build, because Router's tool-instancing pipeline is
  /// synchronous. The surface refresher starts after the
  /// session tools are made and attaches to the pool, so a
  /// `tools/list_changed`, a reconnect, or a late catalog reaches the
  /// surface at the next submission boundary with no further host action.
  ///
  /// The mount takes two slots of the resolved profile: `flash` is the
  /// librarian every `searchTools` selection runs on (see
  /// ``makeSearchSelection(profile:)``), and `embedding` is the handle
  /// the discovery and did-you-mean searchers rank with. Without the
  /// embedder the registry reports `no embedder configured` on every
  /// search and ranks by keywords alone. The catalog is embedded at the
  /// first search, so the call still starts no task.
  ///
  /// - Parameters:
  ///   - context: What the builder calls need — the session root set,
  ///     the decoded configuration, the resolved profile, and the
  ///     client's per-session MCP servers.
  ///   - skills: The skills source the session already made, so the
  ///     `skills` tool, the slash-command source and the agent runs read
  ///     one registry and one marketplace store. With `nil`, the call
  ///     makes its own through ``makeSkillsSource(context:)``.
  ///   - agentRegistry: The loaded agent registry the session already
  ///     resolved its session agent from, so the `agents` tool and the
  ///     session agent read one catalog. With `nil`, the call makes and
  ///     loads its own.
  /// - Returns: The composed surface.
  /// - Throws: Whatever the registry build, the session-tool
  ///   construction, the skills assembly, or the agents composition
  ///   throws. An MCP server that fails to connect does not throw: its
  ///   outcome is `.failed`. Before the error goes to the caller, the
  ///   function stops the parts that it started (``StartedSessionParts``):
  ///   the leases and the server pool of the build, the agent runs, the
  ///   skills source that it made, and the agent registry that it loaded. A
  ///   part that the caller gave stays with the caller.
  public static func sessionSurface(
    context: CatalogContext, skills: SkillsSource? = nil, agentRegistry: AgentRegistry? = nil
  ) async throws -> SessionSurface {
    // Until the surface owns them, an error stops the parts that this
    // function started. The parts that the caller gave stay with the caller.
    var started = StartedSessionParts()
    do {
      let parts = try await makeCatalogParts(
        context: context, skills: skills, agentRegistry: agentRegistry, started: &started)
      let built = try await makeRegistry(
        context: context,
        catalog: try CatalogMounts.make(context: context.groups, parts: parts),
        connecting: .inBackground)
      started.add(built)
      return try await composeSurface(
        context: context, built: built, parts: parts, started: &started)
    } catch {
      await started.stop()
      throw error
    }
  }

  /// The parts of a session that the registry mounts as catalog nouns
  /// (``CatalogMounts``), and that the surface gets too. They come before the
  /// registry (card ^hc9q8th).
  struct CatalogParts {
    /// The skills source of the session.
    let skills: SkillsSource

    /// The one `skills` tool of the session, over the registry of ``skills``.
    let skillsTool: SessionSkillsTool

    /// The loaded agent registry of the session.
    let agentRegistry: AgentRegistry

    /// The `marketplaces` endpoint of the folder of the session, or `nil` for none.
    let marketplaces: MarketplacesGraph?

    /// The `mcpServers` tool of the session, or `nil` for none.
    let mcpServers: MCPServersTool?

    /// The `sessions` tool of the session, or `nil` for none.
    let sessions: SessionsTool?
  }

  /// Makes the catalog parts of a session. It adds each part that it starts
  /// to `started`.
  ///
  /// - Parameters:
  ///   - context: The session.
  ///   - skills: The skills source of the caller, or `nil` to make one. A
  ///     source that this function makes joins `started`.
  ///   - agentRegistry: The loaded agent registry of the caller, or `nil` to
  ///     load one (``AgentsComposition/loadedAgentRegistry(context:marketplaces:)``).
  ///     A registry that this function loads joins `started`.
  ///   - started: The parts that the surface composition started.
  /// - Returns: The parts.
  /// - Throws: Whatever the `skills` tool (``SessionSkillsTool/make(context:skills:)``),
  ///   the load of the agent registry, the `marketplaces` endpoint, the
  ///   `mcpServers` tool or the `sessions` tool throws.
  private static func makeCatalogParts(
    context: CatalogContext, skills: SkillsSource?, agentRegistry: AgentRegistry?,
    started: inout StartedSessionParts
  ) async throws -> CatalogParts {
    let skillsSource: SkillsSource
    if let skills {
      skillsSource = skills
    } else {
      skillsSource = await makeSkillsSource(context: context)
      started.add(skillsSource)
    }
    let skillsTool = try await SessionSkillsTool.make(context: context, skills: skillsSource)
    let registry: AgentRegistry
    if let agentRegistry {
      registry = agentRegistry
    } else {
      registry = try await AgentsComposition.loadedAgentRegistry(
        context: context.groups, marketplaces: skillsSource.marketplaces)
      started.agentRegistry = registry
    }
    return CatalogParts(
      skills: skillsSource, skillsTool: skillsTool, agentRegistry: registry,
      marketplaces: try makeMarketplacesGraph(skills: skillsSource),
      mcpServers: try makeMCPServersTool(context: context.groups),
      sessions: try makeSessionsTool(context: context.groups))
  }

  /// Builds the session surface over a built registry
  /// (``sessionSurface(context:skills:agentRegistry:)``). It adds each part
  /// that it starts to `started`.
  ///
  /// - Parameters:
  ///   - context: The session whose tools the surface composes.
  ///   - built: The built registry of the session.
  ///   - parts: The catalog parts of the session, which the registry mounts
  ///     too.
  ///   - started: The parts that the surface composition started.
  /// - Returns: The surface.
  /// - Throws: Whatever the session tools, the agents composition, the
  ///   `sessions` tool or the schema build of the
  ///   `codeContext` endpoint throws.
  private static func composeSurface(
    context: CatalogContext, built: BuiltRegistry, parts: CatalogParts,
    started: inout StartedSessionParts
  ) async throws -> SessionSurface {
    let selection = makeSearchSelection(profile: context.profile)
    let embedder = ProfileEmbedding(embedder: context.profile.embedding)
    let mountedAll = try built.registry.makeSessionToolsAndStaging(
      selection: selection, embedder: embedder)
    // Multitool 9bdf5c4a mounts a direct tool after the three doors for each noun that the host
    // registered with `withOperationTool` and that has a tool operation (`skills`, `mcpServers`,
    // `sessions`, ...). The session makes those tools itself (the standalone tools below), so the
    // surface keeps the three doors of the mount only: the tool surface of a session does not
    // change with the pin. The always-on names of the new mount are the lane `mount2`.
    let mounted = (
      tools: mountedAll.tools.filter { Self.mountDoorNames.contains($0.name) },
      staging: mountedAll.staging
    )
    // The messages of the surface show each message that the session directory delivers to a
    // session of the surface (ACPA-6).
    let runCallJoins = RunCallJoinTable(
      messages: SubagentMessageProjector(directory: context.sessionDirectory))
    // The refresher and the runs stage and read through the staging of the surface, so a refresh
    // after the session agent is known keeps its selection, and a run that starts after a late MCP
    // server connected has its verbs.
    let staging = SessionRegistryStaging(wrapping: mounted.staging)
    let mcpServerNames = await RegistrySelection.serverNames(of: built.mcpConnect.allServers)
    let agents = try await AgentsComposition.compose(
      context: context, skills: parts.skills, skillsTool: parts.skillsTool,
      agentRegistry: parts.agentRegistry,
      runTools: AgentsComposition.makeRunTools(
        registry: { staging.newest(or: built.registry) }, mcpServerNames: mcpServerNames,
        selection: selection, embedder: embedder, mounted: mounted.tools),
      runCallJoins: runCallJoins)
    started.agentRuns = agents
    let tools =
      mounted.tools
      + makeStandaloneTools(
        agents: agents, sessions: parts.sessions, mcpServers: parts.mcpServers,
        ask: built.askTool)
    // Nothing after this call throws, so a failed composition leaves no connect that runs.
    await startMCPConnect(of: built, staging: staging)
    return SessionSurface(
      tools: tools,
      serverPool: built.pool,
      filesReadVerb: built.registry.tools[Self.filesReadVerbPath],
      shellOutput: built.shellOutput,
      codeContextLease: built.codeContextLease,
      shellStoreLease: built.shellStoreLease,
      mcpConnect: built.mcpConnect,
      inlineSettleGrace: context.inlineSettleGrace,
      agents: agents,
      runCallJoins: runCallJoins,
      registryStaging: staging,
      ruleGate: context.ruleGate,
      mountCloses: context.sessionOperationTools.compactMap(\.close))
  }

  /// The names of the three doors of the Multitool mount: the tools of `makeSessionTools` that are
  /// no direct tool of a noun.
  static let mountDoorNames: Set<String> = ["searchTools", "runCode", "graphql"]

  /// Starts the background connect of the MCP servers of a built registry. Each server that
  /// connects goes into the pool of the session and into the registry through a surface refresher
  /// (`SurfaceRefresher.addServer(_:)`), and the staged registry applies at the next submission
  /// boundary. A roster with no server starts nothing.
  ///
  /// The pool gets the connect as its attachment: a shutdown of the pool stops the connect, and
  /// then the refresher, before it closes a server.
  ///
  /// - Parameters:
  ///   - built: The built registry of the session, which holds no MCP server yet.
  ///   - staging: The staging of the surface, where the refresher stages each new registry.
  private static func startMCPConnect(
    of built: BuiltRegistry, staging: SessionRegistryStaging
  ) async {
    let connect = built.mcpConnect
    guard !connect.allServers.isEmpty else {
      return
    }
    let refresher = SurfaceRefresher(source: built.source, staging: staging, servers: [])
    refresher.start()
    let pool = built.pool
    await pool.attach(attachment: connect)
    connect.start(owning: refresher) { server, processes in
      await pool.add(server: server)
      for process in processes {
        await pool.add(process: process)
      }
      try await refresher.addServer(server)
    }
  }

  /// The standalone tools that follow the Multitool session tools, in
  /// mount order: the `skills` tool of the agent environment, the `agents`
  /// tool, then the `sessions` tool, the `mcpServers`
  /// tool and the `ask` tool when the session has them.
  ///
  /// - Parameters:
  ///   - agents: The `agents` mount of the session.
  ///   - sessions: The `sessions` tool of the session, or `nil` for none.
  ///   - mcpServers: The `mcpServers` tool of the session, or `nil` for none.
  ///   - ask: The `ask` tool that the registry of the session mounts, or
  ///     `nil` for none (a headless session).
  /// - Returns: The standalone tools, in mount order.
  static func makeStandaloneTools(
    agents: AgentsMount, sessions: SessionsTool? = nil,
    mcpServers: MCPServersTool? = nil, ask: AskTool? = nil
  ) -> [any FoundationModels.Tool] {
    let optional: [(any FoundationModels.Tool)?] = [sessions, mcpServers, ask]
    return [agents.environment.skillsTool, agents.tool] + optional.compactMap { $0 }
  }

  /// The `marketplaces` endpoint of a session, the endpoint of the marketplaces
  /// of its working directory (``MarketplaceLease``). It has no model tool
  /// (Marketplaces step 5): the registry mounts its group (``CatalogMounts``),
  /// so a model of the session and of each of its agent runs reaches it with
  /// the `graphql` tool, and the session gives the endpoint to its clients.
  ///
  /// - Parameter skills: The skills source of the session.
  /// - Returns: The endpoint, or `nil` when the session has no marketplaces of
  ///   an agent.
  /// - Throws: The error of the schema of the endpoint.
  static func makeMarketplacesGraph(skills: SkillsSource) throws -> MarketplacesGraph? {
    try (skills.marketplaces as? MarketplaceLease)?.endpoint.map { try $0.get() }
  }

  /// The `mcpServers` tool of a session: a Multitool `MCPServersTool` over
  /// the one MCP server registry of the agent
  /// (``CatalogContext/mcpServerRegistry``). It is a top-level tool, thus
  /// the session gives its `mcpServers` GraphQL endpoint. Each tool over
  /// the same registry gives the same endpoint instance. The tool asks the
  /// user to approve each new server and each new command, args or url.
  ///
  /// - Parameter context: The catalog context of the session.
  /// - Returns: The tool, or `nil` when the context has no registry.
  /// - Throws: The error of the operation table of `MCPServersTool`.
  static func makeMCPServersTool(context: CatalogGroupContext) throws -> MCPServersTool? {
    try context.mcpServerRegistry.map { try MCPServersTool(registry: $0) }
  }

  /// The names that an MCP server cannot have: the top-level tools, the
  /// tool groups of the agent, and the catalog groups of the registry
  /// (``CatalogMounts``), whose nouns the registry owns.
  static let reservedMCPServerNames: Set<String> = alwaysOnToolNames.union([
    filesGroupName, "shell", "git", "web", "environment", codeContextGroupName, mcpGroupName, mcpServersToolName, SchedulesGraph.endpointName,
    askToolName,
  ])

  /// The name of the `mcpServers` tool.
  static let mcpServersToolName = "mcpServers"

  /// The name of the `ask` tool of Multitool (`AskTool`), its noun in the
  /// registry, and its template group (`tools.ask.enabled`). Multitool keeps
  /// its own name internal, thus the host names it here.
  static let askToolName = "ask"

  /// The `ask` tool of a session (card ^s5ars3s): a Multitool `AskTool`
  /// when a person is present, and `nil` in a headless session, where no
  /// person can answer a question.
  ///
  /// The registry mounts the tool under its noun
  /// (`MultiTool.Builder.withAsk(_:)`), and the session gives the same
  /// instance as a direct tool (``makeStandaloneTools(agents:sessions:mcpServers:ask:)``).
  ///
  /// - Parameter context: The parts of the session that the registry needs.
  /// - Returns: The tool, or `nil` in a headless session.
  /// - Throws: The error of the operation table of `AskTool`.
  static func makeAskTool(context: CatalogGroupContext) throws -> AskTool? {
    context.userPresence == .headless ? nil : try AskTool()
  }

  /// The `sessions` tool of a session: a Multitool `SessionsTool` over the
  /// session directory of the agent (``CatalogContext/sessionDirectory``).
  /// It is a top-level tool, thus the session gives its `sessions` GraphQL
  /// endpoint: the Pinned and Recent lists of the server and the switch to
  /// a session (ACPA-9, D118). Each tool over the same directory gives the
  /// same endpoint instance, thus all sessions share one cursor sequence.
  /// The tool gets the transcript exporter of the agent
  /// (``CatalogContext/transcriptExporter``) for its `export session`
  /// operation, and gives it to that endpoint for the `export` field
  /// (`SessionsGraph.endpoint(of:exporter:searcher:sharer:externalSessionHost:)`,
  /// D202).
  /// In the same way, it gets the transcript searcher of the agent
  /// (``CatalogContext/transcriptSearcher``) for its `search sessions`
  /// operation and the `searchSessions` field (D207), the sharer of the
  /// host (``CatalogContext/sessionSharer``) for its `share session`,
  /// `update share` and `stop sharing` operations (D208), and the host of
  /// the external sessions (``CatalogContext/externalSessionHost``) for the
  /// external session operations and fields (D212), and the host of the reasoning effort
  /// (``CatalogContext/reasoningEffortHost``) for the `reasoningEffort` of `edit session` and
  /// of the `Session` type.
  ///
  /// The registry of the session mounts the same tool under the noun
  /// `sessions` (``CatalogMounts``, card ^z45pcx5), so the model tool
  /// `graphql` reads the group `sessions` of the same endpoint.
  ///
  /// - Parameter context: The catalog context of the session.
  /// - Returns: The tool, or `nil` when the context has no directory.
  /// - Throws: The error of the operation table of `SessionsTool`.
  static func makeSessionsTool(context: CatalogGroupContext) throws -> SessionsTool? {
    guard let directory = context.sessionDirectory else {
      return nil
    }
    let tool = try SessionsTool(
      directory: directory, exporter: context.transcriptExporter,
      searcher: context.transcriptSearcher, sharer: context.sessionSharer,
      externalSessionHost: context.externalSessionHost,
      messageSource: context.transcriptMessageSource,
      reasoningEffortHost: context.reasoningEffortHost)
    return tool
  }

  /// The `settings` mount of a session: a ``SettingsTool`` over the one
  /// endpoint of the agent (``CatalogContext/settingsEndpoint``) and the
  /// working directory of the session. The tool builds no schema of its
  /// own, thus each session of an agent runs on one endpoint instance and
  /// one cursor sequence.
  ///
  /// - Parameter context: The catalog context of the session.
  /// - Returns: The tool, or `nil` when the context has no endpoint.
  static func settingsTool(in context: CatalogGroupContext) -> SettingsTool? {
    context.settingsEndpoint.map { endpoint in
      SettingsTool(endpoint: endpoint, sessionDirectory: context.workingDirectory)
    }
  }

  /// Builds the Multitool registry over the enabled capability modules.
  ///
  /// Each enabled section becomes one builder call:
  /// `files` works on the session root set through
  /// `withFiles(root:additionalRoots:folderWatch:)`, its change feed watches with the
  /// folder watcher of the host (``CatalogContext/folderWatcher``), and its
  /// search verbs skip each path that `tools.files.exclude` names (an exclude list that is
  /// `nil` excludes no path; the loader puts the dotfolder default in
  /// before the catalog sees the configuration), `shell` runs each command
  /// with no sandbox, by default in the session working directory, `web`
  /// mounts `tools.web.search` and `tools.web.read` with the providers
  /// that ``CatalogContext/environment`` and `tools.web.apiKeys` select (see
  /// ``WebComposition``), `git` mounts the read-only `tools.git` verbs
  /// over the session working directory through `withGit(root:folderWatch:)`, its change feed
  /// watching with the folder watcher of the host,
  /// `environment` mounts the read-only `tools.environment` verbs
  /// (`variables`, `os` and `now`) through `withEnvironment()`, and
  /// `mcp` composes the config-derived servers with the client's
  /// per-session ones, connects each one, and records the
  /// spawned subprocesses in the builder's pool. `codeContext` leases the
  /// shared `CodeContext` of the session working directory
  /// (``composeCodeContext(into:context:)``), and mounts the operations of
  /// its `code` tool as the verbs of the noun `tools.code`, with the group `code`.
  /// With a ``CatalogContext/snapshotStore``, `snapshots` mounts the
  /// `tools.snapshots` verbs (`take` and `rollback`; the list is the GraphQL group) over the
  /// snapshot store of the agent. It has no config section.
  /// The `tools.graphql` call inside a `runCode` snippet passes the door of Multitool
  /// (``GraphQLDocumentDoor``) before it runs.
  /// With a ``CatalogContext/settingsEndpoint``, the session gets its own
  /// ``SettingsTool`` over that one endpoint and its working directory,
  /// under the noun `settings` (ACPA-17, D100 (f); ``settingsTool(in:)``).
  /// The operation of the tool is GraphQL only (card ^hz0xypm): the mount gives the group
  /// `settings` and no verb, and a model uses the `graphql` tool.
  /// It has no config section.
  ///
  /// When a person is present (``CatalogContext/userPresence`` is not
  /// `headless`), the registry mounts the `ask` tool of Multitool under the
  /// noun `ask` (`tools.ask.confirm`, card ^s5ars3s;
  /// ``makeAskTool(context:)``), and ``BuiltRegistry/askTool`` gives the
  /// same instance for the direct tool of the session. A headless session
  /// has no `ask` noun. It has no config section.
  ///
  /// The builder gets the tool mode and the sandbox probe of the context,
  /// and checks the mode against the probe before it registers a tool. In
  /// ``FoundationModelsExtras/ToolMode/sandboxed`` the registry gets no
  /// tool that starts a child process (ACPA-19b, D131): no shell
  /// (``composeShell(into:context:)``), no stdio MCP server (the MCP
  /// composition refuses each one before the connect step), and no code
  /// context (``composeCodeContext(into:context:)``).
  ///
  /// - Parameters:
  ///   - context: What the builder calls need.
  ///   - catalog: The catalog nouns of the session (``CatalogMounts``). The
  ///     default has none.
  /// - Returns: The built registry and the MCP composition around it.
  /// - Throws: Whatever the shell store, the `ask` tool, `withMCP(servers:)`
  ///   or `buildRegistry()` throws, for example
  ///   `ToolModeError.openModeInSandbox` when the mode is `open` in a
  ///   sandboxed process. After a failure the build stops the parts that it
  ///   started (``StartedSessionParts``): it gives its shell store lease and
  ///   its code-context lease back, and it shuts down its server pool, which
  ///   holds each MCP server that it connected and their processes.
  static func makeRegistry(
    context: CatalogContext, catalog: CatalogMounts = CatalogMounts(),
    connecting: MCPConnecting = .waitForServers
  ) async throws -> BuiltRegistry {
    try await makeRegistry(
      groupContext: context.groups, catalog: catalog, connecting: connecting,
      codeContext: { builder in try await composeCodeContext(into: builder, context: context) })
  }

  /// The step of a registry build that leases the code context of the session, queues its
  /// groups in the builder, and gives the lease
  /// (``composeCodeContext(into:context:)``). It needs the resolved profile
  /// of the session, thus a build with no model (``doctorGroups(context:)``) gives a step that
  /// leases nothing.
  typealias CodeContextStep = @Sendable (MultiTool.Builder) async throws -> CodeContextLease?

  /// Builds the Multitool registry of a session over the parts that need no model
  /// (``CatalogGroupContext``), and the code context through `codeContext`: the work of
  /// ``makeRegistry(context:catalog:)``.
  ///
  /// - Parameters:
  ///   - context: The parts of the session that the registry needs.
  ///   - catalog: The catalog nouns of the session (``CatalogMounts``).
  ///   - connecting: How the build treats the MCP servers.
  ///   - codeContext: The step that leases the code context, or that leases nothing.
  /// - Returns: The built registry.
  /// - Throws: What ``makeRegistry(context:catalog:connecting:)`` throws.
  static func makeRegistry(
    groupContext context: CatalogGroupContext, catalog: CatalogMounts,
    connecting: MCPConnecting = .waitForServers, codeContext: CodeContextStep
  ) async throws -> BuiltRegistry {
    let builder = MultiTool.Builder(mode: context.toolMode, sandboxProbe: context.sandboxProbe)
    let ask = try makeAskTool(context: context)
    if case .enabled(let options) = context.configuration.tools.files {
      // The change feed of `files` watches the session folder with the one
      // folder watcher of the host, so the process has one FSEvents stream.
      // A context with no watcher gives `.none`: no watch of the disk, and a
      // change through the tools still reaches the change feed.
      try builder.withFiles(
        root: context.workingDirectory,
        additionalRoots: Set(context.additionalRoots),
        recordsChanges: options.recordsChanges,
        excludePatterns: options.exclude ?? [],
        folderWatch: context.folderWatcher.map(FilesFolderWatch.watcher) ?? .none)
    }
    let shell = try await composeShell(into: builder, context: context)
    // Until the built registry owns them, an error stops the parts that the
    // build started. The error then goes to the caller unchanged.
    var started = StartedSessionParts(
      shellStoreLease: shell?.storeLease, serverPool: builder.serverPool)
    do {
      return try await composeRest(
        into: builder, context: context, catalog: catalog, shell: shell, ask: ask,
        connecting: connecting, codeContext: codeContext, started: &started)
    } catch {
      await started.stop()
      throw error
    }
  }

  /// The options of `section` when its capability may start child
  /// processes in the session, or `nil` when it may not.
  ///
  /// This is the one rule of the tool mode for such a capability, such as
  /// the shell or the code context. The capability may start child
  /// processes only in the ``FoundationModelsExtras/ToolMode/open`` mode of
  /// `context`, and only when `section` is on. A sandboxed process cannot
  /// start a child process.
  ///
  /// - Parameters:
  ///   - section: The configuration section of the capability.
  ///   - context: The session whose tool mode the rule reads.
  /// - Returns: The options of the section, or `nil` when the section is
  ///   off or the mode is `sandboxed`.
  static func childProcessOptions<Options>(
    of section: ToolSection<Options>, in context: CatalogGroupContext
  ) -> Options? {
    guard context.toolMode == .open, case .enabled(let options) = section else {
      return nil
    }
    return options
  }

  /// Leases the shared shell store of the session from
  /// ``ShellStores/shared``, and queues the shell capability over it in
  /// `builder`, or does nothing when the shell section is off or the tool
  /// mode is `sandboxed`. A sandboxed process cannot start the shell.
  ///
  /// The store is the folder that `tools.shell.storeDirectory` names, or
  /// the shell store of the project in the local root of the home: never
  /// the working directory, which can be in the synced root. The sessions
  /// of one store directory share one store, so each reads the commands
  /// that another ran. Each command records the session of its
  /// `ToolContext` as its owner: the Router session id, which is the ACP
  /// session id.
  ///
  /// Each shell command inherits the environment of the process, not the
  /// context environment: `withShell(...)` of Multitool takes no
  /// environment, and its runner starts each child with the process
  /// environment.
  ///
  /// The shell runs with no sandbox. A `tools.shell.run` call that
  /// omits `workingDirectory` runs in the session working directory, never
  /// in the agent process directory.
  ///
  /// - Parameters:
  ///   - builder: The builder that gets the shell capability.
  ///   - context: The session whose working directory and home the shell
  ///     reads.
  /// - Returns: The shell mount of the session, or `nil` when the section
  ///   is off or the mode is `sandboxed`.
  /// - Throws: Whatever the store lease throws.
  static func composeShell(
    into builder: MultiTool.Builder, context: CatalogGroupContext
  ) async throws -> ShellMount? {
    guard let options = childProcessOptions(of: context.configuration.tools.shell, in: context)
    else {
      return nil
    }
    let directory =
      options.storeDirectory
      ?? context.settingsFolders.home.shellStoreDirectory(of: context.workingDirectory)
    let lease = try await ShellStores.shared.acquire(directory: directory)
    // The host-owned live view of every shell run: the capability tees
    // each raw chunk into it, the terminal projection reads it, and the
    // settlement reads `snapshot(for:)` on the same stream.
    let mount = ShellMount(output: ShellOutputChunkStream(), storeLease: lease)
    try builder.withShell(
      store: lease.store,
      outputChunkStream: mount.output,
      defaultWorkingDirectory: context.workingDirectory)
    return mount
  }

  /// Queues every capability after the files and the shell in `builder`,
  /// connects the MCP servers when `connecting` says so, leases the code context, and builds the
  /// registry: the rest of ``makeRegistry(context:catalog:connecting:)``.
  ///
  /// - Parameters:
  ///   - builder: The builder that already holds the files and the shell.
  ///   - context: What the builder calls need.
  ///   - catalog: The catalog nouns of the session (``CatalogMounts``).
  ///   - shell: The shell mount of the session, or `nil` when the shell
  ///     section is off.
  ///   - ask: The `ask` tool of the session, or `nil` in a headless session
  ///     (``makeAskTool(context:)``).
  ///   - connecting: Whether the build waits for the MCP servers, or leaves them to the
  ///     background connect of the session surface.
  ///   - codeContext: The step that leases the code context, or that leases
  ///     nothing.
  ///   - started: The parts that the build started. The code-context lease
  ///     joins it. Each connected MCP server and each server process goes
  ///     into the server pool of `builder` before the next step that can
  ///     throw, so the pool of `started` holds them.
  /// - Returns: The built registry and the MCP composition around it.
  /// - Throws: `CancellationError` after a cancel during the connects, and
  ///   whatever `withMCP(servers:)`, the code context or `buildRegistry()`
  ///   throws.
  private static func composeRest(
    into builder: MultiTool.Builder, context: CatalogGroupContext, catalog: CatalogMounts,
    shell: ShellMount?, ask: AskTool?, connecting: MCPConnecting, codeContext: CodeContextStep,
    started: inout StartedSessionParts
  ) async throws -> BuiltRegistry {
    try WebComposition.compose(into: builder, context: context)
    // The `git` group is always on (card ^zrrkt8x): the rules gate each change. Its change feed
    // (`cursor` and `changes`) watches the repository with the one folder watcher of the host,
    // as `files` does; with no watcher both answer `NO_CHANGE_FEED`.
    builder.withGit(
      root: context.workingDirectory,
      folderWatch: context.folderWatcher.map(FilesFolderWatch.watcher) ?? .none)
    if context.configuration.tools.environment.mountedOptions != nil {
      // The field `variables` of the group `environment` reads the environment of the
      // process, not the context environment: Multitool gives no public
      // way to give the capability an environment
      // (`EnvironmentContext.init` is internal).
      builder.withEnvironment()
    }
    // The `snapshots` capability reads the session key from
    // `HookSession.current` at call time, so it needs no key here. Its
    // GraphQL endpoint maps a session to its key, and a Router session to
    // its ACP session, with the map that the endpoint of the agent reads,
    // because one store has one change log.
    if let snapshotStore = context.snapshotStore {
      builder.withCapability(
        try SnapshotSessionKeys.shared.makeCapability(
          over: snapshotStore, directory: context.sessionDirectory))
    }
    if let settingsTool = settingsTool(in: context) {
      builder.withOperationTool(noun: SettingsGraph.endpointName, tool: settingsTool)
    }
    CatalogMounts.queue(context.sessionOperationTools, in: builder)
    // The `elicitations` group of the session directory (card ^vh8mfsh): Router supplies it, the
    // host only mounts it, with no tool. The directory has one endpoint, so the model, the tunnel
    // and the app share one change log. The answer is an ordinary mutation: no caller check.
    if let directory = context.sessionDirectory as? RouterSessionDirectory {
      builder.withGraphQLGroup(try directory.elicitationsCatalogGroup)
    }
    // The `ask` noun only when a person is present (card ^s5ars3s): a
    // headless registry renders no `tools.ask` namespace.
    if let ask {
      builder.withAsk(ask)
    }
    catalog.queue(in: builder)
    let mcpConnect = MCPBackgroundConnect(
      roster: MCPComposition.composeRoster(
        mode: context.toolMode, section: context.configuration.tools.mcp,
        clientServers: context.clientMCPServers),
      mode: context.toolMode, userPresence: context.userPresence,
      httpConfiguration: context.mcpHTTPConfiguration)
    if connecting == .waitForServers {
      try await connectAndWait(for: mcpConnect, into: builder)
    }
    // The code context is the last composition step, so a failure
    // before it leaves no lease behind.
    let codeContextLease = try await codeContext(builder)
    started.codeContextLease = codeContextLease
    return BuiltRegistry(
      registry: try builder.buildRegistry(),
      source: builder.registrySource,
      pool: builder.serverPool,
      mcpConnect: mcpConnect,
      shellOutput: shell?.output,
      codeContextLease: codeContextLease,
      shellStoreLease: shell?.storeLease,
      askTool: ask)
  }

  /// Connects the MCP servers of a build that waits for them, and mounts the connected ones in
  /// `builder`.
  ///
  /// Each server goes into the pool of `builder` when it connected, and the pool stops the connect
  /// before it closes a server, so a build that fails leaves no connect behind.
  ///
  /// - Parameters:
  ///   - connect: The connect of the roster.
  ///   - builder: The builder that gets the connected servers.
  /// - Throws: `CancellationError` after a cancel during the connects, and whatever
  ///   `withMCP(servers:)` throws.
  private static func connectAndWait(
    for connect: MCPBackgroundConnect, into builder: MultiTool.Builder
  ) async throws {
    let pool = builder.serverPool
    await pool.attach(attachment: connect)
    connect.start { server, processes in
      await pool.add(server: server)
      for process in processes {
        await pool.add(process: process)
      }
    }
    try await connect.waitUntilSettled()
    let servers = connect.connectedServers
    if !servers.isEmpty {
      try await builder.withMCP(servers: servers)
    }
  }

  /// Leases the shared code context of the session working directory from
  /// ``CodeContextLeases/shared``, and queues its `code` tool in `builder`
  /// under the noun `code` (``codeContextGroupName``). The tool gives the
  /// `code` group of the one `codeContext` endpoint of the session
  /// (`CodeContextGraph.catalogGroup`, card ^mk1ja7g) to the one GraphQL
  /// endpoint `sah` of the model tool `graphql`. It does nothing when the
  /// `codeContext:` section is off or the tool mode is `sandboxed`. The
  /// code context starts language servers, and a sandboxed process cannot
  /// start them (D131), thus in that mode no lease opens.
  ///
  /// The sessions of one working directory share one code context, and a
  /// session in a folder inside an open root shares the context of that
  /// root. The first lease opens and starts the context, and the last
  /// release, at ``SessionSurface/shutdown()``, stops it. The index is in
  /// ``AgentHome/codeContextIndexDirectory(of:)`` of the home, never in the
  /// working directory. With `semanticSearch` on, the embedder is the
  /// profile's embedding slot, the same handle the discovery search ranks
  /// with. With it off, the context gets no embedder: its embedding layer
  /// is off, and `search` answers with a clear error.
  ///
  /// `start()` returns before the first index pass, and the pass runs in
  /// the index loop of the context. Thus `session/new` does not wait for
  /// the index of a large repository. The verbs answer from what the
  /// index holds at the time of the call.
  ///
  /// - Parameters:
  ///   - builder: The builder that gets the tool group.
  ///   - context: The session whose working directory and profile the
  ///     code context reads.
  /// - Returns: The lease of the session on the code context, or `nil` when
  ///   the section is off or the mode is `sandboxed`. The tool gives the
  ///   group `code` over one `codeContext` endpoint, which the model and the
  ///   tunnel read.
  /// - Throws: Whatever the open or the start of the context,
  ///   `CodeContextTools.make(context:graph:)` or the schema of the endpoint
  ///   throws, or ``CodeContextMountError`` when the package does not give
  ///   one operation tool. After a failure the lease is given back.
  static func composeCodeContext(
    into builder: MultiTool.Builder, context: CatalogContext
  ) async throws -> CodeContextLease? {
    guard
      let options = childProcessOptions(
        of: context.configuration.tools.codeContext, in: context.groups)
    else {
      return nil
    }
    let home = context.settingsFolders.home
    let lease = try await CodeContextLeases.shared.acquire(
      root: context.workingDirectory,
      settings: CodeContextLeases.ManagerSettings(
        profile: context.profile,
        embedder: options.semanticSearch ? context.profile.embedding : nil,
        autoInstall: makeLanguageServerInstall(options: options, home: home),
        home: home))
    do {
      let endpoint = try CodeContextGraph(context: lease.context)
      let tools = try CodeContextTools.make(context: lease.context, graph: endpoint)
      guard tools.count == 1, let code = tools.first as? any OperationDescribing else {
        throw CodeContextMountError.notOneOperationTool(names: tools.map(\.name))
      }
      builder.withOperationTool(noun: codeContextGroupName, tool: code)
      return lease
    } catch {
      await lease.release()
      throw error
    }
  }

  /// The language server install of the code context of a session: on or
  /// off as `tools.codeContext.autoInstall` says, with its install record
  /// in the ``AgentHome/languageServerInstallRecordDirectory`` of the home.
  ///
  /// - Parameters:
  ///   - options: The decoded `codeContext:` options.
  ///   - home: The home of the agent.
  /// - Returns: The install settings.
  static func makeLanguageServerInstall(options: CodeContextToolOptions, home: AgentHome)
    -> LspAutoInstall
  {
    LspAutoInstall(
      isEnabled: options.autoInstall,
      failureRecordDirectory: home.languageServerInstallRecordDirectory)
  }

  /// Builds the skills registry of the session over the dotfolder stack,
  /// and keeps the started marketplace store beside it. The skills tool
  /// is always on, thus each session has a skills source.
  ///
  /// The registry is built from the stack, never from bare roots:
  /// `SkillsRegistry(roots:)` maps every root to
  /// `.project`, which Skills renders untrusted, so a trusted defaults
  /// layer would be downgraded. `init(stack:)` passes the layers through
  /// unchanged, and Skills derives trust from each layer's `source`.
  /// The dotfolder watch service of the context
  /// (``CatalogContext/dotfolderWatch``) makes the registry rebuild its
  /// catalog when a skill file changes. Each rebuild goes to `commandUpdates`, thus the
  /// slash-command registry follows the changes.
  ///
  /// The registry gets the tool mode of the session
  /// (``CatalogContext/toolMode``). The `skills` tool of the root session
  /// and of the agent runs is made from this registry, thus it has the same
  /// mode: in the `sandboxed` mode it has no `run script` operation, and a
  /// render starts no process for a shell injection.
  ///
  /// With a `marketplaces:` list in the section, the registry also reads
  /// one layer for each marketplace, below the full local stack. The
  /// store is started here, before the return: a cold cache fetches the
  /// repository and the ref of each source, thus the first session
  /// already has the skills. A fetch that fails gives a diagnostic and no
  /// layer; it does not fail the session.
  ///
  /// The agent registry reads the marketplace layers of the same store
  /// (``AgentsComposition``), thus a marketplace is fetched one time for
  /// the skills and the agents of a session.
  ///
  /// The cache folder of the store is the
  /// ``AgentHome/skillsMarketplaceCacheDirectory`` of the home of
  /// ``CatalogContext/settingsFolders``. The XDG home of the CLI gives the
  /// folder of `SKILLS_MARKETPLACE_CACHE`, or the default folder under the
  /// home folder when that variable is not set.
  /// The store always reads its read-only seed folder from
  /// `SKILLS_MARKETPLACE_SEED` of the environment, and with no such
  /// variable there is no seed. The
  /// dotfolder stack is the ``SettingsFolders/Kind/skills`` stack of
  /// ``CatalogContext/settingsFolders``: with a custom home its user layer
  /// is `<synced>/skills/`, and with the XDG home it is the XDG user
  /// layer. It reads `SKILLS_DEFAULTS_DIR` from the environment of the
  /// settings folders.
  ///
  /// This call has no session agent, thus the template values are those
  /// of the configuration. A session with a session agent makes its source
  /// through ``makeSkillsSource(context:marketplaces:sessionAgent:)``.
  ///
  /// - Parameter context: The session whose working directory roots the
  ///   stack's project layer.
  /// - Returns: The skills source.
  public static func makeSkillsSource(context: CatalogContext) async -> SkillsSource {
    makeSkillsSource(
      context: context.groups, marketplaces: await startSkillsMarketplaces(context: context.groups),
      sessionAgent: nil)
  }

  /// Starts the marketplace layers of the session (see
  /// ``makeSkillsSource(context:)``).
  ///
  /// A session starts the store before it resolves its session agent,
  /// because the agent registry reads the marketplace layers of the store.
  ///
  /// With the stores of an agent (``CatalogContext/marketplaceStores``), the
  /// layers are the layers of the list in force of the working directory, and
  /// they follow each change of the two lists (D190).
  ///
  /// - Parameter context: The session whose working directory or configuration
  ///   gives the list.
  /// - Returns: The layers, or `nil` when the list is empty and the context has
  ///   no stores.
  static func startSkillsMarketplaces(context: CatalogGroupContext) async -> (any SessionMarketplaceStore)? {
    let lease: MarketplaceLease
    if let stores = context.marketplaceStores {
      lease = await stores.lease(of: context.workingDirectory)
    } else {
      let list = context.configuration.tools.marketplaces
      guard !list.isEmpty else {
        return nil
      }
      lease = MarketplaceLease(
        of: list, workingDirectory: context.workingDirectory,
        cacheDirectory: context.settingsFolders.home.skillsMarketplaceCacheDirectory,
        environment: context.environment,
        fetchTimeout: context.configuration.tools.marketplaceFetchTimeout)
    }
    await lease.start()
    return lease
  }

  /// Builds the skills registry of the session over the dotfolder stack
  /// and over `marketplaces` (see ``makeSkillsSource(context:)``).
  ///
  /// The registry fixes its template values when it is made. Thus the
  /// session resolves its session agent first, and the values follow the
  /// `tools:` and `disallowedTools:` keys of that agent
  /// (``skillsTemplateContext(_:mode:sessionAgent:)``).
  ///
  /// - Parameters:
  ///   - context: The session whose working directory roots the stack's
  ///     project layer.
  ///   - marketplaces: The marketplace layers of the session
  ///     (``startSkillsMarketplaces(context:)``), or `nil` for none.
  ///   - sessionAgent: The session agent, or `nil` for the builtin floor.
  /// - Returns: The skills source.
  static func makeSkillsSource(
    context: CatalogGroupContext, marketplaces: (any SessionMarketplaceStore)?, sessionAgent: AgentDefinition?
  ) -> SkillsSource {
    let stack = context.settingsFolders.stack(
      for: .skills, workingDirectory: context.workingDirectory)
    let templateContext = skillsTemplateContext(
      context.configuration.tools, mode: context.toolMode, userPresence: context.userPresence,
      sessionAgent: sessionAgent)
    guard let marketplaces else {
      return SkillsSource(
        registry: SkillsRegistry(
          stack: stack, mode: context.toolMode, watch: Self.skillsWatch(of: context),
          templateContext: templateContext),
        marketplaces: nil)
    }
    return SkillsSource(
      registry: SkillsRegistry(
        marketplaces: marketplaces, stack: stack, mode: context.toolMode,
        watch: Self.skillsWatch(of: context), templateContext: templateContext),
      marketplaces: marketplaces)
  }

  /// The watch of the skills registry of a session: the dotfolder watch service of the context
  /// (``CatalogGroupContext/dotfolderWatch``), or none when the context has no watch.
  ///
  /// - Parameter context: The catalog context of the session.
  /// - Returns: The watch.
  static func skillsWatch(of context: CatalogGroupContext) -> SkillsRegistry.Watch {
    context.dotfolderWatch.map(SkillsRegistry.Watch.service) ?? .none
  }

  /// The template values that each skill render of the session gets, in two
  /// families (card ^v49kqhc):
  ///
  /// - `tools.<noun>.enabled` is `true` when the noun tool is in the list of
  ///   the model: `files`, `shell`, `skills`, `agents`, `sessions`, `code`,
  ///   `web`, `snapshots`, `mcp` and `ask`.
  /// - `graphql.<group>.enabled` is `true` when the group is in the one
  ///   schema of the session: `agents`, `code`, `environment`, `files`,
  ///   `git`, `kanban`, `marketplaces`, `mcpServers`, `profiles`, `rules`,
  ///   `schedules`, `sessions`, `settings`, `skills` and `snapshots`.
  ///
  /// A noun can have both, and then it has both. The three doors `searchTools`,
  /// `runCode` and `graphql` have no flag: each session has them.
  ///
  /// A skill thus gives the steps of a tool only when the session has that
  /// tool, for example `{% if tools.web.enabled %}`, and the steps of a
  /// document only when the group is in the schema, for example
  /// `{% if graphql.kanban.enabled %}`. The model does not have to find out.
  /// The skills and agents tools and the git and kanban groups are always on
  /// (card ^zrrkt8x). A group of the schema that the host adds only when
  /// the process has its store (`marketplaces`, `schedules`) is `true`: a
  /// real session has it.
  ///
  /// The shell and the code context start child processes. In the
  /// `sandboxed` mode the session has neither of them
  /// (``childProcessOptions(of:in:)``), thus their values are `false` in
  /// that mode, whatever the configuration tells.
  ///
  /// The `ask` group follows the user presence of the session: `true` when a
  /// person is present, and `false` in a headless session, which has no
  /// `ask` tool (``makeAskTool(context:)``, card ^s5ars3s).
  ///
  /// The `tools:` and `disallowedTools:` keys of the session agent then
  /// turn off each noun tool that the agent removes from the root session
  /// (``SessionToolSelection/templateGroups(_:of:mcpServerNames:toolNames:)``), thus a
  /// skill sees the tools that the model has. A key never turns a noun on.
  /// The keys do not change the schema (D90 (c)), so they change no
  /// `graphql.<group>.enabled` value.
  ///
  /// - Parameters:
  ///   - tools: The tool groups of the configuration.
  ///   - mode: The tool mode of the session (``CatalogContext/toolMode``).
  ///   - userPresence: The user presence of the session
  ///     (``CatalogContext/userPresence``).
  ///   - sessionAgent: The session agent, or `nil` for the builtin floor,
  ///     which keeps the values of the configuration.
  /// - Returns: The values, under the keys `tools` and `graphql`.
  static func skillsTemplateContext(
    _ tools: ToolsConfiguration, mode: ToolMode, userPresence: UserPresence,
    sessionAgent: AgentDefinition? = nil
  ) -> [String: TemplateValue] {
    let configured = ConfiguredTemplateGroups(tools, mode: mode, userPresence: userPresence)
    let groups =
      sessionAgent.map { definition in
        SessionToolSelection.templateGroups(
          configured.groups, of: definition, mcpServerNames: configured.mcpServerNames)
      } ?? configured.groups
    return templateContext(tools: groups, graphQL: configured.graphQLGroups)
  }

  /// The template values of the body, the `skills:` preload and the
  /// `skills` tool of each agent run, new or restored
  /// (`AgentEnvironment.runTemplateContext`).
  ///
  /// The values of a run follow the `tools:` and `disallowedTools:` keys of
  /// its own agent, with the rules of the root session
  /// (``SessionToolSelection/templateGroups(_:of:mcpServerNames:toolNames:)``):
  /// the groups in ``alwaysOnToolNames`` stay on, the shell and the code
  /// context are off in the `sandboxed` mode, the selection names the code
  /// context noun `code`, and an MCP name keeps the `mcp` group on.
  /// The selection also reads the names of the resolved tools of the run. In
  /// this host they are the kept tools `searchTools` and `runCode`, then
  /// `skills` and `agents`
  /// (``AgentsComposition/makeRunTools(registry:mcpServerNames:selection:embedder:mounted:)``);
  /// each tool group is a noun of the registry of `runCode`, and the kept
  /// `runCode` of the run applies the same keys with the same rule to that
  /// registry, thus a value tells what the run can do. The keys of the
  /// session agent do not apply to a run. FoundationModelsAgents turns the
  /// `agents` group off for an agent that denies the `agents` tool.
  ///
  /// - Parameters:
  ///   - tools: The tool groups of the configuration.
  ///   - mode: The tool mode of the session (``CatalogContext/toolMode``).
  ///   - userPresence: The user presence of the session
  ///     (``CatalogContext/userPresence``). A run of a headless session has
  ///     no `ask` verbs.
  /// - Returns: The closure for `AgentEnvironment.make(runTemplateContext:)`.
  static func runTemplateContext(
    _ tools: ToolsConfiguration, mode: ToolMode, userPresence: UserPresence
  ) -> AgentEnvironment.RunTemplateContext {
    let configured = ConfiguredTemplateGroups(tools, mode: mode, userPresence: userPresence)
    return { definition, toolNames in
      templateContext(
        tools: SessionToolSelection.templateGroups(
          configured.groups, of: definition, mcpServerNames: configured.mcpServerNames,
          toolNames: toolNames),
        graphQL: configured.graphQLGroups)
    }
  }

  /// The template values for the value of each noun tool and of each GraphQL group.
  ///
  /// - Parameters:
  ///   - tools: The value of each noun tool, by its name.
  ///   - graphQL: The value of each group of the schema, by its name.
  /// - Returns: The values: `tools.<noun>.enabled` under the key `tools`, and
  ///   `graphql.<group>.enabled` under the key `graphql`.
  private static func templateContext(
    tools: [String: Bool], graphQL: [String: Bool]
  ) -> [String: TemplateValue] {
    func flags(_ values: [String: Bool]) -> TemplateValue {
      .dictionary(values.mapValues { .dictionary(["enabled": .bool($0)]) })
    }
    return ["tools": flags(tools), "graphql": flags(graphQL)]
  }

  /// Makes the selection tier of `searchTools`: for each catalog, a
  /// configuration whose model is the flash slot of the profile.
  ///
  /// The selection must run on a model that is not the model of the
  /// session that calls `searchTools`. The tool is synchronous, so its
  /// body runs inside the open submission of the calling session, and a
  /// selection on the same model waits for that submission to end. Router
  /// refuses that wait. Thus the tier uses `flash`, and never forks the
  /// calling session.
  ///
  /// The tier names the ids of each prompt as the only choices, and asks
  /// for its `Selection` type, so each Router session gets the JSON Schema
  /// of that type as its grammar. The factory reads no id itself. Each
  /// session goes through one ``RoutedSelectionModel``, which closes the
  /// session when its one prompt ends.
  ///
  /// - Parameter profile: The resolved profile whose flash slot the tier
  ///   runs on. The model captures it, so the resident models outlive the
  ///   catalog context.
  /// - Returns: The selection factory that `searchTools` calls.
  static func makeSearchSelection(profile: LanguageModelProfile) -> SearchToolsTool.SelectionFactory
  {
    let model = RoutedSelectionModel(profile: profile)
    return { _ in SelectionConfig(model: model) }
  }
}

/// The value of each skills template flag from the configuration and the
/// tool mode, before a `tools:` or `disallowedTools:` key applies
/// (``ToolCatalog/skillsTemplateContext(_:mode:sessionAgent:)``).
///
/// The skills and agents tools are always on. The shell and the code
/// context start child processes. In the `sandboxed` mode the session has
/// neither of them (``ToolCatalog/childProcessOptions(of:in:)``), thus their
/// values are `false` in that mode, whatever the configuration tells; the
/// group `code` is then not in the schema. The `ask` tool is on when a
/// person is present, and off in a headless session
/// (``ToolCatalog/makeAskTool(context:)``).
struct ConfiguredTemplateGroups: Sendable {
  /// The value of each noun tool, by its template key (`tools.<noun>`).
  let groups: [String: Bool]

  /// The value of each group of the one schema of the session, by its template key
  /// (`graphql.<group>`). A `tools:` key of an agent does not change it.
  let graphQLGroups: [String: Bool]

  /// The names of the configured MCP servers. Empty when the MCP section is
  /// off.
  let mcpServerNames: [String]

  /// The groups of the one schema of a session that no configuration key
  /// turns off: they are `true`. The groups `files`, `code` and `environment`
  /// follow the configuration and the tool mode.
  private static let schemaGroupNames = [
    ToolCatalog.agentsToolName, "elicitations", "git", ToolsConfiguration.kanbanKey, "marketplaces",
    ToolCatalog.mcpServersToolName, "profiles", "rules", "schedules", "sessions",
    SettingsGraph.endpointName, SkillOutputProtection.skillsToolName, "snapshots",
  ]

  /// Reads the groups of `tools` in `mode`, for a session with the user
  /// presence `userPresence`.
  ///
  /// - Parameters:
  ///   - tools: The tool groups of the configuration.
  ///   - mode: The tool mode of the session.
  ///   - userPresence: The user presence of the session.
  init(_ tools: ToolsConfiguration, mode: ToolMode, userPresence: UserPresence) {
    func isOn<Options>(_ section: ToolSection<Options>) -> Bool {
      if case .enabled = section { true } else { false }
    }
    func isChildProcessGroupOn<Options>(_ section: ToolSection<Options>) -> Bool {
      mode == .open && isOn(section)
    }
    let mcpServers: [MCPServerConfiguration]? =
      if case .enabled(let servers) = tools.mcp { servers } else { nil }
    let isCodeOn = isChildProcessGroupOn(tools.codeContext)
    groups = [
      ToolCatalog.filesGroupName: isOn(tools.files), "shell": isChildProcessGroupOn(tools.shell),
      SkillOutputProtection.skillsToolName: true, ToolCatalog.agentsToolName: true,
      "sessions": true, ToolCatalog.codeContextGroupName: isCodeOn, "web": isOn(tools.web),
      "snapshots": true, ToolCatalog.mcpGroupName: mcpServers != nil,
      ToolCatalog.askToolName: userPresence != .headless,
    ]
    graphQLGroups = Self.schemaGroupNames.reduce(into: [:]) { flags, name in
      flags[name] = true
    }.merging(
      [
        ToolCatalog.filesGroupName: isOn(tools.files),
        ToolCatalog.codeContextGroupName: isCodeOn,
        "environment": isOn(tools.environment),
      ]
    ) { _, configured in configured }
    mcpServerNames = mcpServers?.map(\.name) ?? []
  }
}
