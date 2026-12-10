import ACPImport
import FolderWatch
import Foundation
import FoundationModels
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestJudge
import FoundationModelsAgents
import protocol FoundationModelsDecision.DecisionModel
import FoundationModelsExtras
import FoundationModelsRouter
import Testing
import Tracing

// MARK: - A resolved profile over stub models
//
// `ToolCatalog` needs a resolved `LanguageModelProfile`: the librarian slot
// of the `searchTools` selection tier and the skills selection tier both come
// from it. Router makes no profile publicly — `LanguageModelProfile.init` is
// package-internal — so these factories stand up an agent, or a profile,
// over the library's own deterministic model path, `EchoModel`: a router
// over models that download nothing and generate nothing but the prompt.
// The library carries that path because the agent CLI's
// test-only `acp-agent-stub` binary builds on it too (cli-plan.md §9);
// `ScriptedModel.swift` plugs its scripted containers into the same
// `StubModelLoader` seam.

/// Makes an agent over a stub router, so the construction-time profile
/// resolution downloads nothing and touches no network. The one test
/// agent factory: every suite constructs through it.
///
/// The agent's environment does not come from the process, so a session
/// never reads the real process environment. The home of the agent is a
/// custom home over throwaway folders, so nothing touches the real home
/// directory either. The environment holds the keys of `environment` and
/// one key more: the defaults layer of ``StubAgentDefaultsLayer``, which
/// turns the code context off for each session of the agent, and whose one
/// marketplace is the local fixture marketplace of the default profiles.
///
/// - Parameters:
///   - name: The bare dotfolder name to construct the agent with.
///   - cacheDirectory: Where the router caches. A fresh temporary
///     directory per call keeps runs of one suite apart.
///   - recordingsDirectory: The durable transcripts root, or `nil` (the
///     default) to record nothing — a session-composition suite passes a
///     value so `makeSession` writes the session directory to disk.
///   - userDirectory: The synced root of the custom home of the agent, or
///     `nil` for a new throwaway folder (``AgentHomeFixture``). The user
///     layer of `config.yaml` is this folder, the user layer of the skills
///     is its `skills` folder, and no stack reads the real home directory.
///   - loader: The loader the router loads through.
///   - configuration: The agent configuration whose `profile` section the
///     agent resolves at construction. ``StubProfileConfiguration/configuration``
///     by default, whose `standard` and `flash` slots name one model, so
///     Router loads one container for both. A suite that must tell the two slots apart gives
///     a configuration whose `flash` slot names a model of its own.
///   - tracer: The tracer of each Router session, or `nil` (the default) to
///     read `InstrumentationSystem.tracer` at call time. A suite that
///     captures the Router spans gives the tracer of its capture — see
///     ``EchoModel/makeRouter(cacheDirectory:recordingsDirectory:loader:tracer:hooks:)``.
///   - inlineSettleGrace: The settle period of each session of the agent,
///     in seconds. The default is ``CatalogContext/defaultInlineSettleGrace``,
///     the value of the production agent. A suite that proves the settle
///     period gives a shorter value.
///   - environment: The host environment of the agent, below the key of
///     the defaults layer. Empty by default. A suite that proves that the
///     host environment reaches the session tools gives keys here.
///   - secretStore: The store that gives the value of each secret
///     reference of the configuration. The default is an empty in-memory
///     store, so no session load touches the real Keychain.
///   - userDeviceTokens: The bearer tokens of the devices of the user that
///     the host gives the agent (ACPA-5b). None by default, so a connection
///     with any token is `external`.
///   - mode: The tool mode of the agent. `.open` by default, the mode of
///     the `acp-agent` CLI. A suite that tests the `sandboxed` mode gives it
///     here.
///   - sandboxProbe: The probe that tells the agent if the process is
///     sandboxed. The default reads the test process, which is not
///     sandboxed. A suite that tests the check of the mode gives
///     `.fixed(_:)`.
///   - sessionShareHost: The share calls of the host that the `sessions`
///     tool of each session uses, or `nil` (the default) for an agent with
///     no sharer. A suite of the share of a session gives fake calls here.
///   - importRoots: The folder of each source agent whose sessions the
///     importer of the `sessions` tool lists. None by default. A suite of the
///     import gives fixture roots in a temporary folder here.
///   - agentConflictVersions: The conflict source of the agent registry of
///     each session. The default, ``InertConflictVersionSource``, adds no
///     file presenter. A suite of that seam gives a recording source here.
///   - folderWatcher: The one folder watcher of the agent, or `nil` for no
///     watch. The default is `HostFolderWatcher.shared`, the watcher of the
///     production agent. A suite of a watch that cannot start gives a watcher
///     over fake folder events here.
///   - ruleJudgeModel: The decision model of the judge of the rules. The default,
///     ``NoMatchRuleJudgeModel``, says that no rule applies, so that a test
///     that is not about the rules does not depend on a model judge. A test
///     of the rules gives its own judge, or `nil`: then the decision slot of
///     the stub profile is the judge, and it cannot decide.
///   - scheduleSeams: The hardware id of this Mac and the clock of the
///     scheduler of the process. The default is the live pair. A suite of
///     the schedules gives a clock that the test moves.
///   - prepareRouter: The work on the router before the agent resolves its
///     profile. A suite that drives the timers of its runs gives the router
///     a `ManualRunClock` here. It does nothing by default.
/// - Returns: The constructed agent.
/// - Throws: `DotfolderNameError` when `name` is refused,
///   `ProfileResolutionError` when the stub resolution fails, or the
///   write error of the defaults layer.
public func makeStubAgent(
  name: String,
  cacheDirectory: URL,
  recordingsDirectory: URL? = nil,
  userDirectory: URL? = nil,
  loader: any ModelLoader = StubModelLoader(),
  configuration: AgentConfiguration = StubProfileConfiguration.configuration,
  tracer: (any Tracer)? = nil,
  inlineSettleGrace: TimeInterval = CatalogContext.defaultInlineSettleGrace,
  environment: [String: String] = [:],
  secretStore: any SecretStore = InMemorySecretStore(),
  userDeviceTokens: Set<String> = [],
  mode: ToolMode = .open,
  sandboxProbe: SandboxProbe = .live,
  sessionShareHost: SessionShareHost? = nil,
  importRoots: [ImportSourceAgent: URL] = [:],
  agentConflictVersions: any AgentConflictVersionSource = InertConflictVersionSource(),
  folderWatcher: FolderWatcher? = HostFolderWatcher.shared,
  ruleJudgeModel: (any DecisionModel)? = NoMatchRuleJudgeModel(),
  scheduleSeams: ScheduleSeams = .live,
  prepareRouter: @Sendable (Router) async -> Void = { _ in }
) async throws -> RoutedACPAgent {
  // A custom home over throwaway folders, so no test reads or writes the
  // real home; the hooks of the production composition keep their data in
  // its hooks folder.
  let home = AgentHomeFixture.make(label: "StubAgent", synced: userDirectory)
  let hooks = AgentHooks(dataDirectory: home.hooksDirectory)
  let router = EchoModel.makeRouter(
    cacheDirectory: cacheDirectory,
    recordingsDirectory: recordingsDirectory,
    loader: loader,
    tracer: tracer,
    hooks: hooks.routerSetup)
  await prepareRouter(router)
  let agent = try await RoutedACPAgent(
    name: DotfolderName(name),
    router: router,
    hooks: hooks,
    configuration: configuration,
    home: home,
    mode: mode,
    sandboxProbe: sandboxProbe,
    environment: StubAgentDefaultsLayer.makeEnvironment(name: name, base: environment),
    inlineSettleGrace: inlineSettleGrace,
    secretStore: secretStore,
    userDeviceTokens: userDeviceTokens,
    modelStorage: offlineModelStorage(of: home),
    sessionShareHost: sessionShareHost,
    importRoots: importRoots,
    defaultProfileListing: FakeDefaultProfileListing.fixture,
    agentConflictVersions: agentConflictVersions,
    folderWatcher: folderWatcher,
    scheduleSeams: scheduleSeams,
    ruleJudgeModel: ruleJudgeModel)
  // The trait of the test shuts the agent down after the test, so each watch of the agent stops
  // on the close path of the product and not on its release (card ^qytf60q). A test that waits
  // for the release of the agent hands it back (`HarnessRegistry.letGo(of:)`). A suite with no
  // trait gets an issue. The child process of an exit test runs no trait, and its own end ends
  // the agent, so it registers nothing.
  if ExitTest.current == nil {
    HarnessRegistry.endAfterTheCurrentTest(agent)
  }
  return agent
}

// MARK: - The defaults layer of a stub agent

/// The defaults layer that ``makeStubAgent(name:cacheDirectory:recordingsDirectory:userDirectory:loader:configuration:tracer:inlineSettleGrace:environment:secretStore:userDeviceTokens:mode:sandboxProbe:sessionShareHost:importRoots:agentConflictVersions:folderWatcher:ruleJudgeModel:scheduleSeams:prepareRouter:)``
/// gives each agent: the lowest layer of the configuration stack, below the
/// user layer and the project layer.
///
/// Its `config.yaml` turns the code context off. A code context starts an
/// FSEvents stream for its workspace, and fseventsd registers the streams
/// of the whole machine one at a time. On a loaded machine one registration
/// takes 0.1 s to 0.3 s, and ten registrations at the same time take more
/// than 9 s. Thus in a parallel run each fixture waited for the code
/// contexts of all the other fixtures, and a test that made two or more
/// fixtures waited two or more times (task `^vjaka1g`). No unit test reads
/// the code context through an agent: `ToolCatalogTests` tests it through
/// `ToolCatalog`. A test that needs it through an agent turns it on in its
/// project layer, which is higher than this layer.
///
/// The `config.yaml` also sets `tools.marketplaces` to the fixture
/// marketplace of the profiles (``ProfileMarketplaceFixture``), a local
/// folder. The default list names the `swissarmyhammer/skills` repository on
/// GitHub, and a session start fetches each marketplace. A unit test must not
/// use the network. The agent has no compiled profile: the default profiles
/// are in the `profiles` folder of a marketplace (D226). Thus the fixture
/// folder gives the default profiles to each load, with no fetch, and it
/// gives no skill and no agent. A test that needs a marketplace of skills
/// gives a local git repository in its own configuration
/// (`SkillsMarketplaceTests`).
///
/// A suite that composes the CLI agent through `AgentComposition` gives the
/// same layer to the environment of that composition.
public enum StubAgentDefaultsLayer {
  /// The `config.yaml` of the layer.
  static var configYAML: String { ProfileMarketplaceFixture.toolsYAML(codeContext: false) }

  /// The suffix of the environment key that `DotfolderStack` reads the
  /// defaults layer root from: `<NAME>_DEFAULTS_DIR`, with the dotfolder
  /// name in upper case.
  public static let environmentKeySuffix = "_DEFAULTS_DIR"

  /// Writes the layer into a fresh directory, and returns `base` with the
  /// key that names that directory as the defaults layer root of `name`.
  ///
  /// - Parameters:
  ///   - name: The bare dotfolder name of the agent.
  ///   - base: The environment the agent reads otherwise. Empty by default.
  /// - Returns: `base`, with the defaults layer key added.
  /// - Throws: The directory-creation or write error.
  public static func makeEnvironment(
    name: String, base: [String: String] = [:]
  ) throws -> [String: String] {
    try makeEnvironment(name: name, base: base, configYAML: configYAML)
  }

  /// Writes a defaults layer with a `config.yaml` into a fresh directory,
  /// and returns `base` with the key that names that directory as the
  /// defaults layer root of `name`.
  ///
  /// - Parameters:
  ///   - name: The bare dotfolder name of the agent.
  ///   - base: The environment the agent reads otherwise.
  ///   - configYAML: The `config.yaml` of the layer.
  /// - Returns: `base`, with the defaults layer key added.
  /// - Throws: The directory-creation or write error.
  public static func makeEnvironment(
    name: String, base: [String: String], configYAML: String
  ) throws -> [String: String] {
    let root = makeResolvedDirectory(label: "StubAgentDefaultsLayer")
    try ConfigFileFixture.write(configYAML, in: root)
    var environment = base
    environment[name.uppercased() + environmentKeySuffix] = root.path
    return environment
  }
}

/// Resolves a profile over the stub models, resident and generation-free.
///
/// - Parameters:
///   - cacheDirectory: Where the router caches. A fresh temporary
///     directory per call keeps runs of one suite apart.
///   - recordingsDirectory: The durable transcripts root, or `nil` (the
///     default) to record nothing.
///   - loader: The loader the router loads through. The default vends the
///     echo containers; a recording test injects a transcript-accumulating
///     container through ``StubModelLoader/makeLLMContainer``.
/// - Returns: The resolved profile. It retains its router, so the caller
///   holds the profile alone.
/// - Throws: Whatever resolving the profile throws.
public func makeStubProfile(
  cacheDirectory: URL,
  recordingsDirectory: URL? = nil,
  loader: StubModelLoader = StubModelLoader()
) async throws -> LanguageModelProfile {
  try await resolveStubProfile(
    on: EchoModel.makeRouter(
      cacheDirectory: cacheDirectory,
      recordingsDirectory: recordingsDirectory,
      loader: loader
    ))
}

/// Resolves the stub profile on a router the caller made, so the caller
/// keeps the router — and its `sessionDirectory` — beside the profile.
///
/// - Parameter router: The router to resolve on, made with
///   `EchoModel.makeRouter`.
/// - Returns: The resolved profile. It retains `router`.
/// - Throws: Whatever resolving the profile throws.
public func resolveStubProfile(on router: Router) async throws -> LanguageModelProfile {
  try await router.resolve(
    profile: ProfileDefinition(
      name: "stub",
      description: "the stub profile these fixtures run on",
      standard: ["stub/standard"],
      flash: ["stub/flash"],
      embedding: ["stub/embedding"]
    ),
    reporting: ResolutionProgress()
  )
}
