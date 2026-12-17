import ACPImport
import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsCluster
import protocol FoundationModelsDecision.DecisionModel
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsRouter
import FoundationModelsRules
import HuggingFace
import Marketplace

/// The composed agent of a host: the configuration stack of a dotfolder
/// name, a router over a model path, and the `RoutedACPAgent` that
/// resolves the profile (cli-plan.md §5.10).
///
/// The work has two steps, and only the first one is slow or can fail:
///
/// 1. ``compose(name:workingDirectory:home:mode:sandboxProbe:openTestudoDownloadURL:agentName:environment:modelSource:stubChunkGate:stubScript:secretStore:huggingFaceTokenProvider:modelStorage:sessionToolFactories:reporting:marketplaceLaunch:profileFitSource:readableFolder:sessionShareHost:importRoots:modelLoader:)``
///    builds the router, chooses the default profile with the fit of the
///    router, loads the configuration and resolves the profile.
///    It is `async` and `throws`. A host calls it one time, before it opens
///    a connection.
/// 2. ``agent(boundTo:)`` binds the composed agent to one
///    `AgentSideConnection` and gives it back as `any Agent`. It is
///    synchronous and does not throw, so the factory closure of
///    `AgentSideConnection` calls it directly. It starts no transport and
///    no serve loop of its own.
///
/// A host that runs the agent in its own process writes:
///
/// ```swift
/// let composed = try await ComposedAgent.compose(
///     name: try DotfolderName("my-host"), workingDirectory: projectDirectory,
///     home: .makeCustom(synced: syncedFolder, local: localFolder, projects: projectsFolder),
///     mode: .sandboxed)
/// let connection = await AgentSideConnection(stream: transport, requestTimeLimit: .noLimit) {
///     connection in
///     composed.agent(boundTo: connection)
/// }
/// ```
///
/// ``serve(over:logger:)`` does the same two lines in one call. The
/// `acp-agent` executable uses it for its stdio and in-process modes.
///
/// After the connection closed, and before the process ends, the host
/// calls ``waitForConnectionTeardown()`` and then ``closeOpenSessions()``,
/// so the agent closes each open session.
///
/// Where a frontend appends its own tools: `ToolCatalog`
/// is the one place this package composes the per-session tool surface.
/// A capability behind the code-mode surface is one
/// `builder.withCapability(myCapability)` call in
/// `ToolCatalog.makeRegistry(context:)`; a stand-alone tool is one plain
/// `FoundationModels.Tool` appended in `ToolCatalog.sessionSurface(context:)`,
/// the way the `skills` tool is.
public struct ComposedAgent: Sendable {
  /// Which model path the router resolves the profile through.
  public enum ModelSource: Equatable, Sendable {
    /// `LiveModelLoader`, which loads each model through the Extras
    /// `MLXModelLoader`: the configured models download on first use
    /// and load as resident weights. Nothing here is scripted or
    /// stubbed.
    case live

    /// The library's deterministic `EchoModel` path: every session
    /// answers a prompt with the prompt itself, no metadata is
    /// fetched, no weights download, and nothing loads.
    case stub
  }

  /// The prefix of the throwaway cache directory a stub router writes
  /// its stub metadata under. The real caches directory must never hold
  /// that metadata: it names real model ids, and a later live run would
  /// read the fake sizes back.
  private static let stubCacheDirectoryPrefix = "acp-agent-stub-cache-"

  /// The prefix of the throwaway directory the router's own recordings
  /// root stands at — see ``makeRecordingsDirectory()``.
  private static let recordingsDirectoryPrefix = "acp-agent-recordings-"

  /// The composed agent, with its profile resolved.
  public let agent: RoutedACPAgent

  /// The model path ``agent`` resolves through.
  public let modelSource: ModelSource

  /// The configuration of the start-up load — the first of the two
  /// loads of cli-plan.md §5.10, keyed by the directory this
  /// composition was built for. Each session later loads its own
  /// stack again, keyed by the session's `cwd`.
  public let configuration: AgentConfiguration

  /// Composes the agent: the configuration of `workingDirectory`'s
  /// stack under `name`, a router over `modelSource`, and the
  /// `RoutedACPAgent` construction that resolves the profile.
  ///
  /// The layered `config.yaml` of `workingDirectory` selects the profile
  /// the agent resolves at start. With no file in any
  /// layer the in-code default applies. Each session later loads its own
  /// stack again, keyed by the session's `cwd`.
  ///
  /// The composition also makes the ``AgentHooks`` of the agent, in the
  /// ``AgentHome/hooksDirectory`` of `home`, and gives its dispatcher to
  /// the router and to the agent.
  ///
  /// Call this one time, before the first connection. Then give each
  /// connection the agent with ``agent(boundTo:)``.
  ///
  /// - Parameters:
  ///   - name: The dotfolder name the host chose. It
  ///     roots the configuration stack and the transcript directory.
  ///   - workingDirectory: The directory whose dotfolder stack the
  ///     start-up configuration loads from.
  ///   - home: The home of the host (task ^98a44n7). Each folder outside
  ///     the project comes from it: the user layer of each settings stack
  ///     (``SettingsFolders``), the hook data and the snapshot timelines,
  ///     the skills marketplace cache, the model cache, the metadata cache
  ///     of the router, the project store, and the machine state of each
  ///     project. An app gives ``AgentHome/makeCustom(synced:local:projects:)``
  ///     with two folders of its iCloud container and a folder in
  ///     Application Support; never a folder in
  ///     Caches or in a temporary folder for the local root, because macOS
  ///     can delete those, and the snapshot timelines and the models must
  ///     persist. The `acp-agent` CLI gives
  ///     ``AgentHome/makeXDG(name:environment:)``. The model check of `doctor`
  ///     reads the model cache of the same home.
  ///   - mode: The tool mode of the host (ACPA-19b, D128 (d)). It has no
  ///     default value, so a host must select one. `validate(probe:)`
  ///     refuses `.open` in a sandboxed process. In `.sandboxed` no
  ///     session gets a tool that starts a child process: no shell, no
  ///     stdio MCP server and no code context. An app in the App Sandbox
  ///     gives `.sandboxed`; the `acp-agent` CLI gives `.open`. The
  ///     `initialize` result gives the mode in `_meta.sah.mode`
  ///     (``RoutedACPAgent/toolMode``).
  ///   - sandboxProbe: The probe that tells if the process is sandboxed.
  ///     The default reads the current process. A test gives
  ///     `.fixed(_:)`.
  ///   - openTestudoDownloadURL: The URL of the download page of
  ///     OpenTestudo, or `nil` (the default) for none (ACPA-19c, D128 (i)).
  ///     In `.sandboxed` the instructions of each session tell the user
  ///     that work that needs a child process needs OpenTestudo, and give
  ///     this URL (``RoutedACPAgent/openTestudoDownloadURL``). With `nil`,
  ///     the instructions give no link. In `.open` the instructions do not
  ///     name OpenTestudo.
  ///   - agentName: The name of the agent, for example `Testudo`, or `nil`
  ///     (the default) for none. The instructions of each session tell the
  ///     model this name (``RoutedACPAgent/agentName``). An
  ///     `Instructions.md` cannot replace it.
  ///   - environment: The environment the stacks read their defaults
  ///     layer from, and the session tools read. The process environment
  ///     by default.
  ///   - modelSource: The model path to build the router over.
  ///     ``ModelSource/live`` by default.
  ///   - stubChunkGate: The path of a named pipe that a stub answer reads
  ///     one byte from before each chunk, or `nil` (the default) for the
  ///     one-chunk echo. Only ``ModelSource/stub`` reads it. A test holds
  ///     a prompt open with it, with no clock.
  ///   - stubScript: The path of a JSON script file for the stub model
  ///     (``ScriptedStubScript``), or `nil` (the default) for the echo. Only
  ///     ``ModelSource/stub`` reads it. Each session of the stub model then
  ///     plays the entry of the script that its first prompt matches, and
  ///     echoes when no entry matches. The script has its own `gate` step,
  ///     thus `stubChunkGate` is not read when a script is given.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference `keychain:<name>` of the configuration, or `nil` (the
  ///     default) for the login Keychain under the service `name`. An app
  ///     gives the synchronizable items of iCloud Keychain here
  ///     (`KeychainSecretStore(service:synchronizable:)` with
  ///     `synchronizable: true`).
  ///   - huggingFaceTokenProvider: The provider of the Hugging Face token
  ///     of the host (task ^4avf24e), a `TokenProvider` of swift-huggingface.
  ///     The live router sends its token on each download of a model and on
  ///     each sizing request of the model metadata. The default
  ///     `.environment` reads `HF_TOKEN`, then `~/.cache/huggingface/token`,
  ///     as the `acp-agent` CLI always did. An app gives its own provider,
  ///     for example `.custom { ... }` over its Keychain, so the agent does
  ///     not read the token in the Hugging Face folder of the user. The stub
  ///     path ignores it, because it downloads and sizes nothing.
  ///   - modelStorage: The reader of the model storage of the `models`
  ///     endpoint (``RoutedACPAgent/modelsEndpoint``), or `nil` (the default)
  ///     for a `ModelStorage` over ``AgentHome/modelCacheDirectory`` with
  ///     `huggingFaceTokenProvider`. A test gives a reader that makes no
  ///     network request.
  ///   - progress: The progress object the resolution reports into, or
  ///     `nil` for a fresh unobserved one. A caller that draws a
  ///     download bar makes the object first, hands it here, and
  ///     observes the same object while this call runs: the whole
  ///     resolution stands inside the agent's construction, so nothing
  ///     can be observed after this returns.
  ///   - defaultProfileListing: The read of the default profiles that the
  ///     default marketplace states (``SettingsFolders/defaultProfileListing``),
  ///     or `nil` (the default) for ``MarketplacesDefaultProfileListing``. A
  ///     test gives a fake listing.
  ///   - marketplaceLaunch: The sync of the marketplaces at launch, which the choice of the
  ///     fallback profile waits for (D226). It gets each step, and the host shows them while
  ///     the launch waits. A person can skip the wait with ``MarketplaceLaunchSync/skip()``
  ///     while this call runs. The sync runs over the marketplace stores of the agent, and the
  ///     shutdown of the agent ends a sync that a skip left running. The default is a sync
  ///     that shows no step.
  ///   - profileFitSource: The fit source of the choice of the profile of
  ///     a load where no layer sets `profile`
  ///     (``SettingsProfileMarketplaces/firstModelChoice(cwd:using:launch:stores:)``), or
  ///     `nil` (the default) for the router of `modelSource`. The start-up
  ///     load and each session load use the same choice. A test gives a
  ///     stub.
  ///   - sessionToolFactories: Factories of tools for each session. The
  ///     composition of each session runs them with the context of the
  ///     session (``SessionToolContext``), and mounts the tools after the
  ///     tools of the catalog. The default is none.
  ///   - readableFolder: Tells whether the process can read a working folder now with no
  ///     prompt. The composition gives it to the initializer of ``RoutedACPAgent``: the
  ///     reconcile of the transcript search index at launch reads only such folders. The
  ///     default, ``RoutedACPAgent/everyFolderIsReadable(_:)``, reads each folder. An app in
  ///     the App Sandbox gives the folders that it holds a bookmark for.
  ///   - sessionShareHost: The share calls of the host (D208), or `nil` (the default) for a
  ///     host with no share. The composition gives them to the initializer of
  ///     ``RoutedACPAgent``: the `sessions` tool of each session then shares a session through a
  ///     ``HostSessionSharer`` over them.
  ///   - importRoots: The folder of each source agent whose sessions the host can read (D209):
  ///     `~/.claude` and `~/.codex` of the real home folder in OpenTestudo, the bookmarked
  ///     folders in Testudo. None by default. The composition gives them to the initializer of
  ///     ``RoutedACPAgent``: the `externalSessions` query of the `sessions` group then
  ///     lists the sessions of these folders, and names each source with no folder.
  ///   - modelLoader: The loader of the models of the router, or `nil` (the default) for the
  ///     loader of `modelSource`. The router keeps the metadata source of `modelSource`. A host
  ///     test gives `.stub` and a scripted loader, for example
  ///     `makeScriptedModelLoader(script:templateCheck:)` of the test support, so the whole
  ///     composition runs over the scripted model.
  ///   - ruleJudgeModel: The decision model of the judge of the rules, or `nil` (the default) for
  ///     the decision slot of the resident profile, as in production. `nil` gives the decision
  ///     slot for each model source, also ``ModelSource/stub``. Only test code gives a judge: a
  ///     host test that is not about the rules gives `NoMatchRuleJudgeModel` of the test-support
  ///     product `FoundationModelsACPAgentTestJudge`, so that no test depends on the decision
  ///     slot of the stub profile as a judge. This library holds no such judge.
  /// - Returns: The composed agent, the model path it was built over, and
  ///   the configuration the load resolved.
  /// - Throws: `ToolModeError.openModeInSandbox` when `mode` is `.open` in
  ///   a sandboxed process, before any other work; the configuration load
  ///   errors, the creation error of a
  ///   throwaway directory of the router, or `ProfileResolutionError`
  ///   when the profile does not resolve. Each is fatal before the wire
  ///   opens.
  public static func compose(
    name: DotfolderName,
    workingDirectory: URL,
    home: AgentHome,
    mode: ToolMode,
    sandboxProbe: SandboxProbe = .live,
    openTestudoDownloadURL: URL? = nil,
    agentName: String? = nil,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    modelSource: ModelSource = .live,
    stubChunkGate: String? = nil,
    stubScript: String? = nil,
    secretStore: (any SecretStore)? = nil,
    huggingFaceTokenProvider: TokenProvider = .environment,
    modelStorage: (any ModelStorageSource)? = nil,
    sessionToolFactories: [SessionToolFactory] = [],
    reporting progress: ResolutionProgress? = nil,
    defaultProfileListing: (any DefaultProfileListing)? = nil,
    marketplaceLaunch: MarketplaceLaunchSync = MarketplaceLaunchSync(),
    profileFitSource: (any ProfileFitEstimating)? = nil,
    readableFolder: @escaping @Sendable (URL) -> Bool = RoutedACPAgent.everyFolderIsReadable,
    sessionShareHost: SessionShareHost? = nil,
    importRoots: [ImportSourceAgent: URL] = [:],
    modelLoader: (any ModelLoader)? = nil,
    ruleJudgeModel: (any DecisionModel)? = nil
  ) async throws -> ComposedAgent {
    // The check comes first, so a wrong mode fails before the router
    // builds and before any tool registers.
    try mode.validate(probe: sandboxProbe)
    let hooks = AgentHooks(dataDirectory: home.hooksDirectory)
    let settingsFolders = SettingsFolders(
      name: name, home: home, environment: environment,
      defaultProfileListing: defaultProfileListing)
    let router = try await AgentTracing.withStartStage(.router) {
      try makeRouter(
        for: modelSource,
        gatedBy: stubChunkGate,
        scriptedBy: stubScript,
        recordingInto: try makeRecordingsDirectory(),
        hooks: hooks.routerSetup,
        home: home,
        huggingFaceTokenProvider: huggingFaceTokenProvider,
        userLevelOf: ConfigurationLoader(
          settingsFolders: settingsFolders, workingDirectory: workingDirectory,
          secretStore: secretStore),
        modelLoader: modelLoader)
    }
    // The stores come before the choice, and the agent gets them: the launch sync of the choice and
    // the sessions use one store for each marketplace list.
    let launchStores = LaunchStores(
      settingsFolders: settingsFolders, secretStore: secretStore,
      watchService: HostDotfolderWatch.shared)
    let fallbackProfileName = await AgentTracing.withStartStage(.profileChoice) {
      await SettingsProfileMarketplaces(settingsFolders: settingsFolders)
        .firstModelChoice(
          cwd: workingDirectory, using: profileFitSource ?? router, launch: marketplaceLaunch,
          stores: launchStores.marketplaceStores)
    }
    let configuration: AgentConfiguration
    let agent: RoutedACPAgent
    do {
      configuration = try await AgentTracing.withStartStage(.configuration) {
        try ConfigurationLoader(
          settingsFolders: settingsFolders,
          workingDirectory: workingDirectory, secretStore: secretStore,
          fallbackProfileName: fallbackProfileName
        ).load().configuration
      }
      agent = try await RoutedACPAgent(
        name: name,
        router: router,
        hooks: hooks,
        configuration: configuration,
        reporting: progress,
        home: home,
        mode: mode,
        sandboxProbe: sandboxProbe,
        openTestudoDownloadURL: openTestudoDownloadURL,
        agentName: agentName,
        environment: environment,
        secretStore: secretStore,
        modelStorage: modelStorage
          ?? ModelStorage(
            cacheDirectory: home.modelCacheDirectory, tokenProvider: huggingFaceTokenProvider),
        sessionShareHost: sessionShareHost,
        importRoots: importRoots,
        fallbackProfile: .chosen(fallbackProfileName),
        defaultProfileListing: defaultProfileListing,
        marketplaceLaunch: marketplaceLaunch,
        launchStores: launchStores,
        readableFolder: readableFolder,
        ruleJudgeModel: ruleJudgeModel,
        sessionToolFactories: sessionToolFactories)
    } catch {
      // The launch sync can still run after a skip. Nothing else owns the stores yet.
      await launchStores.marketplaceStores.stop()
      await launchStores.settingsStore.stopWatching()
      throw error
    }
    return ComposedAgent(
      agent: agent, modelSource: modelSource, configuration: configuration)
  }

  /// Binds one more connection to ``agent`` (ACPA-5) and gives back the
  /// `Agent` that serves it: a ``RoutedACPConnection`` that names the
  /// connection on each call. An earlier connection stays bound.
  ///
  /// Call it from the factory closure of `AgentSideConnection`. It is
  /// synchronous and does not throw. It starts no transport and no serve
  /// loop: the connection that called it serves the agent.
  ///
  /// - Parameter connection: The connection around the agent.
  /// - Returns: The `Agent` of `connection`.
  public func agent(boundTo connection: AgentSideConnection) -> any Agent {
    agent.bind(connection: connection)
  }

  /// The reads of a host on the changes of the transcript search index of the server
  /// (``RoutedACPAgent/transcriptSearchChanges`` of ``agent``): the change stream, the turns of
  /// one session, and all turns. The Mac app reads it for the Spotlight items of the sessions of
  /// the server.
  public var transcriptSearchChanges: TranscriptSearchChanges {
    agent.transcriptSearchChanges
  }

  /// The content catalog of the server for the Spotlight items of the host (D214)
  /// (``RoutedACPAgent/contentCatalog`` of ``agent``). The host only reads through it.
  public var contentCatalog: ContentCatalog {
    agent.contentCatalog
  }

  /// Gives the source of the boards of the folders to the content catalog (D214)
  /// (``RoutedACPAgent/useBoardContentSource(_:)`` of ``agent``).
  ///
  /// - Parameter source: The source, or `nil`.
  public func useBoardContentSource(_ source: (any BoardContentSource)?) {
    agent.useBoardContentSource(source)
  }

  /// Replaces all the import roots of the host (D209) on ``agent``
  /// (``RoutedACPAgent/setImportRoots(_:)``). The next `externalSessions` query or
  /// `continueExternalSession` mutation reads the new roots, with no new composition: Testudo calls it
  /// when the user gives the access to `~/.claude` or `~/.codex` through the open panel after
  /// the launch.
  ///
  /// - Parameter roots: The folder of each source agent whose sessions the host can read now.
  public func setImportRoots(_ roots: [ImportSourceAgent: URL]) async {
    await agent.setImportRoots(roots)
  }

  /// Makes a new stream of the turn ends of the sessions of the server
  /// (``RoutedACPAgent/turnEnds()`` of ``agent``). A host with a share that Keep Updated is on
  /// for updates the share at each turn end of its session (D208 Q74).
  ///
  /// - Returns: The stream of the turn ends after this call.
  public func turnEnds() -> AsyncStream<SessionId> {
    agent.turnEnds()
  }

  /// Binds ``agent`` to the agent side of `transport`, so a client
  /// on the other end drives it over ACP.
  ///
  /// The `acp-agent` executable hands the agent to a connection here
  /// alone. `run` gives one end of `InMemoryTransport.pair()`, and `acp`
  /// gives stdin and stdout; nothing else about the two modes differs
  /// (cli-plan.md §4).
  ///
  /// - Parameters:
  ///   - transport: The wire end the agent serves on.
  ///   - logger: The diagnostic sink of the connection. It writes
  ///     to stderr or nowhere, never to stdout (cli-plan.md §5.6).
  /// - Returns: The bound connection.
  public func serve(
    over transport: any ACPTransport, logger: ACPLogger = .disabled
  ) async -> AgentSideConnection {
    // No time limit: a request of the agent to the client (a permission, an
    // elicitation) waits for a person, so no number has a source. A cancel
    // and the close of the connection end it.
    await AgentSideConnection(stream: transport, logger: logger, requestTimeLimit: .noLimit) {
      connection in
      agent(boundTo: connection)
    }
  }

  /// Waits until ``agent`` removed the row of each connection that
  /// ``agent(boundTo:)`` bound, after the close of that connection, and
  /// freed its sessions (``RoutedACPAgent/waitForConnectionTeardown()``).
  ///
  /// A closed connection does not close its sessions: they go on with no
  /// owner (ACPA-5d, D68). A host that ends its process calls this, and
  /// then ``closeOpenSessions()``. The wait returns at once when its task is
  /// cancelled.
  public func waitForConnectionTeardown() async {
    await agent.waitForConnectionTeardown()
  }

  /// Closes each open session of ``agent``, as `session/close` does, at
  /// the end of the host (``RoutedACPAgent/closeOpenSessions()``).
  ///
  /// A host does not have to send `session/close`: it calls this after
  /// its connections closed and before the process exits, so the agent
  /// writes the history of each session and stops its MCP servers.
  public func closeOpenSessions() async {
    await agent.closeOpenSessions()
  }

  /// The orderly shutdown of the host at the end of the process
  /// (``RoutedACPAgent/shutdown()``): the live sessions are suspended first, and the working
  /// agent runs stay restorable.
  public func shutdown() async {
    await agent.shutdown()
  }

  /// The end of the host process, in the one correct order: runs the orderly shutdown
  /// (``shutdown()``), closes the agent side of each connection that is still open, and then
  /// waits until the connections are torn down (``waitForConnectionTeardown()``)
  /// (``RoutedACPAgent/shutdownAfterConnectionTeardown()``).
  ///
  /// `acp-agent acp` and `acp-agent run` call it when the process ends. The order matters:
  /// a closed connection is torn down only after its open prompts end, so the shutdown must pause
  /// the open work first. A cancel of the call closes the open connections at once, and the call
  /// then does not wait for a stop that has not ended. The open work stays restorable.
  ///
  /// It does not close the parts that each agent of the process shares (the Kanban host and the
  /// folder watcher of the process): the end of the process (`HostProcessEnd.run(shuttingDown:)`
  /// of FoundationModelsACPAgentKanban) calls this function for each agent, and then closes them.
  ///
  /// After the call, the host cannot use a connection that the agent closed. Over
  /// `InMemoryTransport`, the end of the host reads the end of its input: its `closed` gives
  /// `endOfInput`, and each later request on it fails with `ConnectionError.closed`. A host that
  /// keeps a window open after the shutdown binds a new connection to a new agent.
  public func shutdownAfterConnectionTeardown() async {
    await agent.shutdownAfterConnectionTeardown()
  }

  /// Makes the router of one model path.
  ///
  /// Both paths take the recordings directory, because that directory is
  /// what sets the recorder on: a router built without one holds the
  /// no-op sink, and every event of every session drops.
  /// Each session then names its own root, and Router records the
  /// session to `<root>/<sessionId>/`.
  ///
  /// The live loader takes no progress callback. The callback of its
  /// init receives only the loads of the Extras model pool. A router load
  /// gives its download bytes to the `ResolutionProgress` of the resolve,
  /// and the download bar of cli-plan.md §5.7 observes that object.
  ///
  /// - Parameters:
  ///   - modelSource: The model path to build the router over.
  ///   - chunkGate: The path of the named pipe of a stub answer, or
  ///     `nil` (the default) for the library's one-chunk echo. The live
  ///     path ignores it.
  ///   - stubScript: The path of the script file of the stub model, or
  ///     `nil` (the default) for the echo. The live path ignores it. A
  ///     script wins over `chunkGate`.
  ///   - recordingsDirectory: The router's own recordings root — see
  ///     ``makeRecordingsDirectory()`` — or `nil` (the default) to record
  ///     nothing, as for a router that only sizes the profiles.
  ///   - hooks: The dispatcher that each session of the router sends its
  ///     hook events to: the ``AgentHooks/dispatcher`` of the agent, or
  ///     `nil` (the default) for no hooks.
  ///   - home: The home of the host. The live path takes the metadata cache
  ///     of the router (``AgentHome/routerCacheDirectory``) and the model
  ///     cache (``AgentHome/modelCacheDirectory``) from it. The stub path
  ///     ignores it, because it downloads nothing and keeps its stub
  ///     metadata in a throwaway folder.
  ///   - huggingFaceTokenProvider: The provider of the Hugging Face token of
  ///     the host. The live path gives it to the loader, for each download,
  ///     and to the `HuggingFaceMetadataSource` of the router, for each
  ///     sizing request. The stub path ignores it.
  ///   - cluster: The `cluster:` section of the user level
  ///     (``ClusterConfiguration``). The live path gives its mode and its
  ///     options to the router and to the live loader. The stub path ignores
  ///     it. The default is the cluster off.
  ///   - modelLoader: The loader of the models of the router, or `nil` (the
  ///     default) for the loader of `modelSource`.
  /// - Returns: A router over `LiveModelLoader` for ``ModelSource/live``,
  ///   or the library's `EchoModel` router — stub machine, stub
  ///   metadata, echo loader — for ``ModelSource/stub``.
  /// - Throws: The directory-creation error of the stub cache, or the
  ///   ``ScriptedStubScriptError`` of a script file that cannot be read or
  ///   is not valid.
  static func makeRouter(
    for modelSource: ModelSource,
    gatedBy chunkGate: String? = nil,
    scriptedBy stubScript: String? = nil,
    recordingInto recordingsDirectory: URL? = nil,
    hooks: RouterHookSetup? = nil,
    home: AgentHome,
    huggingFaceTokenProvider: TokenProvider,
    cluster: ClusterConfiguration = ClusterConfiguration(),
    modelLoader: (any ModelLoader)? = nil
  ) throws -> Router {
    switch modelSource {
    case .live:
      try makeLiveRouter(
        recordingInto: recordingsDirectory, hooks: hooks, home: home,
        huggingFaceTokenProvider: huggingFaceTokenProvider, cluster: cluster,
        modelLoader: modelLoader)
    case .stub:
      EchoModel.makeRouter(
        cacheDirectory: try makeStubCacheDirectory(),
        recordingsDirectory: recordingsDirectory,
        loader: try modelLoader ?? makeStubLoader(gatedBy: chunkGate, scriptedBy: stubScript),
        hooks: hooks,
        toolOutputFolder: home.toolOutputFolder)
    }
  }

  /// Makes the router of one model path with the `cluster:` section of the
  /// user level that `loader` reads (``ConfigurationLoader/loadUserCluster()``):
  /// the router of ``compose(name:workingDirectory:home:mode:sandboxProbe:openTestudoDownloadURL:agentName:environment:modelSource:stubChunkGate:stubScript:secretStore:huggingFaceTokenProvider:modelStorage:sessionToolFactories:reporting:marketplaceLaunch:profileFitSource:readableFolder:sessionShareHost:importRoots:modelLoader:)``.
  ///
  /// There is one router for each process, and the composition builds it
  /// before the load of the configuration, thus it reads the section of the
  /// user level here, and the section of a session level does not reach
  /// the router.
  ///
  /// - Parameters:
  ///   - modelSource: The model path to build the router over.
  ///   - chunkGate: The path of the named pipe of a stub answer, or `nil`.
  ///   - stubScript: The path of the script file of the stub model, or `nil`.
  ///   - recordingsDirectory: The recordings root of the router, or `nil`.
  ///   - hooks: The hook dispatcher of the sessions of the router, or `nil`.
  ///   - home: The home of the host.
  ///   - huggingFaceTokenProvider: The provider of the Hugging Face token of
  ///     the host.
  ///   - loader: The configuration loader whose user level gives the
  ///     section.
  ///   - modelLoader: The loader of the models of the router, or `nil` (the
  ///     default) for the loader of `modelSource`.
  /// - Returns: The router of
  ///   ``makeRouter(for:gatedBy:scriptedBy:recordingInto:hooks:home:huggingFaceTokenProvider:cluster:modelLoader:)``
  ///   with the section.
  /// - Throws: What ``ConfigurationLoader/loadUserCluster()`` throws, and
  ///   what the router construction throws.
  static func makeRouter(
    for modelSource: ModelSource,
    gatedBy chunkGate: String? = nil,
    scriptedBy stubScript: String? = nil,
    recordingInto recordingsDirectory: URL? = nil,
    hooks: RouterHookSetup? = nil,
    home: AgentHome,
    huggingFaceTokenProvider: TokenProvider,
    userLevelOf loader: ConfigurationLoader,
    modelLoader: (any ModelLoader)? = nil
  ) throws -> Router {
    try makeRouter(
      for: modelSource, gatedBy: chunkGate, scriptedBy: stubScript,
      recordingInto: recordingsDirectory, hooks: hooks, home: home,
      huggingFaceTokenProvider: huggingFaceTokenProvider, cluster: loader.loadUserCluster(),
      modelLoader: modelLoader)
  }

  /// Makes the router of the live path: the metadata cache and the model
  /// cache of `home`, a `HuggingFaceMetadataSource` and a `LiveModelLoader`
  /// over `huggingFaceTokenProvider`, and the cluster mode and options of
  /// `cluster` on the router and on its loader. The router watches the
  /// inbox folders of its sessions with the one folder watcher of the
  /// process (``HostFolderWatcher/shared``).
  ///
  /// - Parameters:
  ///   - recordingsDirectory: The recordings root of the router, or `nil`
  ///     (the default) to record nothing.
  ///   - hooks: The hook dispatcher of the sessions of the router, or `nil`
  ///     (the default) for no hooks.
  ///   - home: The home of the host.
  ///   - huggingFaceTokenProvider: The provider of the Hugging Face token of
  ///     each download and each sizing request.
  ///   - cluster: The `cluster:` section of the user level.
  ///   - modelLoader: The loader of the models of the router, or `nil` (the
  ///     default) for the live loader.
  /// - Returns: The router. Its construction loads no model and asks no
  ///   network endpoint.
  /// - Throws: ``ConfigurationError/unresolvedSecret(keyPath:reference:)``
  ///   for a login secret of `cluster` with no value.
  static func makeLiveRouter(
    recordingInto recordingsDirectory: URL? = nil, hooks: RouterHookSetup? = nil,
    home: AgentHome, huggingFaceTokenProvider: TokenProvider, cluster: ClusterConfiguration,
    modelLoader: (any ModelLoader)? = nil
  ) throws -> Router {
    let mode = try cluster.mode
    let options = cluster.options
    return Router(
      cacheDir: home.routerCacheDirectory,
      recordingsDir: recordingsDirectory,
      metadataSource: HuggingFaceMetadataSource(tokenProvider: huggingFaceTokenProvider),
      loader: modelLoader
        ?? makeLiveModelLoader(
          modelCacheDirectory: home.modelCacheDirectory, tokenProvider: huggingFaceTokenProvider,
          cluster: mode, clusterOptions: options),
      cluster: mode,
      clusterOptions: options,
      hooks: hooks,
      toolOutputFolder: home.toolOutputFolder,
      folderWatcher: HostFolderWatcher.shared)
  }

  /// Makes the fit source of the choice of the default profile for a host
  /// that has no agent, such as the `config show` and `doctor` commands of
  /// the `acp-agent` CLI. It gives the same fit as the router of
  /// ``compose(name:workingDirectory:home:mode:sandboxProbe:openTestudoDownloadURL:agentName:environment:modelSource:stubChunkGate:stubScript:secretStore:huggingFaceTokenProvider:modelStorage:sessionToolFactories:reporting:marketplaceLaunch:profileFitSource:readableFolder:sessionShareHost:importRoots:modelLoader:)``:
  /// its router is the router of
  /// ``makeRouter(for:gatedBy:scriptedBy:recordingInto:hooks:home:huggingFaceTokenProvider:userLevelOf:modelLoader:)``,
  /// with the cluster mode of the `cluster:` section of the user level, and
  /// it loads no model.
  ///
  /// Making the source reads no configuration file and no Keychain item,
  /// because a Keychain read can prompt the person: the first fit reads the
  /// section and builds the router (``DeferredRouterFitSource``). With an
  /// enabled section, a fit can thus run the discovery of the cluster.
  ///
  /// - Parameters:
  ///   - modelSource: The model path. ``ModelSource/live`` sizes the models
  ///     with Hugging Face metadata, against the memory of this machine or
  ///     of the cluster of the section; ``ModelSource/stub`` sizes the stub
  ///     models against the stub machine.
  ///   - home: The home of the host. The live path keeps the metadata cache
  ///     in ``AgentHome/routerCacheDirectory``.
  ///   - huggingFaceTokenProvider: The provider of the Hugging Face token of
  ///     each sizing request. The default `.environment` reads `HF_TOKEN`,
  ///     then `~/.cache/huggingface/token`. The stub path ignores it.
  ///   - loader: The configuration loader whose user level gives the
  ///     `cluster:` section (``ConfigurationLoader/loadUserCluster()``).
  /// - Returns: The fit source. When the section does not load, or the
  ///   router cannot be built, each fit is a report that does not fit, with
  ///   the error as its failure, so the choice is the smallest profile.
  public static func makeProfileFitSource(
    for modelSource: ModelSource, home: AgentHome,
    huggingFaceTokenProvider: TokenProvider = .environment,
    userLevelOf loader: ConfigurationLoader
  ) -> any ProfileFitEstimating {
    DeferredRouterFitSource {
      try makeRouter(
        for: modelSource, home: home, huggingFaceTokenProvider: huggingFaceTokenProvider,
        userLevelOf: loader)
    }
  }

  /// Makes the resolver of the profile check of `doctor`
  /// (``ProfileDoctor``) for one model path. The resolver asks the same
  /// metadata source as the router of that path
  /// (``makeRouter(for:gatedBy:scriptedBy:recordingInto:hooks:home:huggingFaceTokenProvider:cluster:modelLoader:)``),
  /// so a host that loads no model from Hugging Face also looks up no model
  /// there.
  ///
  /// - Parameters:
  ///   - modelSource: The model path. ``ModelSource/live`` reads each
  ///     repository tree from the Hugging Face Hub. ``ModelSource/stub``
  ///     reads the stub tree, which lists the same files for each
  ///     repository, and sends no network request.
  ///   - home: The home of the host. Both paths price a download against
  ///     its model cache (``AgentHome/modelCacheDirectory``).
  ///   - environment: The environment of the host, which the live path
  ///     gives to ``SystemModelResolver/init(environment:modelCacheDirectory:)``.
  /// - Returns: The resolver.
  public static func makeModelResolver(
    for modelSource: ModelSource, home: AgentHome, environment: [String: String]
  ) -> any ModelResolver {
    switch modelSource {
    case .live:
      SystemModelResolver(environment: environment, modelCacheDirectory: home.modelCacheDirectory)
    case .stub:
      SystemModelResolver(source: StubMetadata(), cacheDirectory: home.modelCacheDirectory)
    }
  }

  /// Makes the loader of the live path over one model cache folder and one
  /// token provider.
  ///
  /// - Parameters:
  ///   - modelCacheDirectory: The Hugging Face hub cache folder of the home
  ///     (``AgentHome/modelCacheDirectory``). Each download writes to it,
  ///     and each load reads the weights from it, also when `HF_HUB_CACHE`
  ///     or `HF_HOME` of the process names a different folder.
  ///   - tokenProvider: The provider of the Hugging Face token of the host,
  ///     which each download sends.
  ///   - offline: `true` to send no Hub request, `false` to ask the Hub for
  ///     the files that the cache does not have, or `nil` (the default) to
  ///     read `HF_HUB_OFFLINE`. A unit test gives `true`.
  ///   - cluster: The cluster mode of the router (``ClusterConfiguration/mode``).
  ///     The loader gets the same mode and options as the router, as Router
  ///     asks of a clustered router. The default is `.off`.
  ///   - clusterOptions: The cluster options of the router
  ///     (``ClusterConfiguration/options``). The default is the defaults of
  ///     `ClusterOptions`.
  /// - Returns: The live loader over that cache.
  static func makeLiveModelLoader(
    modelCacheDirectory: URL, tokenProvider: TokenProvider, offline: Bool? = nil,
    cluster: ClusterMode = .off, clusterOptions: ClusterOptions = ClusterOptions()
  ) -> LiveModelLoader {
    LiveModelLoader(
      cacheDirectory: modelCacheDirectory, tokenProvider: tokenProvider, offline: offline,
      cluster: cluster, clusterOptions: clusterOptions)
  }

  /// Makes the loader of the stub path.
  ///
  /// - Parameters:
  ///   - chunkGate: The path of the named pipe, or `nil`.
  ///   - stubScript: The path of the script file, or `nil`.
  /// - Returns: A loader over ``ScriptedLLMContainer`` in a
  ///   `HookLayeredLLMContainer` when `stubScript` is given. Else the
  ///   library's own stub loader when `chunkGate` is `nil`, and one over
  ///   ``GatedEchoLLMContainer`` otherwise. Each container of the loader
  ///   shares one ``StubChunkGate``.
  ///
  ///   A scripted container calls its tools directly: Router puts the tool
  ///   layers (the no-op check, the repetition check and the tool hook
  ///   layer) on the tools of the live backend only. The wrapper gives each
  ///   tool of a scripted session the same layers, so a scripted tool call
  ///   sends `PreToolUse`, `PreToolResult` and `PostToolUse`, and
  ///   `SnapshotHook` takes a checkpoint of the files that the call changed.
  /// - Throws: The ``ScriptedStubScriptError`` of a script file that cannot
  ///   be read or is not valid. The file is read here, once, so a bad file
  ///   stops the composition before the wire opens.
  static func makeStubLoader(
    gatedBy chunkGate: String?, scriptedBy stubScript: String?
  ) throws -> StubModelLoader {
    if let stubScript {
      let script = try ScriptedStubScript.load(fromPath: stubScript)
      return StubModelLoader { _ in
        HookLayeredLLMContainer(wrapping: ScriptedLLMContainer(playbook: .sessions(script)))
      }
    }
    guard let chunkGate else {
      return StubModelLoader()
    }
    let gate = StubChunkGate(path: chunkGate)
    return StubModelLoader { _ in GatedEchoLLMContainer(gate: gate) }
  }

  /// Makes a fresh throwaway directory for a stub router's cache — see
  /// ``stubCacheDirectoryPrefix``.
  ///
  /// - Returns: The created directory, under the temporary directory.
  /// - Throws: The directory-creation error.
  private static func makeStubCacheDirectory() throws -> URL {
    try makeThrowawayDirectory(prefix: stubCacheDirectoryPrefix)
  }

  /// Makes the router's own recordings root: a fresh throwaway
  /// directory, one for each composition.
  ///
  /// The router root is the switch, and not a destination. Router writes
  /// each session to the root that session was given — the project's
  /// `transcripts.location` — so nothing a user reads is written here.
  /// Three facts make a throwaway directory the correct switch:
  ///
  /// - `JSONLRecorder` locks its own root. Two agent processes in one
  ///   project would then contend for one lock, and the process that
  ///   loses records nothing. A root per process cannot contend.
  /// - A session that names no root of its own records under the router
  ///   root. The librarian sessions of the tool catalog are such
  ///   sessions, and a project root would mix them into the project's
  ///   own transcripts.
  /// - An `acp` server opens sessions in directories other than the one
  ///   it started in, so its start-up directory must not become a
  ///   recording root.
  ///
  /// - Returns: The created directory, under the temporary directory.
  /// - Throws: The directory-creation error.
  private static func makeRecordingsDirectory() throws -> URL {
    try makeThrowawayDirectory(prefix: recordingsDirectoryPrefix)
  }

  /// Makes a fresh directory in the throwaway folder of this process
  /// (``ProcessThrowawayFolder/current``), named `prefix` and a new UUID.
  ///
  /// - Parameter prefix: The name prefix, which says what the directory
  ///   is for.
  /// - Returns: The created directory.
  /// - Throws: The directory-creation error.
  private static func makeThrowawayDirectory(prefix: String) throws -> URL {
    let directory = try ProcessThrowawayFolder.current()
      .appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }
}
