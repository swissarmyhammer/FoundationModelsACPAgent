import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModels
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsCodeContext
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRouter
import FoundationModelsSkills
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The composition matrix of `ToolCatalog`: the
/// session tools a default context mounts, the enable and disable codec,
/// the root-set confinement of the files verbs, and the watched skills
/// registry.
///
/// The per-verb argument and output structs of the capability modules are
/// internal upstream, so composition is asserted through the built
/// `APISurface.entries` paths, and a verb is exercised through the public
/// `ToolInvoker.invoke(_:content:)` door with its wire JSON.
@Suite struct ToolCatalogTests {
  /// The surface path of the files read verb.
  private static let readVerbPath = FilesVerbSupport.readVerbPath

  /// The surface path of the shell run verb.
  private static let executeVerbPath = "shell.run"

  /// The noun the files capability owns on the surface.
  private static let filesNoun = "files"

  /// The noun the shell capability owns on the surface.
  private static let shellNoun = "shell"

  /// The noun the web capability owns on the surface.
  private static let webNoun = "web"

  /// The surface path of the web search verb.
  private static let webSearchPath = "web.search"

  /// The surface path of the web read verb (`read web`; `fetch` is a
  /// synonym of its verb, not a verb of the surface).
  private static let webReadPath = "web.read"

  /// The group of the environment capability: a GraphQL group only, with no
  /// verb of `runCode` (Multitool step 5).
  private static let environmentGroup = "environment"

  /// The query of the local date on the `environment` group.
  private static let nowQuery = "{ now { date } }"

  /// The format of the `date` field of `now`: `yyyy-MM-dd`.
  private static let nowDatePattern = #"^\d{4}-\d{2}-\d{2}$"#

  /// The branch of the one commit of the temporary git repository.
  private static let repositoryBranch = "catalog-branch"

  /// The git ref `HEAD`: the branch name that `tools.git.changes` gives for
  /// a detached HEAD, and the ref of the old side of `tools.git.diff`.
  private static let headReference = "HEAD"

  /// The git range of the last commit of the temporary git repository.
  private static let lastCommitRange = "HEAD~1..HEAD"

  /// The `entityType` of a `tools.git.diff` change that holds changed
  /// lines that no entity holds.
  private static let uncoveredLinesEntityType = "lines"

  /// The task the embedder proof gives the mounted `searchTools`.
  private static let embedderTask = "read one text file from the workspace"

  /// The selection the scripted flash slot answers, in the shape
  /// `SelectionTier` decodes, so the search completes.
  private static let flashSelectionJSON = #"{"ids":["\#(readVerbPath)"]}"#

  /// The id of the skill that the skills watch test writes after the build.
  private static let lateSkillID = "late-skill"

  /// The `SKILL.md` text of ``lateSkillID``.
  private static let lateSkillMarkdown = """
    ---
    name: \(lateSkillID)
    description: A skill that came after the build.
    ---
    Do it.
    """

  /// The name of the project layer folder of the skills stack in the working
  /// directory.
  private static let skillsProjectLayerName = ".\(ToolCatalog.skillsDotfolderName)"

  /// The name of the `ask` tool of Multitool, and its noun in the registry.
  private static let askName = "ask"

  /// The surface path of the `confirm` verb of the `ask` tool.
  private static let askConfirmPath = "ask.confirm"

  /// The id of the skill whose description reads `tools.ask.enabled`.
  private static let askSkillID = "ask-check"

  /// The text that the skill ``askSkillID`` renders when `tools.ask.enabled` is true.
  private static let askOnText = "asks"

  /// The text that the skill ``askSkillID`` renders when `tools.ask.enabled` is false.
  private static let askOffText = "asks nothing"

  /// The `SKILL.md` text of ``askSkillID``: its description reads `tools.ask.enabled`.
  private static let askSkillMarkdown = """
    ---
    name: \(askSkillID)
    description: "{% if tools.ask.enabled %}\(askOnText){% else %}\(askOffText){% endif %}"
    ---
    Do it.
    """

  // MARK: Harness

  /// Makes a fresh throwaway directory and returns its URL.
  ///
  /// - Parameter label: The suffix that names the directory's role.
  /// - Returns: The created directory.
  /// - Throws: Whatever directory creation throws.
  private static func makeTemporaryDirectory(label: String) throws -> URL {
    let directory = TestRunFolder.temporary
      .appendingPathComponent("ToolCatalogTests-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  /// Makes a catalog context over a fresh working directory and a stub
  /// profile. The configuration is ``AgentConfiguration/withoutMarketplaces``,
  /// thus the skills source needs no network.
  ///
  /// - Parameters:
  ///   - additionalRoots: The session's additional roots, in order.
  ///   - loader: The loader the stub profile resolves through. The
  ///     default vends the echo containers.
  ///   - environment: The process environment the web capability reads
  ///     its API keys from. The default is empty, thus no test reads a
  ///     key of the machine that runs it.
  ///   - keepsCodeContext: `true` keeps the default `codeContext:`
  ///     section. Each registry build then leases a `CodeContext`, and
  ///     the test must release `codeContextLease` before it ends. The
  ///     default `false` turns the section off, thus a test that does
  ///     not test the code context starts none.
  ///   - hasSettingsStore: `true` gives the context the `settings` endpoint
  ///     of a settings store over its settings folders and an empty
  ///     in-memory secret store, thus the registry mounts the `settings`
  ///     tool. The default `false` gives no endpoint.
  ///   - configure: The mutation that shapes the configuration under
  ///     test. It runs after the `codeContext:` section is set. The
  ///     default keeps every other section at its default.
  /// - Returns: The context under test.
  /// - Throws: Whatever the directory creation or the profile resolve
  ///   throws.
  private static func makeContext(
    additionalRoots: [URL] = [],
    loader: StubModelLoader = StubModelLoader(),
    environment: [String: String] = [:],
    keepsCodeContext: Bool = false,
    hasSettingsStore: Bool = false,
    folderWatcher: FolderWatcher? = nil,
    userPresence: UserPresence = .interactive,
    configure: (inout AgentConfiguration) -> Void = { _ in }
  ) async throws -> CatalogContext {
    var configuration = AgentConfiguration.withoutMarketplaces
    if !keepsCodeContext {
      configuration.tools.codeContext = .disabled
    }
    configure(&configuration)
    let settingsFolders = try SettingsFoldersFixture.make(
      label: "ToolCatalogTests", environment: environment)
    return CatalogContext(
      workingDirectory: try makeTemporaryDirectory(label: "work"),
      additionalRoots: additionalRoots,
      configuration: configuration,
      profile: try await makeStubProfile(
        cacheDirectory: try makeTemporaryDirectory(label: "cache"),
        loader: loader),
      settingsFolders: settingsFolders, mode: .open,
      environment: environment,
      userPresence: userPresence,
      settingsEndpoint: hasSettingsStore
        ? try SettingsGraph(
          store: SettingsStore(settingsFolders: settingsFolders, secretStore: InMemorySecretStore())
        )
        : nil,
      folderWatcher: folderWatcher,
      agentConflictVersions: InertConflictVersionSource(), personNoticeSink: DroppingPersonNoticeSink())
  }

  /// Invokes `tools.files.read` on `path` and decodes the wire result
  /// through the shared ``FilesVerbSupport`` helper.
  ///
  /// - Parameters:
  ///   - registry: The built registry whose read verb to invoke.
  ///   - path: The path argument to read.
  /// - Returns: The decoded wire result.
  /// - Throws: Whatever the invocation or the decode throws.
  private static func invokeRead(
    in registry: MultiTool.Registry, path: String
  ) async throws -> FilesVerbSupport.ReadVerbResult {
    try await FilesVerbSupport.invokeRead(
      try #require(registry.tools[readVerbPath]), path: path)
  }

  // MARK: The session tools

  /// The mount gives the three doors, then the direct tool of each noun of the registry that has
  /// a tool operation, then the `agents` tool of the host. The doors are the always-on names.
  @Test func aDefaultContextMountsTheDoorsTheDirectToolsAndTheAgentsTool() async throws {
    let context = try await Self.makeContext(keepsCodeContext: true)

    let surface = try await ToolCatalog.sessionSurface(context: context)
    let runCode = try #require(surface.tools.compactMap { $0 as? MultiTool }.first)

    #expect(surface.tools.map(\.name) == MountOrder.withCodeToolNames)
    #expect(Array(surface.tools.map(\.name).prefix(3)).sorted() == ToolCatalog.mountDoorNames.sorted())
    // The doors and the direct tools are the names of the affordances of the registry.
    let affordances = Set(runCode.currentRegistry.affordances)
    #expect(affordances == Set(MountOrder.withCodeToolNames))
    #expect(ToolCatalog.alwaysOnToolNames == ToolCatalog.mountDoorNames)
    await surface.shutdown()
  }

  /// The model sees `agents` as a direct tool, and also as the verbs of `runCode` over the same
  /// instance (user rule: each root-level tool is callable in `runCode`; Multitool ^xby99rh): the
  /// registry holds it as a direct-only tool, and the catalog has its `tools.agents` verbs.
  @Test func theAgentsToolIsADirectToolAndAVerbOfRunCode() async throws {
    let context = try await Self.makeContext()

    let surface = try await ToolCatalog.sessionSurface(context: context)
    let runCode = try #require(surface.tools.compactMap { $0 as? MultiTool }.first)
    let registry = runCode.currentRegistry

    #expect(surface.tools.map(\.name).contains(ToolCatalog.agentsToolName))
    #expect(registry.directOnlyTools.map(\.name) == [ToolCatalog.agentsToolName])
    #expect(!registry.directTools.map(\.name).contains(ToolCatalog.agentsToolName))
    #expect(registry.surface.entries.contains { $0.path == "agents.start" })
    await surface.shutdown()
  }

  /// A session whose registry no longer offers the `agents` tool gets the corrective error of
  /// Multitool for a call, with no fallback to the tool that was mounted.
  @Test func aSessionThatDropsTheAgentsToolFailsTheCall() async throws {
    let context = try await Self.makeContext()
    let surface = try await ToolCatalog.sessionSurface(context: context)
    let runCode = try #require(surface.tools.compactMap { $0 as? MultiTool }.first)
    let staging = try #require(surface.registryStaging)
    let current = runCode.currentRegistry
    let without = MultiTool.Registry(
      surface: current.surface, tools: current.tools, isDirectMode: current.isDirectMode,
      graphQLGroups: current.graphQLGroups, innerCallCheck: current.innerCallCheck,
      directTools: current.directTools, directOnlyTools: [])
    let mounted = try #require(
      surface.tools.first { $0.name == ToolCatalog.agentsToolName } as? any OperationDescribing)

    staging.stage(without)
    await runCode.submissionWillBegin()

    let error = await #expect(throws: (any Error).self) {
      _ = try await mounted.perform(try GeneratedContent(json: #"{"op":"list agents"}"#))
    }
    #expect("\(String(describing: error))".contains("no longer offers"), "\(String(describing: error))")
    #expect(mounted.operationDescriptors.isEmpty)
    await surface.shutdown()
  }

  /// A headless session, where no user answers, mounts the model tool
  /// `graphql` too (card ^z8700f2).
  @Test func aHeadlessContextMountsTheGraphQLTool() async throws {
    let context = try await Self.makeContext(userPresence: .headless)

    let surface = try await ToolCatalog.sessionSurface(context: context)

    #expect(surface.tools.map(\.name).contains(ToolCatalog.graphQLToolName))
    await surface.shutdown()
  }

  // MARK: The ask tool

  /// A session with a person has the top-level `ask` tool (card ^s5ars3s).
  @Test func aSessionWithAPersonHasTheAskTool() async throws {
    let context = try await Self.makeContext(userPresence: .interactive)

    let surface = try await ToolCatalog.sessionSurface(context: context)

    #expect(surface.tools.map(\.name).contains(Self.askName))
    await surface.shutdown()
  }

  /// A headless session, where no person answers, has no `ask` tool
  /// (card ^s5ars3s).
  @Test func aHeadlessSessionHasNoAskTool() async throws {
    let context = try await Self.makeContext(userPresence: .headless)

    let surface = try await ToolCatalog.sessionSurface(context: context)

    #expect(!surface.tools.map(\.name).contains(Self.askName))
    await surface.shutdown()
  }

  /// The registry of a session with a person has the `ask` verbs, so a
  /// snippet calls `tools.ask.confirm` (card ^s5ars3s).
  @Test func theRegistryOfASessionWithAPersonHasTheAskVerbs() async throws {
    let context = try await Self.makeContext(userPresence: .interactive)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    let paths = registry.surface.entries.filter { $0.group == Self.askName }.map(\.path)
    #expect(paths.contains(Self.askConfirmPath))
  }

  /// The registry of a headless session has no `ask` noun (card ^s5ars3s).
  @Test func theRegistryOfAHeadlessSessionHasNoAskNoun() async throws {
    let context = try await Self.makeContext(userPresence: .headless)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.surface.entries.contains { $0.group == Self.askName })
  }

  /// A skill of a session with a person renders `tools.ask.enabled` as
  /// true, and a skill of a headless session renders it as false
  /// (card ^s5ars3s).
  @Test(arguments: zip([UserPresence.interactive, .headless], [askOnText, askOffText]))
  func aSkillTemplateSeesTheAskGroupOfTheSession(
    userPresence: UserPresence, expectedDescription: String
  ) async throws {
    let context = try await Self.makeContext(userPresence: userPresence)
    try writeSkillFixture(
      id: Self.askSkillID, markdown: Self.askSkillMarkdown,
      under: context.workingDirectory.appendingPathComponent(
        Self.skillsProjectLayerName, isDirectory: true))

    let skills = await ToolCatalog.makeSkillsSource(context: context).registry.metadata()

    let skill = try #require(skills.first { $0.id == Self.askSkillID })
    #expect(skill.description == expectedDescription)
  }

  /// The template values of an agent run of a headless session turn the
  /// `ask` group off (card ^s5ars3s).
  @Test func theRunTemplateValuesOfAHeadlessSessionTurnTheAskGroupOff() throws {
    let closure = ToolCatalog.runTemplateContext(
      AgentConfiguration.withoutMarketplaces.tools, mode: .open, userPresence: .headless)

    let values = closure(try SessionAgentToolsTests.definition(keys: []), [])

    #expect(ToolModeTests.isEnabled(Self.askName, in: values) == false)
  }

  /// The direct mode of the registry of a session mounts `runCode` and
  /// `graphql`, and no `searchTools` (card ^z8700f2).
  @Test func theDirectModeMountsRunCodeAndGraphQL() async throws {
    let context = try await Self.makeContext()
    let built = try await ToolCatalog.makeRegistry(context: context)

    let tools = try built.registry.directMode().makeSessionTools(
      selection: ToolCatalog.makeSearchSelection(profile: context.profile),
      embedder: ProfileEmbedding(embedder: context.profile.embedding))

    // The doors come first; the mount then adds the direct tool of each noun (`ask` here).
    #expect(
      tools.map(\.name).prefix(2) == [NoOpToolCall.runCodeToolName, ToolCatalog.graphQLToolName])
    #expect(!tools.map(\.name).contains("searchTools"))
  }

  /// The config cannot turn the skills tool off: a session with the
  /// `tools.skills: false` of a file mounts the `skills` tool. The test empties
  /// the marketplace list only to keep the unit test off the network.
  @Test func aConfigThatTurnsTheSkillsToolOffStillMountsTheSkillsTool() async throws {
    let loaded = try ConfigurationLoaderTests.Fixture().loadProjectConfig(
      "tools:\n  skills: false\n")
    let context = try await Self.makeContext { configuration in
      configuration.tools = loaded.configuration.tools
      configuration.tools.marketplaces = []
    }

    let surface = try await ToolCatalog.sessionSurface(context: context)

    #expect(loaded.warnings == [.cannotDisable(section: ToolsConfiguration.skillsKey)])
    #expect(surface.tools.map(\.name) == MountOrder.withCodeToolNames)
    await surface.shutdown()
  }

  // MARK: The profile embedder

  /// The mount ranks with the profile's embedding handle: the first
  /// `searchTools` call embeds the embedded text of every catalog entry
  /// (`renderEmbeddedText(from:)`) in one batch. With no embedder on the
  /// mount, the profile's embedder receives nothing and the search is
  /// keyword-only.
  ///
  /// The catalog batch is the only batch. The mount also gives a
  /// librarian, thus the searcher runs in `.auto` mode with a selection
  /// tier, and `MetadataSearcher.search(query:limit:snippet:)` sends the query
  /// to that tier. Only the retrieval tier embeds a query, and this
  /// mount does not reach it.
  ///
  /// The `codeContext:` section is off. The code context is a different
  /// consumer of the same embedder: each `CodeContext` embeds one probe
  /// text to learn the vector length, and its index pass runs in the
  /// background. With the section on, those batches would come in at
  /// no known time, between the batches of `searchTools`.
  @Test func theSessionSurfaceHandsTheProfileEmbedderToSearchTools() async throws {
    let embedder = RecordingEmbeddingContainer(wrapping: StubEmbeddingContainer())
    let context = try await Self.makeEmbeddingContext(embedder: embedder)
    let surface = try await ToolCatalog.sessionSurface(context: context)
    let catalogTexts = try Self.catalogTexts(of: surface)
    try await Self.searchOnce(on: surface)
    let batches = await embedder.waitForBatches(1)

    #expect(batches == [catalogTexts])
    await surface.shutdown()
  }

  /// Two sessions of two profiles embed the catalog two times. The two
  /// profiles resolve one recording container, but each profile has its
  /// own embedding handle. Thus the identity of the embedder is the handle
  /// of the profile, and not the container under it: a vector of one
  /// profile does not go to a session of the other profile.
  @Test func twoSessionsOfTwoProfilesEmbedTheCatalogTwoTimes() async throws {
    let embedder = RecordingEmbeddingContainer(wrapping: StubEmbeddingContainer())
    let firstContext = try await Self.makeEmbeddingContext(embedder: embedder)
    let secondContext = try await Self.makeEmbeddingContext(embedder: embedder)
    let first = try await ToolCatalog.sessionSurface(context: firstContext)
    let second = try await ToolCatalog.sessionSurface(context: secondContext)
    let catalogTexts = try Self.catalogTexts(of: first)
    try await Self.searchOnce(on: first)
    try await Self.searchOnce(on: second)
    let batches = await embedder.waitForBatches(2)

    #expect(batches == [catalogTexts, catalogTexts])
    await first.shutdown()
    await second.shutdown()
  }

  /// A context whose profile resolves `embedder` for its embedding slot,
  /// and whose flash slot answers each `searchTools` selection with
  /// ``flashSelectionJSON``. The `codeContext:` section is off, thus no
  /// code context embeds through the same container.
  ///
  /// - Parameter embedder: The container the embedding slot of the
  ///   profile resolves.
  /// - Returns: The context under test.
  /// - Throws: Whatever ``makeContext(additionalRoots:loader:environment:keepsCodeContext:hasSettingsStore:configure:)``
  ///   throws.
  private static func makeEmbeddingContext(
    embedder: RecordingEmbeddingContainer
  ) async throws -> CatalogContext {
    var loader = makeScriptedModelLoader(script: [.textDelta(flashSelectionJSON), .endPass])
    loader.makeEmbeddingContainer = { _ in embedder }
    return try await makeContext(loader: loader)
  }

  /// The embedded text of each catalog entry of the registry that the
  /// `runCode` of `surface` reads, in catalog order: the one batch that a
  /// catalog embed sends to the embedder. The registry of a session has the
  /// catalog nouns of the session too (``CatalogMounts``), for example the
  /// verbs of `skills`.
  ///
  /// - Parameter surface: The surface whose catalog to read.
  /// - Returns: The texts of the catalog batch.
  /// - Throws: A failed `#require` for a surface with no `runCode`.
  private static func catalogTexts(of surface: SessionSurface) throws -> [String] {
    try #require(surface.tools.lazy.compactMap { $0 as? MultiTool }.first)
      .currentRegistry.surface.entries
      .map { entry in entry.renderEmbeddedText(from: entry.block) }
  }

  /// Calls the `searchTools` tool of `surface` one time with
  /// ``embedderTask``. The first search of a catalog embeds the catalog.
  ///
  /// - Parameter surface: The session surface to search on.
  /// - Throws: Whatever the search throws, or a missing `searchTools`
  ///   tool.
  private static func searchOnce(on surface: SessionSurface) async throws {
    let searchTools = try #require(surface.tools.compactMap { $0 as? SearchToolsTool }.first)
    _ = try await searchTools.call(arguments: SearchToolsArguments(task: embedderTask))
  }

  // MARK: The built surface

  @Test func aDefaultRegistrySurfacesTheFilesAndShellNouns() async throws {
    let context = try await Self.makeContext(keepsCodeContext: true)

    let built = try await ToolCatalog.makeRegistry(context: context)

    let paths = built.registry.surface.entries.map(\.path)
    #expect(paths.contains(Self.readVerbPath))
    #expect(paths.contains(Self.executeVerbPath))
    let lease = try #require(built.codeContextLease)
    await lease.release()
  }

  @Test func aDisabledShellSectionYieldsNoShellNamespace() async throws {
    let context = try await Self.makeContext { configuration in
      configuration.tools.shell = .disabled
    }

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.surface.entries.contains { $0.group == Self.shellNoun })
    #expect(registry.surface.entries.contains { $0.path == Self.readVerbPath })
  }

  @Test func aDisabledFilesSectionYieldsNoFilesNamespace() async throws {
    let context = try await Self.makeContext { configuration in
      configuration.tools.files = .disabled
    }

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.surface.entries.contains { $0.group == Self.filesNoun })
    #expect(registry.surface.entries.contains { $0.path == Self.executeVerbPath })
  }

  // MARK: Root-set confinement

  @Test func theReadVerbRefusesAPathOutsideTheRootSet() async throws {
    let context = try await Self.makeContext()
    let outside = try Self.makeTemporaryDirectory(label: "outside")
      .appendingPathComponent("secret.txt")
    try "outside the roots".write(to: outside, atomically: true, encoding: .utf8)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let result = try await Self.invokeRead(in: registry, path: outside.path)

    #expect(result.correction != nil)
    #expect(result.lines.isEmpty)
  }

  @Test func theReadVerbAcceptsAPathInAnAdditionalRoot() async throws {
    let additionalRoot = try Self.makeTemporaryDirectory(label: "additional")
    let insideFile = additionalRoot.appendingPathComponent("inside.txt")
    try "inside the additional root".write(to: insideFile, atomically: true, encoding: .utf8)
    let context = try await Self.makeContext(additionalRoots: [additionalRoot])

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let result = try await Self.invokeRead(in: registry, path: insideFile.path)

    #expect(result.correction == nil)
    #expect(!result.lines.isEmpty)
  }

  // MARK: The code context group

  /// The code context tool mounts inside Multitool, and not as a direct
  /// session tool. Multitool gives each operation of the model view of the
  /// one `code` tool its own verb under the noun `code`. An operation that is
  /// in GraphQL only (Extras step 4) gets no verb.
  @Test func aDefaultRegistryMountsTheCodeContextGroup() async throws {
    let context = try await Self.makeContext(keepsCodeContext: true)

    let built = try await ToolCatalog.makeRegistry(context: context)

    let lease = try #require(built.codeContextLease)
    let group = try #require(
      built.registry.graphQLGroups.first { $0.name == ToolCatalog.codeContextGroupName })
    let graph = try #require(group.endpoint(nil) as? CodeContextGraph)
    let prefix = "\(ToolCatalog.codeContextGroupName)."
    let verbs = built.registry.surface.entries.map(\.path).filter { $0.hasPrefix(prefix) }
    let modelNames = try CodeContextTools.make(context: lease.context, graph: graph)
      .compactMap { $0 as? any OperationDescribing }
      .flatMap { tool in
        ModelOperationName.of(descriptors: tool.modelOperationDescriptors, inTool: tool.name)
      }
    #expect(!modelNames.isEmpty)
    #expect(Set(verbs) == Set(modelNames.map { prefix + $0.snippet }))
    await lease.release()
  }

  /// The catalog does not wait for the index. `CodeContext.start()` does
  /// one full index pass with an embedding of each chunk, and for a large
  /// repository that pass is longer than a client waits for `session/new`
  /// (the SWE-bench run of 2026-09-18). Here the embedder never answers
  /// until the task is cancelled, and the workspace holds a source file,
  /// so a catalog that waits for `start()` never returns. The release of
  /// the lease must return too: the last release cancels the start task
  /// before it stops the context.
  ///
  /// The embedder never answers, so a catalog that waits for the index
  /// does not return. A catalog that returns mounts the code
  /// context group, and the first index pass ends only after the release
  /// of the lease stopped the context.
  @Test
  func theCatalogDoesNotWaitForTheCodeContextIndex() async throws {
    var loader = StubModelLoader()
    loader.makeEmbeddingContainer = { _ in NeverAnsweringEmbeddingContainer() }
    let context = try await Self.makeContext(loader: loader, keepsCodeContext: true)
    try "func answer() -> Int { 42 }\n".write(
      to: context.workingDirectory.appendingPathComponent("Answer.swift"),
      atomically: true, encoding: .utf8)

    let built = try await ToolCatalog.makeRegistry(context: context)

    let prefix = "\(ToolCatalog.codeContextGroupName)."
    #expect(built.registry.surface.entries.contains { $0.path.hasPrefix(prefix) })
    let lease = try #require(built.codeContextLease)
    await lease.release()
    await lease.context.waitForFirstIndexPass()
  }

  /// With `semanticSearch` off, the index never calls the profile's
  /// embedder.
  @Test func semanticSearchOffCallsNoEmbedder() async throws {
    let embedder = RecordingEmbeddingContainer(wrapping: StubEmbeddingContainer())
    var loader = StubModelLoader()
    loader.makeEmbeddingContainer = { _ in embedder }
    let context = try await Self.makeContext(loader: loader) { configuration in
      configuration.tools.codeContext = .enabled(
        CodeContextToolOptions(semanticSearch: false))
    }
    try "func answer() -> Int { 42 }\n".write(
      to: context.workingDirectory.appendingPathComponent("Answer.swift"),
      atomically: true, encoding: .utf8)

    let built = try await ToolCatalog.makeRegistry(context: context)
    // The first index pass reads the one file of the workspace. With
    // the profile's embedder it would call the embedder in that pass.
    let lease = try #require(built.codeContextLease)
    await lease.context.waitForFirstIndexPass()
    await lease.release()

    #expect(embedder.batches.isEmpty)
  }

  /// The `code` tool and the group `code` are one noun of the registry (CodeContext step 5): the
  /// verbs of the tool are `tools.code.<verb>`, and the group gives the `codeContext` endpoint
  /// that the host made for the session, which the tunnel reads too.
  @Test func theCodeToolAndItsGroupAreOneNounOverTheOneEndpoint() async throws {
    let context = try await Self.makeContext(keepsCodeContext: true)

    let built = try await ToolCatalog.makeRegistry(context: context)

    let lease = try #require(built.codeContextLease)
    let group = try #require(built.registry.graphQLGroups.first { $0.name == CodeTool.name })
    let verbs = built.registry.surface.entries.filter { $0.group == CodeTool.name }
    #expect(group.endpoint(nil) is CodeContextGraph)
    #expect(!verbs.isEmpty)
    await lease.release()
  }

  @Test func aDisabledCodeContextSectionMountsNoCodeContextGroup() async throws {
    let context = try await Self.makeContext { configuration in
      configuration.tools.codeContext = .disabled
    }

    let built = try await ToolCatalog.makeRegistry(context: context)

    let prefix = "\(ToolCatalog.codeContextGroupName)."
    #expect(!built.registry.surface.entries.contains { $0.path.hasPrefix(prefix) })
    #expect(built.codeContextLease == nil)
  }

  // MARK: The web group

  /// With no configuration and an empty environment, the surface has the
  /// two web verbs, `web.search` and `web.read`. The capability sends no
  /// request when it mounts.
  @Test func aDefaultRegistryMountsTheWebVerbs() async throws {
    let context = try await Self.makeContext(environment: [:], keepsCodeContext: true)

    let built = try await ToolCatalog.makeRegistry(context: context)

    let paths = built.registry.surface.entries.map(\.path)
    #expect(paths.contains(Self.webSearchPath))
    #expect(paths.contains(Self.webReadPath))
    let lease = try #require(built.codeContextLease)
    await lease.release()
  }

  /// `tools.web.enabled: false` mounts no web verb.
  @Test func aWebSectionThatIsNotEnabledMountsNoWebVerb() async throws {
    let context = try await Self.makeContext(environment: [:]) { configuration in
      configuration.tools.web = .enabled(WebToolOptions(enabled: false))
    }

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.surface.entries.contains { $0.group == Self.webNoun })
    #expect(registry.surface.entries.contains { $0.path == Self.readVerbPath })
  }

  // MARK: The git group

  /// With the default configuration, the registry has the `git` group. The
  /// git capability is a GraphQL group only, and it reads no repository
  /// when it mounts.
  @Test func aDefaultRegistryHasTheGitGroup() async throws {
    let context = try await Self.makeContext()

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(registry.graphQLGroups.contains { $0.name == GitVerbSupport.groupName })
  }

  /// With the folder watcher of the host in the context, the `git` group has a
  /// change feed: `cursor` gives a cursor, and no `NO_CHANGE_FEED`.
  @Test func theGitGroupHasAChangeFeedWithTheFolderWatcherOfTheHost() async throws {
    let context = try await Self.makeContext(folderWatcher: HostFolderWatcher.shared)
    try await GitVerbSupport.makeRepository(in: context.workingDirectory, branch: Self.repositoryBranch)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let reply = try await GitVerbSupport.cursor(in: registry)

    #expect(reply.codes.isEmpty, "\(reply.text)")
  }

  /// In a git repository, `status` of the `git` group reads the session
  /// working directory and gives the current branch.
  @Test func theGitStatusGivesTheCurrentBranch() async throws {
    let context = try await Self.makeContext()
    try await GitVerbSupport.makeRepository(in: context.workingDirectory, branch: Self.repositoryBranch)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let reply = try await GitVerbSupport.status(in: registry)

    #expect(reply.codes.isEmpty, "\(reply.text)")
    let branch = (reply.data?["status"] as? [String: Any])?["branch"] as? [String: Any]
    #expect(branch?["name"] as? String == Self.repositoryBranch, "\(reply.text)")
  }

  /// On a detached HEAD, `changes` of the `git` group with no `branch` reads
  /// HEAD: it gives no error, and the result names the branch `HEAD`.
  @Test func theGitChangesReadADetachedHeadWithNoBranch() async throws {
    let context = try await Self.makeContext()
    try await GitVerbSupport.makeDetachedRepository(
      in: context.workingDirectory, branch: Self.repositoryBranch)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let reply = try await GitVerbSupport.changes(in: registry, range: nil)

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(GitVerbSupport.branch(ofChanges: reply) == Self.headReference)
  }

  /// On a detached HEAD, `changes` of the `git` group with the range of the
  /// last commit lists the file of that commit, and only that file.
  @Test func theGitChangesReadARangeOnADetachedHead() async throws {
    let context = try await Self.makeContext()
    try await GitVerbSupport.makeDetachedRepository(
      in: context.workingDirectory, branch: Self.repositoryBranch)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let reply = try await GitVerbSupport.changes(in: registry, range: Self.lastCommitRange)

    #expect(reply.codes.isEmpty, "\(reply.text)")
    #expect(GitVerbSupport.files(ofChanges: reply) == [GitVerbSupport.sourceFileName])
  }

  /// `diff` of the `git` group, of a tracked source file at HEAD against the
  /// work tree, reports a comment line added at the end of the file, as
  /// changed lines that no entity holds.
  @Test func theGitDiffReportsACommentLineAddedAtTheEndOfAFile() async throws {
    let context = try await Self.makeContext()
    try await GitVerbSupport.makeDetachedRepository(
      in: context.workingDirectory, branch: Self.repositoryBranch)
    try GitVerbSupport.appendCommentLine(in: context.workingDirectory)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let reply = try await GitVerbSupport.diff(
      in: registry,
      left: "\(GitVerbSupport.sourceFileName)@\(Self.headReference)",
      right: GitVerbSupport.sourceFileName)

    #expect(reply.codes.isEmpty, "\(reply.text)")
    let expected = GitVerbSupport.DiffChange(
      entityType: Self.uncoveredLinesEntityType, filePath: GitVerbSupport.sourceFileName)
    #expect(GitVerbSupport.changes(ofDiff: reply)?.contains(expected) == true, "\(reply.text)")
  }

  // MARK: The environment group

  /// With the default configuration, the registry has the `environment`
  /// group. The capability reads nothing from the process when it mounts.
  @Test func aDefaultRegistryHasTheEnvironmentGroup() async throws {
    let context = try await Self.makeContext()

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(registry.graphQLGroups.contains { $0.name == Self.environmentGroup })
  }

  /// `tools.environment: false` and `tools.environment.enabled: false`
  /// each mount no `environment` group, and the other capabilities stay.
  @Test(arguments: [
    ToolSection<EnvironmentToolOptions>.disabled,
    .enabled(EnvironmentToolOptions(enabled: false)),
  ])
  func anEnvironmentSectionThatIsOffMountsNoEnvironmentGroup(
    section: ToolSection<EnvironmentToolOptions>
  ) async throws {
    let context = try await Self.makeContext { configuration in
      configuration.tools.environment = section
    }

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.graphQLGroups.contains { $0.name == Self.environmentGroup })
    #expect(registry.surface.entries.contains { $0.path == Self.readVerbPath })
  }

  /// `now` of the `environment` group, with no time zone, gives the local
  /// date and no error.
  @Test func theEnvironmentNowGivesTheDate() async throws {
    let context = try await Self.makeContext()
    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let group = try #require(registry.graphQLGroups.first { $0.name == Self.environmentGroup })

    let reply = try GraphQLReply(
      try await group.endpoint(nil).execute(
        query: Self.nowQuery, variables: [:], operationName: nil, viewer: nil))

    #expect(reply.codes.isEmpty, "\(reply.text)")
    let date = (reply.data?["now"] as? [String: Any])?["date"] as? String ?? ""
    #expect(date.range(of: Self.nowDatePattern, options: .regularExpression) != nil, "\(reply.text)")
  }

  // MARK: The settings mount

  /// A context with a settings store mounts the group `settings` and no verb: the one operation
  /// of the `settings` mount is GraphQL only (card ^hz0xypm), so a model reaches the settings
  /// with the `graphql` tool.
  @Test func aContextWithASettingsStoreMountsTheSettingsGroupAndNoVerb() async throws {
    let context = try await Self.makeContext(hasSettingsStore: true)

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.surface.entries.contains { $0.group == SettingsGraph.endpointName })
    #expect(registry.graphQLGroups.contains { $0.name == SettingsGraph.endpointName })
  }

  /// A context with no settings store mounts no `settings` noun.
  @Test func aContextWithNoSettingsStoreMountsNoSettingsNoun() async throws {
    let context = try await Self.makeContext()

    let registry = try await ToolCatalog.makeRegistry(context: context).registry

    #expect(!registry.graphQLGroups.contains { $0.name == SettingsGraph.endpointName })
  }

  /// The `settings` mount is no top-level tool: the top-level tools of
  /// the session do not change.
  @Test func theSettingsMountIsNotATopLevelTool() async throws {
    let context = try await Self.makeContext(hasSettingsStore: true)

    let surface = try await ToolCatalog.sessionSurface(context: context)

    let names = surface.tools.map(\.name)
    #expect(names == MountOrder.defaultToolNames)
    #expect(!names.contains(SettingsGraph.endpointName))
    await surface.shutdown()
  }

  // MARK: The kanban mount

  /// A kanban mount of a session puts no verb into the registry: each kanban
  /// operation is GraphQL only (Kanban 54dd0cf5, an empty model view), so the
  /// model reaches the board through the `kanban` group of `graphql`. The tool
  /// is not a top-level tool, and its endpoint is still on the surface, so the
  /// tunnel reaches it.
  @Test func aKanbanMountHasNoRegistryVerbAndKeepsItsEndpoint() async throws {
    let base = try await Self.makeContext()
    let graph = try await HostKanban.shared.session(
      workingDirectory: base.workingDirectory, actor: "ToolCatalogTests kanban")
    let context = CatalogContext(
      workingDirectory: base.workingDirectory, configuration: base.configuration,
      profile: base.profile, settingsFolders: base.settingsFolders, mode: .open,
      sessionOperationTools: [
        SessionOperationMount(
          noun: KanbanOperationTool.noun, tool: try KanbanOperationTool(graph: graph))
      ],
      agentConflictVersions: InertConflictVersionSource(), personNoticeSink: DroppingPersonNoticeSink())

    let registry = try await ToolCatalog.makeRegistry(context: context).registry
    let surface = try await ToolCatalog.sessionSurface(context: context)

    let paths = registry.surface.entries.filter { $0.group == KanbanOperationTool.noun }.map(\.path)
    #expect(paths.isEmpty)
    #expect(surface.tools.map(\.name) == MountOrder.defaultToolNames)
    #expect(surface.graphQLEndpoints.contains { $0.name == KanbanOperationTool.noun })
    await surface.shutdown()
  }

  /// The `marketplaces` mount of a session is a group only (Marketplaces step 5): the registry
  /// has no `marketplaces` verb, so `runCode` and `searchTools` reach none, and the model uses the
  /// `marketplaces` group of `graphql`.
  @Test func aMarketplacesMountHasNoRegistryVerb() async throws {
    let context = try await Self.makeContext()
    let graph = try MarketplacesGraph(
      defaultSources: [], cacheDirectory: try Self.makeTemporaryDirectory(label: "marketplaces"),
      environment: [:], stack: DotfolderStack(layers: []), watchService: HostDotfolderWatch.shared)

    let registry = try await ToolCatalog.makeRegistry(
      context: context, catalog: CatalogMounts(groups: [graph.catalogGroup])
    ).registry

    #expect(!registry.surface.entries.contains { $0.group == MarketplacesGraph.endpointName })
  }

  /// The operations that a model sees in the `skills` tool of an open session: the model view
  /// of Skills f78b46e. The other twelve operations are GraphQL only. A `runCode` snippet reaches
  /// the same view (`tools.skills.*`) by the one-mount rule.
  private static let skillsModelOperations: Set<String> = [
    "use skill", "run script", "search skills", "list resource", "read resource",
  ]

  /// The `skills` tool of a session gives a model only the operations of its model view: an
  /// operation that is GraphQL only (an add, an update, a trash) is not an operation of the tool
  /// or of `runCode`.
  @Test func theSkillsToolHasOnlyTheModelOperations() async throws {
    let context = try await Self.makeContext()

    let surface = try await ToolCatalog.sessionSurface(context: context)
    await surface.shutdown()

    let skills = try #require(
      surface.tools.compactMap { ToolLayers.innermost(SkillsCatalogTool.self, in: $0) }.first)
    #expect(Set(skills.modelOperationDescriptors.map(\.opString)) == Self.skillsModelOperations)
  }

  // MARK: The files capability

  /// The `files` capability of a session watches the session folder with the one folder watcher
  /// of the host (``CatalogContext/folderWatcher``), so the process has one FSEvents stream: a
  /// read of the `cursor` of the `files` endpoint starts the watch on the events of that
  /// watcher.
  @Test func theFilesCapabilityWatchesWithTheFolderWatcherOfTheHost() async throws {
    let events = GivenFolderEvents()
    let context = try await Self.makeContext(
      folderWatcher: FolderWatcher(events: events, clock: GivenClock()))
    let built = try await ToolCatalog.makeRegistry(context: context)
    let files = try #require(built.registry.graphQLGroups.first { $0.name == "files" }).endpoint(nil)

    _ = try await files.execute(query: "{ cursor }", variables: [:], operationName: nil, viewer: nil)

    let folder = context.workingDirectory.lastPathComponent
    #expect(events.startedPaths.joined().contains { $0.hasSuffix(folder) }, "\(events.startedPaths)")
  }

  /// The `files` capability of a context with no folder watcher starts no watch: the host
  /// watcher of the process does not watch the session folder after a read of the `cursor` of
  /// the `files` endpoint (Multitool 10b7427c takes `nil`: no watch).
  @Test func theFilesCapabilityOfAContextWithNoWatcherStartsNoWatch() async throws {
    let context = try await Self.makeContext()
    let built = try await ToolCatalog.makeRegistry(context: context)
    let files = try #require(built.registry.graphQLGroups.first { $0.name == "files" }).endpoint(nil)

    _ = try await files.execute(query: "{ cursor }", variables: [:], operationName: nil, viewer: nil)

    let folder = context.workingDirectory.lastPathComponent
    #expect(!HostFolderWatcher.shared.states.keys.contains { $0.path.hasSuffix(folder) })
  }

  // MARK: The skills registry

  /// The skills source of a session watches its layers: a `SKILL.md` that
  /// is written in the project layer after the build reaches
  /// `commandUpdates` as a new slash command. The context gives the one
  /// folder watcher of the process; a registry with no watcher publishes no
  /// command set for the write, thus the wait does not end.
  @Test
  func theSkillsSourcePublishesTheCommandOfANewSkill() async throws {
    let context = try await Self.makeContext(folderWatcher: HostFolderWatcher.shared)
    let registry = await ToolCatalog.makeSkillsSource(context: context).registry
    // The subscription comes before the write, so no command set of the
    // write is lost.
    let updates = try #require(registry.commandUpdates)

    try writeSkillFixture(
      id: Self.lateSkillID, markdown: Self.lateSkillMarkdown,
      under: context.workingDirectory.appendingPathComponent(
        Self.skillsProjectLayerName, isDirectory: true))
    var commandSets = updates.makeAsyncIterator()
    var names: [String] = []
    while !names.contains(Self.lateSkillID),
      let next = await commandSets.nextWithDeadline("the next element of commandSets")
    {
      names = next.map(\.name)
    }

    #expect(names.contains(Self.lateSkillID))
  }

  // MARK: The composed schema of the sessions

  /// Two sessions of one agent have groups with the same schema texts, so Multitool composes
  /// their GraphQL schema one time and gives both the same schema object. The GraphQL library
  /// never frees a schema that it builds from SDL, so a group of a session that differs in its
  /// schema text by folder, profile or settings would keep one more schema in memory for each
  /// session (card ^68jh0c1). The two contexts differ in their folders, as two sessions do.
  @Test func twoSessionsComposeOneSchema() async throws {
    let first = try await ToolCatalog.makeRegistry(context: try await Self.makeContext())
    let second = try await ToolCatalog.makeRegistry(context: try await Self.makeContext())

    let firstSchema = try ComposedGraphQLSchema(groups: first.registry.graphQLGroups).schema
    let secondSchema = try ComposedGraphQLSchema(groups: second.registry.graphQLGroups).schema

    #expect(firstSchema === secondSchema)
  }

  /// The groups of the second session have the same SDL, group by group, as the groups of the
  /// first one: the schema of each family (models, settings, agents, schedules, elicitations,
  /// rules, skills, marketplaces and the multitool groups) does not change with the session. The
  /// counts of the builds are in `OwnSchemaBuildTests`: this test opens no agent, so a count here
  /// would race with the agents that other tests start. The package schemas have no public count.
  /// A hand measure of the live `GraphQLObjectType` count in one process (5 more sessions of one
  /// agent, then a second agent with 3 more sessions) gave no growth with Agents bfb4fec4. With
  /// Agents d48168de it grew by 20 types for each session and by 3 schemas for each new agent.
  @Test func theGroupsOfTwoSessionsHaveTheSameSDL() async throws {
    let first = try await ToolCatalog.makeRegistry(context: try await Self.makeContext())
    let second = try await ToolCatalog.makeRegistry(context: try await Self.makeContext())

    #expect(first.registry.graphQLGroups.map(\.sdl) == second.registry.graphQLGroups.map(\.sdl))
  }

  /// Many sessions compose one schema, not one schema for each session. The count of the builds
  /// of the schemas of the agent itself is in `OwnSchemaBuildTests`: this test opens no agent, so
  /// a count here would race with the agents that other tests start.
  @Test func manySessionsComposeOneSchema() async throws {
    let first = try await ToolCatalog.makeRegistry(context: try await Self.makeContext())
    let firstSchema = try ComposedGraphQLSchema(groups: first.registry.graphQLGroups).schema

    var schemas: [GraphQLSchema] = []
    for _ in 0..<Self.sessionCount {
      let session = try await ToolCatalog.makeRegistry(context: try await Self.makeContext())
      schemas.append(try ComposedGraphQLSchema(groups: session.registry.graphQLGroups).schema)
    }

    #expect(schemas.allSatisfy { $0 === firstSchema })
  }

  /// The number of sessions that ``manySessionsComposeOneSchema()`` opens after the first one.
  private static let sessionCount = 5

  // MARK: The language server install

  /// The install settings of the language servers keep their record in the
  /// home, and follow the `autoInstall` option.
  @Test(arguments: [true, false])
  func theLanguageServerInstallKeepsItsRecordInTheHome(autoInstall: Bool) {
    let home = AgentHomeFixture.make(label: "ToolCatalogTests-languageServers")

    let install = ToolCatalog.makeLanguageServerInstall(
      options: CodeContextToolOptions(autoInstall: autoInstall), home: home)

    #expect(install.failureRecordDirectory == home.languageServerInstallRecordDirectory)
    #expect(install.isEnabled == autoInstall)
  }

}
