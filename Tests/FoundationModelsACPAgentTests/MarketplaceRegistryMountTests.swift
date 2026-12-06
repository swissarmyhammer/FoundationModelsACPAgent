import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The mount of the marketplace registry (D190): the storage port
/// over `tools.skills.marketplaces` at the USER level, the one registry of
/// the agent, and the marketplace layers of a session, which follow each
/// change of the registry.
@Suite(.closesHarnesses) struct MarketplaceRegistryMountTests {
  /// A source with each optional field.
  static let full = MarketplaceSource(
    "https://example.com/a.git", ref: "dev", path: "sub", alias: "a",
    select: .skills(["one", "two"]), autoUpdate: false)

  /// A source with no optional field.
  static let plain = MarketplaceSource("https://example.com/b.git")

  // MARK: - The storage port

  /// A save writes `tools.skills.marketplaces` at the USER level, and a load
  /// gives the same sources back, in order.
  @Test func aSaveAndALoadGiveTheSameSources() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage")
    let storage = SettingsMarketplaceSourceStorage(store: fixture.store)

    try await storage.saveSources([Self.full, Self.plain])
    let loaded = try await storage.loadSources()

    #expect(loaded == [Self.full, Self.plain])
    let text = try String(
      contentsOf: ConfigCommandFixture.configURL(in: try fixture.userRoot), encoding: .utf8)
    #expect(text.contains("https://example.com/a.git"))
    #expect(text.contains("autoUpdate: false"))
  }

  /// A disabled source is still disabled after a save and a load of a new
  /// store, and an enabled source has no `enabled` key in the file.
  @Test func aDisabledSourceStaysDisabledInTheFile() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage-enabled")
    let registry = MarketplaceRegistry(
      storage: SettingsMarketplaceSourceStorage(store: fixture.store))
    let entry = try await registry.add(Self.full)
    var disabled = Self.full
    disabled.enabled = false

    _ = try await registry.update(id: entry.id, to: disabled)

    let other = SettingsMarketplaceSourceStorage(
      store: SettingsStore(
        settingsFolders: fixture.store.settingsFolders, secretStore: InMemorySecretStore()))
    let loaded = try await other.loadSources()
    #expect(loaded.last == disabled)
    #expect(disabled.yamlValue.value(at: ["enabled"]) == .bool(false))
    #expect(Self.full.yamlValue.value(at: ["enabled"]) == nil)
  }

  /// With no list in the settings, the storage gives the default list: the
  /// list that a session reads.
  @Test func noListGivesTheDefaultList() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage-default")
    let storage = SettingsMarketplaceSourceStorage(store: fixture.store)

    #expect(try await storage.loadSources() == SkillsToolOptions.defaultMarketplaces)
  }

  /// A reset clears the user list, and gives the list that applies after
  /// that: the default list.
  @Test func aResetClearsTheUserListAndGivesTheDefaultList() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage-reset")
    let storage = SettingsMarketplaceSourceStorage(store: fixture.store)
    try await storage.saveSources([Self.plain])

    let reset = try await storage.resetSources()

    #expect(reset == SkillsToolOptions.defaultMarketplaces)
    #expect(try await storage.loadSources() == SkillsToolOptions.defaultMarketplaces)
    let text = try String(
      contentsOf: ConfigCommandFixture.configURL(in: try fixture.userRoot), encoding: .utf8)
    #expect(!text.contains("https://example.com/b.git"))
  }

  /// A reset of the registry of the agent gives the default entries.
  @Test func aResetOfTheRegistryGivesTheDefaultEntries() async throws {
    let composed = try await composeStubAgent(
      name: "MarketplaceRegistryMountTests", label: "MarketplaceRegistryMountTests-reset")
    let registry = composed.agent.marketplaceRegistry
    let added = try await registry.add(Self.plain)

    let entries = try await registry.reset()
    await composed.closeOpenSessions()

    #expect(added.source == Self.plain)
    #expect(!entries.map(\.source).contains(Self.plain))
  }

  // MARK: - The agent

  /// The registry of the agent writes the user settings, and the merged
  /// configuration has the new list.
  @Test func theRegistryOfTheAgentWritesTheSettings() async throws {
    let composed = try await composeStubAgent(
      name: "MarketplaceRegistryMountTests", label: "MarketplaceRegistryMountTests-agent")

    let added = try await composed.agent.marketplaceRegistry.add(Self.plain)
    let cwd = makeResolvedDirectory(label: "MarketplaceRegistryMountTests-agent-cwd")
    let merged = try await composed.agent.settingsStore.merged(for: cwd).configuration
    await composed.closeOpenSessions()

    #expect(added.source == Self.plain)
    #expect(merged.tools.skills.marketplaces.contains(Self.plain))
  }

  /// Runs a body on the surface of one session of a stub agent, and then
  /// closes the sessions of the agent.
  ///
  /// - Parameters:
  ///   - label: The label of the temporary folders.
  ///   - body: The work on the agent and on the surface of its session.
  /// - Returns: The value of the body.
  /// - Throws: Whatever the agent start or the body throws, or a failed
  ///   requirement when the session has no surface.
  private static func withSession<Value>(
    label: String, _ body: (RoutedACPAgent, SessionSurface) async throws -> Value
  ) async throws -> Value {
    let composed = try await composeStubAgent(name: "MarketplaceRegistryMountTests", label: label)
    _ = try await composed.agent.initialize(AgentClientHarness.makeInitializeRequest())
    let id = try await composed.agent.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: makeResolvedDirectory(label: "\(label)-cwd"))
    ).sessionId
    let surface = try #require(await composed.agent.sessions[id]?.surface)
    let result: Result<Value, any Error>
    do {
      result = .success(try await body(composed.agent, surface))
    } catch {
      result = .failure(error)
    }
    await composed.closeOpenSessions()
    return try result.get()
  }

  /// The `skills` tool of a session has no marketplace operation: the
  /// `marketplaces` tool has them (D249).
  @Test func theSkillsToolOfASessionHasNoMarketplaceOperation() async throws {
    let nouns = try await Self.withSession(label: "MarketplaceRegistryMountTests-skills") {
      _, surface in
      let skills = try #require(surface.tools.compactMap { $0 as? SkillsCatalogTool }.first)
      return Set(skills.operations.map(\.noun))
    }

    #expect(nouns.contains("skill"))
    #expect(!nouns.contains("marketplace"))
  }

  /// Each session has one top-level `marketplaces` tool, which gives the one
  /// `marketplaces` endpoint of the agent. The tunnel gives the same endpoint.
  /// An add of the tool writes the user settings, and the endpoint gives the
  /// new marketplace.
  @Test func aSessionHasTheMarketplacesToolAndTheEndpointOfTheAgent() async throws {
    try await Self.withSession(label: "MarketplaceRegistryMountTests-tool") { agent, surface in
      let tools = surface.tools.compactMap { $0 as? MarketplacesTool }
      let tool = try #require(tools.first)
      #expect(tools.count == 1)
      #expect(tool.graph === agent.marketplacesEndpoint)
      for endpoints in [surface.graphQLEndpoints, agent.agentGraphQLEndpoints] {
        let named = endpoints.filter { $0.name == MarketplacesGraph.endpointName }
        #expect(named.count == 1)
        #expect((named.first as AnyObject?) === agent.marketplacesEndpoint)
      }

      let answer = try await tool.call(
        arguments: GeneratedContent(
          json: #"{"op": "add marketplace", "url": "\#(Self.plain.url)", "enabled": false}"#))

      let expected = [
        ProfileMarketplaceFixture.source,
        MarketplaceSource(Self.plain.url, enabled: false),
      ]
      #expect(try await agent.marketplaceRegistry.marketplaces().map(\.source) == expected, "\(answer)")
      let reply = try GraphQLReply(
        try await agent.marketplacesEndpoint.execute(
          query: "{ marketplaces { id enabled } }", variables: [:], operationName: nil, viewer: nil))
      let rows = try #require(reply.data?["marketplaces"] as? [[String: Any]], "\(reply.text)")
      #expect(rows.map { $0["id"] as? String } == [ProfileMarketplaceFixture.marketplaceId, "b"])
      #expect(rows.map { $0["enabled"] as? Bool } == [true, false])
    }
  }

  /// An external client can read the marketplaces, and it cannot change them.
  @Test func anExternalClientCannotChangeTheMarketplaces() async throws {
    let composed = try await composeStubAgent(
      name: "MarketplaceRegistryMountTests", label: "MarketplaceRegistryMountTests-external")
    let endpoint = composed.agent.marketplacesEndpoint
    let external = GraphQLViewer(clientId: "external-1", trust: .external)

    let added = try GraphQLReply(
      try await endpoint.execute(
        query: #"mutation { addMarketplace(input: {url: "\#(Self.plain.url)"}) { id } }"#,
        variables: [:], operationName: nil, viewer: external))
    let read = try GraphQLReply(
      try await endpoint.execute(
        query: "{ marketplaces { id } }", variables: [:], operationName: nil, viewer: external))
    let entries = try await composed.agent.marketplaceRegistry.marketplaces()
    await composed.closeOpenSessions()

    #expect(added.codes == [GraphQLToolkitError.externalClientReadOnly.code], "\(added.text)")
    let rows = try #require(read.data?["marketplaces"] as? [[String: Any]], "\(read.text)")
    #expect(rows.map { $0["id"] as? String } == [ProfileMarketplaceFixture.marketplaceId])
    #expect(entries.map(\.source) == [ProfileMarketplaceFixture.source])
  }

  /// The storage port refuses a save and a reset from a child agent run, and
  /// it still gives the list.
  @Test func theStoragePortRefusesAChangeFromAChildRun() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage-child")
    try await SettingsMarketplaceSourceStorage(store: fixture.store).saveSources([Self.plain])
    let child = SettingsMarketplaceSourceStorage(store: fixture.store, isChildRun: { true })

    await #expect(throws: MarketplaceChangeRefusal.childRun) { try await child.saveSources([]) }
    await #expect(throws: MarketplaceChangeRefusal.childRun) { try await child.resetSources() }
    #expect(try await child.loadSources() == [Self.plain])
  }

  // MARK: - The layers of a session

  /// A store of a test: it records its sources, its start and its stop,
  /// and it gives no layer.
  final class RecordingStore: SessionMarketplaceStore, Sendable {
    /// The sources of the store.
    let sources: [MarketplaceSource]

    /// The events of the store, in order: `start` and `stop`.
    let events = Mutex<[String]>([])

    init(sources: [MarketplaceSource]) {
      self.sources = sources
    }

    func marketplaceLayers() -> [MarketplaceLayer] { [] }

    var layerUpdates: AsyncStream<Void> { AsyncStream { _ in } }

    func start() async { events.withLock { $0.append("start") } }

    func stop() async { events.withLock { $0.append("stop") } }
  }

  /// The stores that a provider made, in order.
  final class MadeStores: Sendable {
    /// The stores.
    let stores = Mutex<[RecordingStore]>([])

    /// Records a new store of `sources`, and gives it.
    func make(_ sources: [MarketplaceSource]) -> RecordingStore {
      let store = RecordingStore(sources: sources)
      stores.withLock { $0.append(store) }
      return store
    }

    /// The stores made, in order.
    var all: [RecordingStore] { stores.withLock { $0 } }
  }

  /// The layers of a session over recording stores, and each store made.
  private static func recordingLayers() -> (SessionMarketplaces, MadeStores) {
    let made = MadeStores()
    return (SessionMarketplaces { made.make($0) }, made)
  }

  /// A replace starts a new store and stops the old one, and the layers
  /// tell their consumer to read again.
  @Test func aReplaceSwapsTheStoreAndTellsTheConsumer() async throws {
    let (layers, made) = Self.recordingLayers()
    var updates = layers.layerUpdates.makeAsyncIterator()

    await layers.replace(with: [Self.plain])
    await layers.replace(with: [Self.full])
    _ = await updates.next()

    let stores = made.all
    #expect(stores.map(\.sources) == [[Self.plain], [Self.full]])
    #expect(stores[0].events.withLock { $0 } == ["start", "stop"])
    #expect(stores[1].events.withLock { $0 } == ["start"])
    await layers.stop()
    #expect(stores[1].events.withLock { $0 } == ["start", "stop"])
  }

  /// An empty list makes no store.
  @Test func anEmptyListMakesNoStore() async throws {
    let (layers, made) = Self.recordingLayers()

    await layers.replace(with: [])

    #expect(made.all.isEmpty)
    #expect(layers.marketplaceLayers().isEmpty)
    await layers.stop()
  }

  /// Each change of the registry makes a new store from the list that the
  /// source closure gives.
  @Test func aChangeOfTheRegistryMakesANewStore() async throws {
    let storage = InMemoryMarketplaceSourceStorage()
    let registry = MarketplaceRegistry(storage: storage)
    let (layers, made) = Self.recordingLayers()
    var updates = layers.layerUpdates.makeAsyncIterator()
    layers.follow(registry.changes()) { await storage.loadSources() }

    let added = try await registry.add(Self.plain)
    _ = await updates.next()

    #expect(added.source == Self.plain)
    #expect(made.all.map(\.sources) == [[Self.plain]])
    await layers.stop()
  }

  /// A session whose list is empty gets the skill of a marketplace that the
  /// registry adds after the session started.
  @Test func aMarketplaceThatTheRegistryAddsReachesARunningSession() async throws {
    let repository = try SkillsMarketplaceTests.makeMarketplaceRepository()
    let cache = makeResolvedDirectory(label: "MarketplaceRegistryMountTests-cache")
    let environment = SkillsMarketplaceTests.environment(cache: cache)
    let storage = InMemoryMarketplaceSourceStorage()
    let registry = MarketplaceRegistry(storage: storage)
    var configuration = StubProfileConfiguration.configuration
    configuration.tools.codeContext = .disabled
    configuration.tools.skills = SkillsToolOptions(marketplaces: [])
    let context = CatalogContext(
      workingDirectory: makeResolvedDirectory(label: "MarketplaceRegistryMountTests-work"),
      configuration: configuration,
      profile: try await makeStubProfile(
        cacheDirectory: makeResolvedDirectory(label: "MarketplaceRegistryMountTests-models")),
      settingsFolders: SettingsFolders(
        name: try DotfolderName(SkillsMarketplaceTests.dotfolderName),
        home: .makeXDG(
          name: try DotfolderName(SkillsMarketplaceTests.dotfolderName), environment: environment),
        environment: [:]),
      mode: .open, environment: environment,
      marketplaceMount: MarketplaceMount(registry: registry) { await storage.loadSources() })

    let skills = await ToolCatalog.makeSkillsSource(context: context)
    #expect(!skills.registry.metadata().map(\.id).contains(SkillsMarketplaceTests.skillName))
    let source = MarketplaceSource(
      SkillsMarketplaceTests.fileURLPrefix + repository.path,
      ref: SkillsMarketplaceTests.marketplaceBranch)
    let added = try await registry.add(source)

    var found = false
    for _ in 0..<200 where !found {
      found = skills.registry.metadata().map(\.id).contains(SkillsMarketplaceTests.skillName)
      if !found { try await Task.sleep(for: .milliseconds(50)) }
    }
    await skills.marketplaces?.stop()
    await skills.registry.stopWatching()
    #expect(added.source == source)
    #expect(found)
  }
}
