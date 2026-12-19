import Foundation
import FoundationModels
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsSkills
import Logging
import Synchronization

/// The mounted `agents` tool of one session. It has the tool of the root
/// session, the runner of its agent runs, and their environment.
struct AgentsMount: Sendable {
  /// The `agents` tool of the root session.
  let tool: AgentsTool

  /// The runner of the agent runs of the session. The session lifecycle stops
  /// it before the root session closes. The Router does not know the runs of
  /// a session.
  let runner: AgentRunner

  /// The agent registry of the session: the catalog that the runner and the
  /// `agents` GraphQL endpoint read. It watches its layers.
  /// ``SessionSurface/shutdown()`` stops that watch, thus a closed session
  /// leaves no running watcher.
  let registry: AgentRegistry

  /// The environment of each agent run. It has the one skills registry and
  /// the settle period. It also has the `skills` tool of the root session and
  /// of the runs, and the tools of the runs. The skills registry watches its
  /// layers. ``SessionSurface/shutdown()`` stops that watch, thus a closed
  /// session leaves no running skills watcher.
  let environment: AgentEnvironment

  /// The queue that announces each run of the session to the client with a
  /// `subagent_update`. The agent binds its outlet when it mounts the root
  /// session, and the stop of the runs ends the queue.
  let announcer: SubagentAnnouncer

  /// The marketplace layers of the session, or `nil`. The shutdown of the
  /// surface stops them.
  var marketplaces: (any SessionMarketplaceStore)? = nil

  /// What the catalog of the runs reads after the mount of the registry. The shutdown of the
  /// surface releases it (``LateMount/release()``).
  var late: LateMount? = nil
}

/// The one `skills` tool of a session, and the selection model that it was made with (card
/// ^z45pcx5).
///
/// The session makes the tool before its registry, because the registry mounts it as the
/// operation tool of the noun `skills` (``CatalogMounts``). The agent environment then gets
/// the same tool (`AgentEnvironment.make(skillsTool:)`), so the session, the registry, the
/// group `skills` and the agent runs read one `skills` endpoint with one change log. A second
/// tool would give a second endpoint.
///
/// Agents asks for the same selection model, the same character limit of the catalog and the
/// same visibility rule in `AgentEnvironment.makeSkillsTool` and in `AgentEnvironment.make`, and
/// `make` does not check them. Thus both calls read ``selectionModel`` from this value, and
/// neither gives a character limit or a visibility rule: both use the default of Agents.
struct SessionSkillsTool: Sendable {
  /// The tool.
  let tool: SkillsCatalogTool

  /// The model that chooses among the candidate skills of a `search skill` call.
  let selectionModel: RoutedSelectionModel

  /// Makes the tool over the skills registry of a session, with the flash slot of the profile
  /// of the session as its selection model.
  ///
  /// - Parameters:
  ///   - context: The session: its profile and its sandbox probe.
  ///   - skills: The skills source of the session.
  /// - Returns: The tool and its selection model.
  /// - Throws: `ToolModeError.openModeInSandbox` when the registry of `skills` is in the `open`
  ///   mode and the probe of `context` tells that the process is sandboxed.
  static func make(context: CatalogContext, skills: SkillsSource) async throws -> SessionSkillsTool {
    let selectionModel = RoutedSelectionModel(profile: context.profile)
    let tool = try await AgentEnvironment.makeSkillsTool(
      skills: skills.registry, selectionModel: selectionModel,
      sandboxProbe: context.sandboxProbe)
    return SessionSkillsTool(tool: tool, selectionModel: selectionModel)
  }
}

/// The composition of the standalone `agents` tool of FoundationModelsAgents
/// (task ^c4a6mwy).
///
/// **The tool is standalone, not a Multitool capability.** A `start agent` call
/// waits for its run. It waits for the settle period of the session. A run that
/// ends in that time gives its final message as the output of the call. A
/// longer run goes to the background. The session injects its final message as
/// a new message. Inside a `runCode` snippet that wait would be a second
/// background point. So the tool mounts beside `searchTools`, `runCode` and
/// `skills`, the same as the `skills` tool.
///
/// **One skills registry and one marketplace store.** The session makes the one
/// `skills` tool from the skills registry of the session (``SessionSkillsTool``)
/// before its registry, which mounts it under the noun `skills`. The environment
/// gets the same tool, and the root session mounts it,
/// `AgentEnvironment.skillsTool`, as a top-level tool. The agent registry reads
/// the marketplace layers of the same store.
///
/// **The tools of a run.** A run gets the Multitool session tools,
/// `searchTools` and `runCode`, as kept tools. They come from the registry of
/// the root session, with the `tools` and `disallowedTools` keys of the agent
/// of the run applied to its capabilities, by the rule of the root session
/// (``makeRunTools(late:selection:embedder:)``).
/// It also gets the `skills` tool. A run reaches the marketplaces through the
/// group `marketplaces` of its `graphql` tool (Marketplaces step 5).
///
/// The `FoundationModelsAgents::` module selector names the tool catalog of
/// FoundationModelsAgents. This module has a ``ToolCatalog`` of its own.
/// FoundationModelsAgents has an enum with the name of its module. So
/// `FoundationModelsAgents.ToolCatalog` does not name the type.
enum AgentsComposition {
  /// Builds the agent registry, the environment, the runner and the
  /// `agents` tool. The `agents` tool is always on, thus each composed
  /// session has this mount.
  ///
  /// The instructions of each agent run, new or restored, start with the
  /// style text (``StyleInstructions/text``), the preamble of the
  /// environment. FoundationModelsAgents then adds the `AGENTS.md` text of
  /// the working folder of the run and the body of its agent. The main
  /// session gets the style text from ``InstructionsAssembler``, and
  /// `AgentRunner.sessionAgentInstructions(for:templateContext:)` does not
  /// add the preamble. So the main session has the style text one time.
  ///
  /// The body, the `skills:` preload and the `skills` tool of each run
  /// render with the template values of the tools of that run
  /// (``ToolCatalog/runTemplateContext(_:mode:)``). The `skills` tool of the
  /// main session keeps the values of the session agent.
  ///
  /// The `skills` tool of the environment reads the sandbox probe of the
  /// session (``CatalogContext/sandboxProbe``). So a skills registry in the
  /// `open` mode in a sandboxed process fails the composition.
  ///
  /// The agent registry reads the agent folders `<id>/AGENT.md` and
  /// `agents/<id>/AGENT.md` of each layer of the `agents` dotfolder stack
  /// (``ToolCatalog/agentsDotfolderName``). It also reads the agent folders
  /// `agents/<id>/AGENT.md` of each marketplace layer of the skills store
  /// (see ``makeAgentRegistry(context:marketplaces:)``). The registry
  /// watches its layers. So the catalog of the `agents` GraphQL endpoint
  /// changes when an agent file changes, and the endpoint sends a change
  /// event. The schema of the `agents` tool for the model is fixed when the
  /// tool is made, and it stays fixed for the session. So an agent that a
  /// later edit adds reaches the model in the next session.
  ///
  /// - Parameters:
  ///   - context: The session whose configuration, profile, working
  ///     directory and settle period the composition reads.
  ///   - skills: The skills source of the session. The environment reads its
  ///     registry, and the agent registry reads its marketplace store.
  ///   - skillsTool: The one `skills` tool of the session. The environment
  ///     gets it, thus the root session and the runs use it.
  ///   - agentRegistry: The loaded agent registry of the session, or `nil`
  ///     to make and load one (``loadedAgentRegistry(context:marketplaces:)``).
  ///   - runTools: The tools that a run can get, by name.
  ///   - runCallJoins: The join table of the session. The environment
  ///     writes the entry of each tool run of each agent run into it
  ///     (``makeRunEventObserver(runCallJoins:announcer:)``).
  ///     The environment also gets the links of ``CatalogContext/agentRunHost``: the
  ///     recording root of the runs, the mark of an ended run, the mail to a caller that is
  ///     not a run, and the completion of a claimed call. With them a run marks its session
  ///     as ended, and a later process restores a run that did not end.
  /// - Returns: The mount.
  /// - Throws: Whatever `AgentRegistry.load()`, `AgentEnvironment.make`
  ///   or `AgentsTool.make(context:)` throws. When the composition loaded the registry itself, it stops
  ///   that registry (`AgentRegistry.stopWatching()`) before it gives the
  ///   error. A registry from `agentRegistry` stays with the caller.
  static func compose(
    context: CatalogContext, skills: SkillsSource, skillsTool: SessionSkillsTool,
    agentRegistry: AgentRegistry? = nil, runTools: FoundationModelsAgents::ToolCatalog,
    runCallJoins: RunCallJoinTable
  ) async throws -> AgentsMount {
    let parts = MountParts(
      context: context, skills: skills, skillsTool: skillsTool, runTools: runTools,
      runCallJoins: runCallJoins)
    if let agentRegistry {
      return try await mount(registry: agentRegistry, parts: parts)
    }
    let registry = try await loadedAgentRegistry(
      context: context.groups, marketplaces: skills.marketplaces)
    do {
      return try await mount(registry: registry, parts: parts)
    } catch {
      await registry.stopWatching()
      throw error
    }
  }

  /// What the mount of the `agents` tool reads, apart from the agent registry
  /// (``compose(context:skills:skillsTool:agentRegistry:runTools:runCallJoins:)``).
  private struct MountParts {
    /// The session whose configuration, profile, working directory and
    /// settle period the mount reads.
    let context: CatalogContext

    /// The skills source of the session.
    let skills: SkillsSource

    /// The one `skills` tool of the session.
    let skillsTool: SessionSkillsTool

    /// The tools that a run can get, by name.
    let runTools: FoundationModelsAgents::ToolCatalog

    /// The join table of the session.
    let runCallJoins: RunCallJoinTable
  }

  /// Builds the environment, the runner and the `agents` tool over a loaded
  /// agent registry (``compose(context:skills:skillsTool:agentRegistry:runTools:runCallJoins:)``).
  /// The environment gets the one `skills` tool of the session, with the
  /// selection model that the tool was made with, and the default character
  /// limit and visibility rule, as the tool (``SessionSkillsTool``).
  ///
  /// - Parameters:
  ///   - registry: The loaded agent registry of the session.
  ///   - parts: What the mount reads.
  /// - Returns: The mount.
  /// - Throws: Whatever `AgentEnvironment.make` or `AgentsTool.make(context:)`
  ///   throws. The mount does not stop `registry`.
  private static func mount(registry: AgentRegistry, parts: MountParts) async throws
    -> AgentsMount
  {
    let context = parts.context
    let announcer = SubagentAnnouncer(holds: parts.runCallJoins.holds)
    let made = try await AgentEnvironment.make(
      profile: context.profile,
      skills: parts.skills.registry,
      skillsSelectionModel: parts.skillsTool.selectionModel,
      skillsTool: parts.skillsTool.tool,
      workingDirectory: context.workingDirectory,
      tools: parts.runTools,
      inlineSettleGrace: context.inlineSettleGrace,
      correctiveRetryCap: CatalogContext.correctiveRetryCap,
      runEventObserver: makeRunEventObserver(
        runCallJoins: parts.runCallJoins, announcer: announcer),
      callerMail: context.agentRunHost?.callerMail,
      instructionsPreamble: StyleInstructions.text,
      runTemplateContext: ToolCatalog.runTemplateContext(
        context.configuration.tools, mode: context.toolMode, userPresence: context.userPresence),
      sandboxProbe: context.sandboxProbe,
      personNoticeSink: context.personNoticeSink)
    let environment = context.agentRunHost?.linking(made) ?? made
    let runner = AgentRunner(registry: registry, environment: environment)
    let tool = try await AgentsTool.make(context: AgentsToolContext(runner: runner))
    bindHolds(of: parts.runCallJoins, tool: tool, runner: runner, announcer: announcer)
    return AgentsMount(
      tool: tool, runner: runner, registry: registry, environment: environment,
      announcer: announcer, marketplaces: parts.skills.marketplaces)
  }

  /// Tells the holds of the surface which tool starts a child, and how to find the run of a call.
  /// A call can return before its run gave an event. Then the holds ask the runner for the run
  /// with the token of the call. The announcer adopts the run, so the final status of the call
  /// waits for the end of the child.
  ///
  /// - Parameters:
  ///   - runCallJoins: The join table of the session, which holds the holds.
  ///   - tool: The `agents` tool.
  ///   - runner: The runner of the runs.
  ///   - announcer: The announcer of the runs.
  private static func bindHolds(
    of runCallJoins: RunCallJoinTable, tool: AgentsTool, runner: AgentRunner,
    announcer: SubagentAnnouncer
  ) {
    // The closure holds the runner and the announcer weakly. The runner holds the join table
    // through its tool factories and its run observer, and the join table holds this closure. A
    // strong hold would make a reference cycle: the runner would never go away, and its search over
    // the agents would keep the embedder and the models of the profile in the model pool.
    runCallJoins.holds.bind(toolName: tool.name) { [weak runner, weak announcer] token in
      guard let runner, let announcer else { return }
      let wanted = token.uppercased()
      let started = await runner.runs.first {
        $0.caller.sessionCall?.completionToken.uppercased() == wanted
      }
      if let run = started {
        announcer.observe(run)
      }
    }
  }

  /// Makes the observer of the session events of each agent run of the session (task ^zbcrex8).
  /// It gives each event to `runCallJoins`. The open record of a tool run then writes "no join"
  /// for that run (``RunCallJoinTable/recordAgentRunEvent(_:)``). It also gives the run and the
  /// event to `announcer`. The announcer queues the `subagent_update` of the run before any
  /// message that uses the id of the child. It also keeps the events for the projector of the
  /// child session (``SubagentAnnouncer/observe(_:output:)``). The observer sends nothing
  /// itself, so each event of a child goes to the wire once, through its own projector.
  ///
  /// An agent run uses the shell capability of the root session. The output of its shell runs
  /// comes on the shell output stream of the session. Its tool records go to the event stream of
  /// the agent run. The terminal stream holds a shell run that has no entry. This entry releases
  /// the run while the agent run continues.
  ///
  /// The environment is made for one session, and the table belongs to the same surface. So the
  /// observer needs no lookup from the run to the session. Each run calls the observer
  /// synchronously in its follow loop, child runs too. Two runs can call it at the same time.
  /// Thus the observer only takes the lock of the table and the lock of the announcer. It does
  /// not wait.
  ///
  /// - Parameters:
  ///   - runCallJoins: The join table of the session.
  ///   - announcer: The announcer of the session.
  /// - Returns: The observer for `AgentEnvironment.make(runEventObserver:)`.
  static func makeRunEventObserver(
    runCallJoins: RunCallJoinTable, announcer: SubagentAnnouncer
  ) -> AgentEnvironment.RunEventObserver {
    { run, output in
      runCallJoins.recordAgentRunEvent(output)
      announcer.observe(run, output: output)
    }
  }

  /// Makes the agent registry over the `agents` dotfolder stack, and over the
  /// marketplace store when the session has one. The registry reads no file until
  /// `load()`. The stack is the ``SettingsFolders/Kind/agents`` stack of
  /// ``CatalogContext/settingsFolders``. Its user layer is the synced root of a custom
  /// home. For an XDG home, it is `$XDG_CONFIG_HOME/agents` (``AgentHome``). The
  /// project layer is `<cwd>/.agents/`, never the working directory itself. It reads
  /// `AGENTS_DEFAULTS_DIR` from the environment of the settings folders.
  ///
  /// Each local layer holds the agent folders `<id>/AGENT.md` and
  /// `agents/<id>/AGENT.md`; in one layer the `<id>/` copy wins. The root
  /// `AGENT.md` of a layer is the default agent. A child folder whose name is
  /// not a valid agent id, or whose name is a reserved id (`skills` and
  /// `profiles`, D219), is not an agent. It gives no diagnostic. So the
  /// settings folders `skills/` and `profiles/` of the root and a `_rules/`
  /// folder (the name of the rules folder of an agent, D63) are not agents.
  ///
  /// The registry watches through the dotfolder watch service of the
  /// context (``CatalogContext/dotfolderWatch``; no watch when the context
  /// has none). After its first build, the service watches the root of
  /// each local layer, the root settings folder and the project layer, and
  /// each watchable marketplace layer. A change reloads the catalog, and the `agents` endpoint reads
  /// the new catalog and sends its change. A project layer that is not there
  /// yet is watched from its nearest folder that is there. An iCloud
  /// download writes the file into the folder, so the watcher sees it.
  /// ``SessionSurface/shutdown()`` stops the watcher with
  /// `AgentRegistry.stopWatching()`, thus a closed session leaves no running
  /// watcher. The registry keeps its last catalog.
  ///
  /// The registry reads the conflict versions of each agent file from
  /// ``CatalogContext/agentConflictVersions``, and follows the changes of
  /// that source for its watched roots.
  ///
  /// - Parameters:
  ///   - context: The session whose working directory roots the project layer
  ///     of the stack. Its settings folders give the defaults layer and the
  ///     user layer of the stack. Its conflict source gives the conflict
  ///     versions.
  ///   - marketplaces: The marketplace layers of the session, or `nil`.
  /// - Returns: The registry.
  static func makeAgentRegistry(
    context: CatalogGroupContext, marketplaces: (any SessionMarketplaceStore)?
  ) -> AgentRegistry {
    let stack = context.settingsFolders.stack(
      for: .agents, workingDirectory: context.workingDirectory)
    let templateContext = ToolCatalog.skillsTemplateContext(
      context.configuration.tools, mode: context.toolMode, userPresence: context.userPresence)
    guard let marketplaces else {
      return AgentRegistry(
        stack: stack, templateContext: templateContext, watchService: context.dotfolderWatch,
        conflictVersions: context.agentConflictVersions)
    }
    return AgentRegistry(
      marketplaces: marketplaces, stack: stack, templateContext: templateContext,
      watchService: context.dotfolderWatch, conflictVersions: context.agentConflictVersions)
  }

  /// Makes the agent registry of the session
  /// (``makeAgentRegistry(context:marketplaces:)``) and loads it.
  ///
  /// A session loads the registry before it makes its skills registry: the
  /// session agent comes from the catalog of this registry, and the
  /// template values of the skills follow the keys of that agent.
  ///
  /// The build of the load reads each agent file with a coordinated read,
  /// synchronously, in the task of the caller. Thus the load runs with the
  /// queue of ``BlockingFileReads`` as its task executor
  /// (``BlockingFileReads/withReadExecutor(_:afterLateResult:)``), and a
  /// slow read holds no thread of the cooperative pool.
  ///
  /// A cancel of the caller answers at once (card ^bzk6xe7), and it ends
  /// the coordinated reads of the load. The load then ends later, and the
  /// registry stops to watch: no caller holds it, and its watch would else
  /// keep a file presenter of the conflict source.
  ///
  /// - Parameters:
  ///   - context: The session whose folders give the stack.
  ///   - marketplaces: The marketplace layers of the session, or `nil`.
  /// - Returns: The loaded registry.
  /// - Throws: Whatever `AgentRegistry.load()` throws, or
  ///   `CancellationError` at once when the task is cancelled during the
  ///   load.
  static func loadedAgentRegistry(
    context: CatalogGroupContext, marketplaces: (any SessionMarketplaceStore)?
  ) async throws -> AgentRegistry {
    let registry = makeAgentRegistry(context: context, marketplaces: marketplaces)
    try await BlockingFileReads.withReadExecutor(
      { try await registry.load() }, afterLateResult: { await registry.stopWatching() })
    return registry
  }

  /// Makes the tool catalog of the runs. It has one kept tool for each
  /// Multitool session tool of the root session, by its name
  /// (`ToolCatalog.registerKept(_:vocabulary:_:)` of FoundationModelsAgents).
  ///
  /// **Each run applies the keys of its own agent.** The resolve of a run,
  /// new or restored, calls each kept factory with the definition of the
  /// run. The factory applies the `tools:` and `disallowedTools:` keys of
  /// that definition to `registry` with the rule of the root session
  /// (``RegistrySelection/applied(to:)``): the endpoint nouns stay, and the
  /// `mcp__<server>__<tool>` entries match the tools of the MCP servers. The
  /// keys never remove `searchTools` or `runCode` from a run. The vocabulary
  /// of the kept tools is the capability names of `registry`
  /// (``RegistrySelection/capabilityNames(of:mcpServerNames:)``), thus an
  /// entry such as `web` or `shell` is a known name and gives no warning.
  /// The names of the kept tools reach the template values of the run
  /// (``ToolCatalog/runTemplateContext(_:mode:)``), which apply the same
  /// keys with the same rule.
  ///
  /// Each factory call makes a new pair of session tools over the filtered
  /// registry. So each run gets its own `searchTools` and `runCode`. The
  /// call gives the tool of the name. A `searchTools` and a `runCode` of one
  /// run come from two pairs. Both read a registry with the same filter. A
  /// registry holder keeps no state of a search. So the two answer as one
  /// pair does. The pair that the session mounted proves that the call
  /// succeeds for this registry, and it gives the names and the fallback
  /// tools. The call makes no pair of its own, because each pair builds the
  /// search index of the registry, and that is the largest cost of a new
  /// session. A later call that fails is a defect, and
  /// ``freshSessionTool(named:registry:selection:embedder:fallback:)``
  /// records it.
  ///
  /// - Parameters:
  ///   - late: What the registry gives after the mount: the registry of the root session now (the
  ///     registry of the build, or the newest registry that a refresh staged, so a run that starts
  ///     after a late MCP server connected has its verbs), the names of the MCP servers, and the
  ///     three doors that the session mounted. The catalog reads it when a run starts, never
  ///     before ``LateMount/bind(registry:staging:mcpServerNames:doors:)``.
  ///   - selection: The selection tier of `searchTools`.
  ///   - embedder: The embedder that `searchTools` and `runCode` rank with.
  /// - Returns: The tool catalog of the runs.
  static func makeRunTools(
    late: LateMount,
    selection: @escaping SearchToolsTool.SelectionFactory,
    embedder: any PooledEmbedding
  ) -> FoundationModelsAgents::ToolCatalog {
    var tools = FoundationModelsAgents::ToolCatalog()
    // Only the three doors are kept tools of a run: the mount also gives the direct tool of each
    // noun, and a run gets those from its own composition.
    let mountedNames = ToolCatalog.mountDoorNames.sorted()
    for name in mountedNames {
      tools.registerKept(
        name,
        vocabulary: {
          RegistrySelection.capabilityNames(
            of: late.registry(), mcpServerNames: late.mcpServerNames())
        }
      ) { definition in
        let selected = runRegistrySelection(
          of: definition, mountedNames: mountedNames, mcpServerNames: late.mcpServerNames()
        ).applied(to: late.registry())
        return freshSessionTool(
          named: name, registry: selected, selection: selection, embedder: embedder,
          fallback: late.door(named: name))
      }
    }
    return tools
  }

  /// The selection of the agent of one run over the registry of its
  /// `runCode`: the rule of the root session (``RegistrySelection``).
  ///
  /// The top-level names are the names of the tools of a run, with no
  /// `agents`, as ``SessionSurface/applying(agent:)`` gives the names of the
  /// tools of the root session with no `agents`. They are the mounted pair and
  /// the `skills` tool, which the agent environment adds to each run.
  /// The selection knows the name `agents` through its `agents` tool flag.
  /// Thus an entry that names `skills` or `agents` gives no unknown-tool
  /// warning in the rule of a run, as it gives none in the rule of the root
  /// session.
  ///
  /// **`disallowedTools: [skills]` removes the `skills` tool of a run.** The
  /// root session keeps its `skills` tool for this key, because the tool
  /// gives an endpoint of the UI (D90 (c)), and the session logs that it
  /// cannot remove it. A run has no endpoint of the UI, thus the resolver of
  /// the run removes the `skills` tool, and with it the skill search. The
  /// `skills:` preload of the agent still renders into the instructions of
  /// the run. The registry has the noun `skills` too (``CatalogMounts``), and
  /// `skills` is a name of ``ToolCatalog/endpointToolNames``, so the
  /// selection keeps the `skills` verbs of `runCode`, as it keeps the verbs of
  /// `mcpServers` and the group `marketplaces`.
  ///
  /// - Parameters:
  ///   - definition: The agent of the run.
  ///   - mountedNames: The names of the kept tools: the Multitool session tools
  ///     that the session mounted: `searchTools`, `runCode` and `graphql`.
  ///   - mcpServerNames: The names of the connected MCP servers.
  /// - Returns: The selection.
  static func runRegistrySelection(
    of definition: AgentDefinition, mountedNames: [String], mcpServerNames: Set<String>
  ) -> RegistrySelection {
    RegistrySelection(
      definition: definition, topLevelNames: mountedNames + [SkillOutputProtection.skillsToolName],
      mcpServerNames: mcpServerNames)
  }

  /// Makes a new pair of session tools over `registry`, and gives the tool
  /// of the name `name` from that pair.
  ///
  /// The mounted pair of ``makeRunTools(late:selection:embedder:)``
  /// proves that the call succeeds for the registry of the root session and
  /// gives a tool of this name. A registry with the keys of a run applied
  /// keeps the endpoint nouns of that registry.
  /// Thus a failure here is unexpected. A debug build stops at the assertion.
  /// A release build logs the failure and gives `fallback`, the tool of the
  /// mounted pair, which reads the full registry of the root session. The
  /// tool catalog of a run takes a factory that cannot throw.
  ///
  /// - Parameters:
  ///   - name: The name of the session tool, `searchTools`, `runCode` or `graphql`.
  ///   - registry: The registry of the run: the built Multitool registry of
  ///     the root session with the keys of the agent of the run applied.
  ///   - selection: The selection tier of `searchTools`.
  ///   - embedder: The embedder that `searchTools` and `runCode` rank with.
  ///   - fallback: The tool of the same name from the mounted pair.
  /// - Returns: The new tool, or `fallback` after a logged failure.
  static func freshSessionTool(
    named name: String,
    registry: MultiTool.Registry,
    selection: @escaping SearchToolsTool.SelectionFactory,
    embedder: any PooledEmbedding,
    fallback: any Tool
  ) -> any Tool {
    let fresh: [any Tool]
    do {
      fresh = try registry.makeSessionTools(selection: selection, embedder: embedder)
    } catch {
      assertionFailure("The session tools of an agent run did not build: \(error)")
      ACPAgentTelemetry.logger(.agentsComposition).error(
        "The session tools of an agent run did not build. The run gets the probe tool.",
        metadata: [
          ACPAgentTelemetry.LogMetadataKey.toolName: "\(name)",
          ACPAgentTelemetry.LogMetadataKey.errorType:
            "\(ACPAgentTelemetry.errorTypeName(of: error))",
        ])
      return fallback
    }
    guard let tool = fresh.first(where: { $0.name == name }) else {
      assertionFailure("The session tools of an agent run have no tool named \(name)")
      ACPAgentTelemetry.logger(.agentsComposition).error(
        "The session tools of an agent run have no tool of this name. The run gets the probe tool.",
        metadata: [ACPAgentTelemetry.LogMetadataKey.toolName: "\(name)"])
      return fallback
    }
    return tool
  }
}

/// What the tool catalog of the agent runs reads after the mount of the session.
///
/// The `agents` tool is a direct-only tool of the registry, so the session makes it before the
/// registry. The tool needs the runner, the runner needs the environment, and the environment
/// needs the tool catalog of the runs, which reads the registry. So the catalog reads this box,
/// and the session binds it once, after it mounted the registry. A run starts only after that
/// (``SessionSurface`` is complete), so a read before the bind is a defect.
final class LateMount: Sendable {
  /// What the bind gives.
  private struct Bound: Sendable {
    /// The registry of the build.
    let registry: MultiTool.Registry

    /// The staging of the surface, which holds the newest registry that a refresh staged.
    let staging: SessionRegistryStaging

    /// The names of the MCP servers of the session.
    let mcpServerNames: Set<String>

    /// The three doors of the mount.
    let doors: [any Tool]
  }

  /// The bound parts, or `nil` before the bind.
  private let bound = Mutex<Bound?>(nil)

  /// Binds the parts. A second call replaces the first.
  ///
  /// - Parameters:
  ///   - registry: The registry of the build.
  ///   - staging: The staging of the surface.
  ///   - mcpServerNames: The names of the MCP servers of the session.
  ///   - doors: The tools of the mount: the doors are kept, and each other tool is dropped.
  func bind(
    registry: MultiTool.Registry, staging: SessionRegistryStaging, mcpServerNames: Set<String>,
    doors: [any Tool]
  ) {
    let kept = doors.filter { ToolCatalog.mountDoorNames.contains($0.name) }
    bound.withLock {
      $0 = Bound(
        registry: registry, staging: staging, mcpServerNames: mcpServerNames, doors: kept)
    }
  }

  /// Lets go of what the bind gave. The registry holds the `agents` tool, the tool holds the
  /// runner, the runner holds the catalog of the runs, and the catalog holds this box: without
  /// the release, the runner would never go away. The shutdown of the surface calls it after it
  /// stopped the runs, so no run starts later. A read after the release gets an empty registry.
  func release() {
    bound.withLock { $0 = nil }
  }

  /// The registry that a run reads now.
  func registry() -> MultiTool.Registry {
    let parts = bound.withLock { $0 }
    guard let parts else {
      return MultiTool.Registry(surface: APISurface(entries: []), tools: [:])
    }
    return parts.staging.newest(or: parts.registry)
  }

  /// The names of the MCP servers of the session.
  func mcpServerNames() -> Set<String> {
    bound.withLock { $0?.mcpServerNames } ?? []
  }

  /// The mounted door of the name `name`.
  func door(named name: String) -> any Tool {
    let found = bound.withLock { $0?.doors.first { $0.name == name } }
    guard let found else {
      preconditionFailure("A run read the door \(name) before the session mounted it.")
    }
    return found
  }
}
