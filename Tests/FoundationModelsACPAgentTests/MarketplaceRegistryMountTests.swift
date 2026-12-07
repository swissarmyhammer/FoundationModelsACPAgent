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
/// over `tools.marketplaces` at the USER level, the one registry of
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

  /// A save writes `tools.marketplaces` at the USER level, and a load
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

    #expect(try await storage.loadSources() == ToolsConfiguration.defaultMarketplaces)
  }

  /// A reset clears the user list, and gives the list that applies after
  /// that: the default list.
  @Test func aResetClearsTheUserListAndGivesTheDefaultList() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage-reset")
    let storage = SettingsMarketplaceSourceStorage(store: fixture.store)
    try await storage.saveSources([Self.plain])

    let reset = try await storage.resetSources()

    #expect(reset == ToolsConfiguration.defaultMarketplaces)
    #expect(try await storage.loadSources() == ToolsConfiguration.defaultMarketplaces)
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
    #expect(merged.tools.marketplaces.contains(Self.plain))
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

  /// Each session has one top-level `marketplaces` tool, which gives the
  /// `marketplaces` endpoint of its folder. The agent itself gives no such
  /// endpoint. An add of the tool in a folder with no project list writes the
  /// user settings.
  @Test func aSessionHasTheMarketplacesToolAndTheEndpointOfItsFolder() async throws {
    try await Self.withSession(label: "MarketplaceRegistryMountTests-tool") { agent, surface in
      let tools = surface.tools.compactMap { $0 as? MarketplacesTool }
      let tool = try #require(tools.first)
      #expect(tools.count == 1)
      #expect(tool.graph.scope == .sessionFolder)
      let named = surface.graphQLEndpoints.filter { $0.name == MarketplacesGraph.endpointName }
      #expect(named.map { $0 as AnyObject === tool.graph } == [true])
      #expect(!agent.agentGraphQLEndpoints.map(\.name).contains(MarketplacesGraph.endpointName))

      let answer = try await tool.call(
        arguments: GeneratedContent(
          json: #"{"op": "add marketplace", "url": "\#(Self.plain.url)", "enabled": false}"#))

      let expected = [
        ProfileMarketplaceFixture.source, MarketplaceSource(Self.plain.url, enabled: false),
      ]
      #expect(try await agent.marketplaceRegistry.marketplaces().map(\.source) == expected, "\(answer)")
    }
  }

  /// An external client can read the marketplaces, and it cannot change them.
  @Test func anExternalClientCannotChangeTheMarketplaces() async throws {
    try await Self.withSession(label: "MarketplaceRegistryMountTests-external") { agent, surface in
      let endpoint = try #require(surface.tools.compactMap { $0 as? MarketplacesTool }.first).graph
      let external = GraphQLViewer(clientId: "external-1", trust: .external)

      let added = try GraphQLReply(
        try await endpoint.execute(
          query: #"mutation { addMarketplace(input: {url: "\#(Self.plain.url)"}) { id } }"#,
          variables: [:], operationName: nil, viewer: external))
      let read = try GraphQLReply(
        try await endpoint.execute(
          query: "{ marketplaces { id } }", variables: [:], operationName: nil, viewer: external))

      #expect(added.codes == [GraphQLToolkitError.externalClientReadOnly.code], "\(added.text)")
      let rows = try #require(read.data?["marketplaces"] as? [[String: Any]], "\(read.text)")
      #expect(rows.map { $0["id"] as? String } == [ProfileMarketplaceFixture.marketplaceId])
      let entries = try await agent.marketplaceRegistry.marketplaces()
      #expect(entries.map(\.source) == [ProfileMarketplaceFixture.source])
    }
  }

  /// The storage of a project level reads and writes only the project file. It
  /// tells no list from an empty list, and a reset removes the list.
  @Test func theProjectStorageHasOnlyTheListOfTheProject() async throws {
    let fixture = try SettingsGraphFixture(label: "marketplace-storage-project")
    let user = SettingsMarketplaceSourceStorage(store: fixture.store)
    let project = SettingsMarketplaceSourceStorage(
      store: fixture.store, level: .session(fixture.firstDirectory))
    try await user.saveSources([Self.full])

    #expect(try await project.storedSources() == nil)
    #expect(try await project.loadSources() == [])
    try await project.saveSources([])
    #expect(try await project.storedSources() == [])
    var disabled = Self.plain
    disabled.enabled = false
    try await project.saveSources([disabled])
    #expect(try await project.storedSources() == [disabled])
    #expect(try await project.resetSources() == [])
    #expect(try await project.storedSources() == nil)
    #expect(try await user.storedSources() == [Self.full])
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
}
