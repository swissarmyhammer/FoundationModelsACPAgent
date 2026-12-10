import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Logging
import MCP
import MCPTestServer
import Synchronization
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsMultitool

/// The MCP composition: two sources compose in
/// order, a name collision is refused, `mcp: false` refuses the client's
/// servers, the servers connect before the registry build, and the surface
/// refresher stages each catalog change for the next submission boundary.
///
/// The roster cases run the pure composition step with no connection. The
/// mount-order case spawns the `mcp-test-server` executable that Multitool
/// ships, through the composition's own stdio path. The prompt-boundary case
/// and the reconnect case each script an in-process `ScriptedServer` from the
/// `MCPTestServer` library behind a transport factory, so each one moves the
/// catalog of its own server at the moment it chooses and no wall clock
/// decides the result. The http cases serve a `ScriptedServer` over the
/// in-process `LoopbackHTTPServer` and connect an `HTTPClientTransport` to
/// it, the transport of a composed http server. The loopback holds the event
/// stream of the client, so each of these cases proves a message of a call
/// that comes with no event stream.
@Suite(.closesHarnesses) struct MCPCompositionTests {
  /// The name of the first config-derived server.
  private static let alphaName = "alpha"

  /// The name of the second config-derived server.
  private static let betaName = "beta"

  /// The name of the client-supplied server.
  private static let gammaName = "gamma"

  /// The name of a second client-supplied server.
  private static let deltaName = "delta"

  /// The name of the server of the prompt-boundary case, and so the noun its
  /// verbs render under.
  private static let boundaryName = "boundary"

  /// The name of the server of the reconnect case.
  private static let reconnectName = "reconnecting"

  /// The name of the tool a case adds after the first connect — the
  /// reconnect case between two connects, and the prompt-boundary case on the
  /// live connection.
  private static let extraToolName = "extra"

  /// The name of an http client server in the roster cases.
  private static let remoteName = "remote"

  /// The url of an http client server in the roster cases, which no case
  /// connects to.
  private static let remoteURL = "https://example.test/mcp"

  /// A command path for roster cases that never spawn.
  private static let unusedCommand = "/bin/echo"

  /// The `--mode` flag of the `mcp-test-server` executable.
  private static let modeFlag = "--mode"

  /// The mode that registers the echo tool alone.
  private static let echoMode = "echo"

  /// The rendered path of the tool the server of the prompt-boundary case
  /// serves from its first connect.
  private static let boundaryEchoPath = "\(boundaryName).\(ScriptedServer.echoToolName)"

  /// The rendered path of the tool the prompt-boundary case adds to its
  /// server after the first connect.
  private static let boundaryExtraPath = "\(boundaryName).\(extraToolName)"

  /// The rendered path of the tool the reconnect case adds to the catalog
  /// its changed reconnect comes back with.
  private static let reconnectExtraPath = "\(reconnectName).\(extraToolName)"

  /// The snippet that answers the mounted surface as a JSON array of
  /// paths.
  private static let helpSnippet = "return help();"

  // MARK: - Harness

  /// Makes a fresh throwaway directory and returns its URL.
  ///
  /// - Parameter label: The suffix that names the directory's role.
  /// - Returns: The created directory.
  /// - Throws: Whatever directory creation throws.
  private static func makeTemporaryDirectory(label: String) throws -> URL {
    let directory = TestRunFolder.temporary
      .appendingPathComponent(
        "MCPCompositionTests-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  /// Makes a catalog context over a fresh working directory and a stub
  /// profile.
  ///
  /// The `codeContext:` section is off. This suite does not test the
  /// code context, and each registry build with the section on starts a
  /// `CodeContext` that runs until the test process ends.
  ///
  /// - Parameters:
  ///   - clientServers: The client-supplied per-session servers.
  ///   - configure: The mutation that shapes the configuration under
  ///     test.
  /// - Returns: The context under test.
  /// - Throws: Whatever the directory creation or the profile resolve
  ///   throws.
  private static func makeContext(
    clientServers: [FoundationModelsACP.MCPServer] = [],
    userPresence: UserPresence = .interactive,
    configure: (inout AgentConfiguration) -> Void = { _ in }
  ) async throws -> CatalogContext {
    var configuration = StubProfileConfiguration.configuration
    configuration.tools.codeContext = .disabled
    configure(&configuration)
    return CatalogContext(
      workingDirectory: try makeTemporaryDirectory(label: "work"),
      configuration: configuration,
      profile: try await makeStubProfile(
        cacheDirectory: try makeTemporaryDirectory(label: "cache")),
      clientMCPServers: clientServers,
      settingsFolders: try SettingsFoldersFixture.make(label: "MCPCompositionTests"), mode: .open,
      userPresence: userPresence, agentConflictVersions: InertConflictVersionSource(),
      personNoticeSink: DroppingPersonNoticeSink())
  }

  /// A config-derived stdio entry that spawns the `mcp-test-server`
  /// executable in `mode`.
  ///
  /// - Parameters:
  ///   - name: The server name, and so the noun.
  ///   - command: The absolute path of the executable.
  ///   - mode: The `--mode` value.
  /// - Returns: The config entry.
  private static func configServer(
    named name: String, command: String, mode: String
  ) -> MCPServerConfiguration {
    MCPServerConfiguration(
      name: name, transport: .stdio(command: command, args: [modeFlag, mode], env: [:]))
  }

  /// A client-supplied stdio server over the `mcp-test-server` executable
  /// in echo mode.
  ///
  /// - Parameters:
  ///   - name: The server name, and so the noun.
  ///   - command: The absolute path of the executable.
  /// - Returns: The wire value `session/new` carries.
  /// - Throws: Nothing today; `#require` reports a command that is not
  ///   absolute.
  private static func clientStdioServer(
    named name: String, command: String
  ) throws -> FoundationModelsACP.MCPServer {
    .stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: command),
        name: name,
        args: [modeFlag, echoMode]))
  }

  /// The paths `help()` lists in a snippet run on `runCode`.
  ///
  /// - Parameter runCode: The mounted tool to run the snippet on.
  /// - Returns: The paths, in render order.
  /// - Throws: What the run or the decode throws.
  private static func helpPaths(of runCode: MultiTool) async throws -> [String] {
    let rendered = try await runCode.call(arguments: RunCodeArguments(code: helpSnippet))
    return try JSONDecoder().decode([String].self, from: Data(rendered.utf8))
  }

  /// A `RegistryStaging` that passes each staged registry on to the staging
  /// the mounted session vended, and then counts it and records its surface
  /// paths. A case waits for a stage with ``wait(for:until:)``: each stage
  /// resumes the waits whose condition is now true, with no clock.
  private final class RecordingStaging: RegistryStaging, Sendable {
    /// The stage count and the paths of the newest staged registry.
    struct State: Sendable {
      /// How many registries were staged so far.
      var count = 0

      /// The surface paths of the newest staged registry.
      var newestPaths: [String] = []
    }

    /// The staging of the mounted session, which every staged registry
    /// is passed on to.
    private let mounted: any RegistryStaging

    /// The state, with its waits.
    private let state = WatchedValue(State())

    /// Creates a staging that passes on to `mounted`, and then records.
    ///
    /// - Parameter mounted: The staging the mounted session vended.
    init(passingTo mounted: any RegistryStaging) {
      self.mounted = mounted
    }

    /// How many registries this staging recorded so far.
    var count: Int {
      state.value.count
    }

    /// The surface paths of the newest staged registry.
    var newestPaths: [String] {
      state.value.newestPaths
    }

    /// Waits until `isMet` is true for the state. Returns at once when
    /// it is true now.
    ///
    /// - Parameters:
    ///   - condition: The name of the condition, for the error of a
    ///     cancelled wait.
    ///   - isMet: Tells if the condition is true for the state.
    /// - Throws: ``ConditionWaitCancelled`` when the case is cancelled
    ///   first.
    func wait(for condition: String, until isMet: @escaping @Sendable (State) -> Bool) async throws
    {
      _ = try await state.wait(for: condition, until: isMet)
    }

    /// Stages `registry` on the mounted staging, and then records it.
    ///
    /// The mounted staging comes first so that a case which watches
    /// ``count`` or ``newestPaths`` to learn that a rebuild was staged
    /// knows the mounted staging already holds it. In the other order a
    /// watcher can read the record in the window before that, and a prompt
    /// boundary taken in that window applies nothing.
    ///
    /// - Parameter registry: The registry to stage.
    func stage(_ registry: MultiTool.Registry) {
      mounted.stage(registry)
      state.update {
        $0.count += 1
        $0.newestPaths = registry.surface.entries.map(\.path)
      }
    }
  }

  /// The mounted surface of one connected server: the builder that owns the
  /// pool, the tools the mounted session vended, and the staging that
  /// records each rebuild the surface refresher stages.
  private struct MountedSurface {
    /// The builder, which owns the server pool the case shuts down.
    let builder: MultiTool.Builder

    /// The tools the mounted session vended, in mount order.
    let tools: [any FoundationModels.Tool]

    /// The staging that records each rebuild the refresher stages.
    let recording: RecordingStaging
  }

  /// Mounts `server` behind a fresh registry and starts a surface refresher
  /// over it, the way `ToolCatalog.sessionSurface(context:)` does for a
  /// server the configuration named.
  ///
  /// - Parameter server: The connected, ready server to mount.
  /// - Returns: The builder, the mounted tools and the recording staging.
  /// - Throws: What the registry build or the session-tool construction
  ///   throws.
  private static func mountSurface(
    of server: FoundationModelsMultitool.MCPServer
  ) async throws -> MountedSurface {
    let builder = MultiTool.Builder(mode: .open)
    try await builder.withMCP(servers: [server])
    let registry = try builder.buildRegistry()
    let mounted = try registry.makeSessionToolsAndStaging(selection: nil)
    let recording = RecordingStaging(passingTo: mounted.staging)
    await MCPComposition.startSurfaceRefresher(
      source: builder.registrySource, staging: recording, servers: [server],
      pool: builder.serverPool)
    return MountedSurface(builder: builder, tools: mounted.tools, recording: recording)
  }

  // MARK: - The roster: two sources, config first

  @Test func configServersComeFirstAndClientServersFollow() async throws {
    let section = MCPToolSection.enabled(servers: [
      Self.configServer(named: Self.alphaName, command: Self.unusedCommand, mode: Self.echoMode),
      Self.configServer(named: Self.betaName, command: Self.unusedCommand, mode: Self.echoMode),
    ])
    let client = try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand)

    let roster = MCPComposition.composeRoster(
      mode: .open, section: section, clientServers: [client])

    #expect(
      roster.entries.map(\.configuration.name) == [Self.alphaName, Self.betaName, Self.gammaName])
    #expect(roster.entries.map(\.origin) == [.config, .config, .client])
    #expect(roster.refusals.isEmpty)
  }

  @Test func aClientNameThatCollidesWithAConfigServerIsRefused() async throws {
    let section = MCPToolSection.enabled(servers: [
      Self.configServer(named: Self.alphaName, command: Self.unusedCommand, mode: Self.echoMode)
    ])
    let colliding = try Self.clientStdioServer(named: Self.alphaName, command: Self.unusedCommand)
    let clean = try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand)

    let roster = MCPComposition.composeRoster(
      mode: .open, section: section, clientServers: [colliding, clean])

    #expect(roster.entries.map(\.configuration.name) == [Self.alphaName, Self.gammaName])
    #expect(roster.refusals == [.nameCollision(serverName: Self.alphaName)])
  }

  @Test func aClientNameThatRepeatsAnEarlierClientNameIsRefused() async throws {
    let first = try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand)
    let repeated = try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand)

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [first, repeated])

    #expect(roster.entries.map(\.configuration.name) == [Self.gammaName])
    #expect(roster.refusals == [.nameCollision(serverName: Self.gammaName)])
  }

  @Test func mcpDisabledRefusesEveryClientServerWithOneRefusal() async throws {
    let clients = [
      try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand),
      try Self.clientStdioServer(named: Self.deltaName, command: Self.unusedCommand),
    ]

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .disabled, clientServers: clients)

    #expect(roster.entries.isEmpty)
    #expect(roster.refusals == [.mcpDisabled(serverNames: [Self.gammaName, Self.deltaName])])
  }

  @Test func mcpDisabledWithNoClientServersRecordsNoRefusal() async throws {
    let roster = MCPComposition.composeRoster(mode: .open, section: .disabled, clientServers: [])

    #expect(roster.entries.isEmpty)
    #expect(roster.refusals.isEmpty)
  }

  @Test func anUnknownClientTransportIsRefused() async throws {
    let client = FoundationModelsACP.MCPServer.unknown(
      "carrier-pigeon", .object(["name": .string(Self.remoteName)]))

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(roster.entries.isEmpty)
    #expect(roster.refusals == [.unknownTransport(serverName: Self.remoteName)])
  }

  @Test func clientEnvEntriesNormalizeWithTheLastRepeatedNameWinning() async throws {
    let client = FoundationModelsACP.MCPServer.stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: Self.unusedCommand),
        name: Self.gammaName,
        args: ["--flag"],
        env: [
          EnvVariable(name: "TOKEN", value: "first"),
          EnvVariable(name: "TOKEN", value: "second"),
        ]))

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(
      roster.entries.map(\.configuration) == [
        MCPServerConfiguration(
          name: Self.gammaName,
          transport: .stdio(
            command: Self.unusedCommand, args: ["--flag"],
            env: ["TOKEN": ConfiguredSecret("second")]))
      ])
  }

  @Test func clientHeaderEntriesNormalizeWithTheLastRepeatedNameWinning() async throws {
    let client = FoundationModelsACP.MCPServer.http(
      MCPServerHTTP(
        name: Self.remoteName,
        url: Self.remoteURL,
        headers: [
          HTTPHeader(name: "Authorization", value: "first"),
          HTTPHeader(name: "Authorization", value: "second"),
        ]))

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(
      roster.entries.map(\.configuration) == [
        MCPServerConfiguration(
          name: Self.remoteName,
          transport: .http(
            url: Self.remoteURL,
            headers: ["Authorization": ConfiguredSecret("second")]))
      ])
  }

  // MARK: - Connect errors

  /// A config-derived stdio server whose command is not an absolute path
  /// gives a `.failed` outcome, and spawns no process.
  @Test func aConfigStdioServerWithARelativeCommandGivesAFailedOutcomeAndSpawnsNothing()
    async throws
  {
    let section = MCPToolSection.enabled(servers: [
      MCPServerConfiguration(
        name: Self.alphaName,
        transport: .stdio(command: Self.relativeCommand, args: [], env: [:]))
    ])

    let connected = await MCPComposition.connectServers(
      mode: .open, section: section, clientServers: [])

    #expect(connected.processes.isEmpty)
    #expect(
      connected.outcomes == [
        Self.failedOutcome(
          named: Self.alphaName, transport: .stdio, origin: .config, reason: .commandNotAbsolute)
      ])
  }

  /// A config-derived http server whose url does not parse gives a
  /// `.failed` outcome, and the connect does not throw.
  @Test func aConfigHTTPServerWhoseURLDoesNotParseGivesAFailedOutcome() async throws {
    let section = MCPToolSection.enabled(servers: [
      MCPServerConfiguration(name: Self.remoteName, transport: .http(url: "", headers: [:]))
    ])

    let connected = await MCPComposition.connectServers(
      mode: .open, section: section, clientServers: [])

    #expect(
      connected.outcomes == [
        Self.failedOutcome(
          named: Self.remoteName, transport: .http, origin: .config, reason: .invalidURL)
      ])
  }

  @Test func mcpDisabledConnectsNothingAndKeepsTheRefusal() async throws {
    let client = try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand)

    let connected = await MCPComposition.connectServers(
      mode: .open, section: .disabled, clientServers: [client])

    #expect(connected.servers.isEmpty)
    #expect(connected.processes.isEmpty)
    #expect(connected.refusals == [.mcpDisabled(serverNames: [Self.gammaName])])
  }

  // MARK: - The refusal log record

  /// The label of each logger of the MCP composition.
  private static let mcpCompositionLoggerLabel = "FoundationModelsACPAgent.MCPComposition"

  /// The secret `env` value of the refused server of the log case.
  private static let secretEnvValue = "mcp-composition-secret-env-value"

  /// The secret `headers` value of the refused server of the log case.
  private static let secretHeaderValue = "mcp-composition-secret-header-value"

  /// A refused client-supplied server of an unknown transport writes one
  /// `error` record. The server name and the refusal reason are in the
  /// metadata of the record, and not in its message. No record holds the
  /// `env` value or the `headers` value of the server.
  @Test func aRefusedClientServerWritesOneErrorWithItsNameInMetadataAndNoSecret() async throws {
    let client = FoundationModelsACP.MCPServer.unknown(
      "carrier-pigeon",
      .object([
        "name": .string(Self.remoteName),
        "env": .array([
          .object(["name": .string("TOKEN"), "value": .string(Self.secretEnvValue)])
        ]),
        "headers": .array([
          .object(["name": .string("Authorization"), "value": .string(Self.secretHeaderValue)])
        ]),
      ]))

    let records = try await TelemetryCapture.run(
      forbidding: [Self.secretEnvValue, Self.secretHeaderValue]
    ) { context in
      _ = await MCPComposition.connectServers(
        mode: .open, section: .enabled(servers: []), clientServers: [client])
      return context.logRecords
    }

    let serverNameKey = ACPAgentTelemetry.LogMetadataKey.mcpServerName
    let refusalReasonKey = ACPAgentTelemetry.LogMetadataKey.mcpRefusalReason
    let refusalRecords = records.filter {
      $0.metadata[serverNameKey] == .string(Self.remoteName) && $0.metadata[refusalReasonKey] != nil
    }
    #expect(refusalRecords.count == 1)
    let record = try #require(refusalRecords.first)
    #expect(record.level == .error)
    #expect(
      record.metadata[ACPAgentTelemetry.LogMetadataKey.mcpRefusalReason]
        == .string("unknownTransport"))
    #expect(!"\(record.message)".contains(Self.remoteName))
  }

  /// The `mcp: false` refusal of two client-supplied servers writes one
  /// `error` record. Its message refers to all the servers, because the
  /// metadata of the record holds the names of all the servers.
  @Test func anMCPDisabledRefusalWritesOneErrorWhoseMessageRefersToAllTheServers() async throws {
    let clients = [
      try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand),
      try Self.clientStdioServer(named: Self.deltaName, command: Self.unusedCommand),
    ]

    let records = try await TelemetryCapture.run(forbidding: []) { context in
      _ = await MCPComposition.connectServers(
        mode: .open, section: .disabled, clientServers: clients)
      return context.logRecords
    }

    let refusalReasonKey = ACPAgentTelemetry.LogMetadataKey.mcpRefusalReason
    let refusalRecords = records.filter {
      $0.metadata[refusalReasonKey] == .string("mcpDisabled")
    }
    #expect(refusalRecords.count == 1)
    let record = try #require(refusalRecords.first)
    #expect(record.level == .error)
    #expect(
      record.metadata[ACPAgentTelemetry.LogMetadataKey.mcpServerName]
        == .array([.string(Self.gammaName), .string(Self.deltaName)]))
    #expect(
      "\(record.message)"
        == "The composition refused all client-supplied MCP servers, because MCP is off.")
  }

  /// The logger of the MCP composition has the module label and the
  /// category of the MCP composition.
  @Test func mcpCompositionLoggerHasTheModuleLabel() {
    #expect(ACPAgentTelemetry.logger(.mcpComposition).label == Self.mcpCompositionLoggerLabel)
  }

  // MARK: - The user presence of the servers

  /// Each MCP server of a surface gets the user presence of its catalog
  /// context, the same value as the Router session. A headless server
  /// advertises no elicitation capability at `initialize`, so the server
  /// does not ask; an interactive one advertises `form` and `url`.
  @Test(arguments: [UserPresence.headless, .interactive])
  func theMCPServersOfASurfaceGetTheUserPresenceOfTheContext(_ presence: UserPresence) async throws
  {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let context = try await Self.makeContext(userPresence: presence) { configuration in
      configuration.tools.mcp = .enabled(servers: [
        Self.configServer(named: Self.alphaName, command: command, mode: Self.echoMode)
      ])
    }

    let built = try await ToolCatalog.makeRegistry(context: context)
    let server = try #require(built.mcpServers.first)
    let serverPresence = await server.userPresence
    await built.pool.shutdownAll()
    let advertised = FoundationModelsMultitool.MCPServer.clientCapabilities(for: serverPresence)

    #expect(serverPresence == presence)
    switch presence {
    case .headless:
      #expect(advertised.elicitation == nil)
    case .interactive:
      #expect(advertised.elicitation?.form != nil)
      #expect(advertised.elicitation?.url != nil)
    }
  }

  // MARK: - The mounted surface

  @Test func configNounsMountFirstThenClientNounsAndNoPathCarriesAnMCPSegment() async throws {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let context = try await Self.makeContext(
      clientServers: [try Self.clientStdioServer(named: Self.gammaName, command: command)]
    ) { configuration in
      configuration.tools.mcp = .enabled(servers: [
        Self.configServer(named: Self.alphaName, command: command, mode: Self.echoMode),
        Self.configServer(named: Self.betaName, command: command, mode: Self.echoMode),
      ])
    }
    let serverNames = [Self.alphaName, Self.betaName, Self.gammaName]

    let built = try await ToolCatalog.makeRegistry(context: context)
    let entries = built.registry.surface.entries
    await built.pool.shutdownAll()

    let mountedNouns = entries.compactMap(\.group).filter(serverNames.contains)
    var orderedNouns: [String] = []
    for noun in mountedNouns where orderedNouns.last != noun {
      orderedNouns.append(noun)
    }
    #expect(orderedNouns == serverNames)
    let paths = entries.map(\.path)
    for name in serverNames {
      #expect(paths.contains("\(name).\(ScriptedServer.echoToolName)"))
    }
    for path in paths {
      #expect(!path.split(separator: ".").contains("mcp"))
    }
  }

  @Test func aToolListChangeIsStagedAndAppliesOnlyAtTheNextPromptBoundary() async throws {
    // The server runs in process behind a transport factory, so the case
    // holds it and moves its catalog itself. No timer of the server, and
    // so no wall clock, decides what this case reads.
    let scripted = ScriptedServer(name: Self.boundaryName)
    await scripted.addEchoTool()
    let factory: TransportFactory = { try await scripted.startOnInMemoryPair() }
    let server = FoundationModelsMultitool.MCPServer(
      name: Self.boundaryName, userPresence: .interactive)
    try await server.connect(via: factory)
    try await server.waitUntilReady()

    let surface = try await Self.mountSurface(of: server)
    let recording = surface.recording

    var thrown: (any Error)?
    do {
      let runCode = try #require(surface.tools.compactMap { $0 as? MultiTool }.first)

      // The connect snapshot stages one rebuild of its own. Taking a
      // submission boundary here brings that one in, so the next stage the
      // case sees belongs to the change the case makes.
      try await recording.wait(for: "the connect snapshot staged") { $0.count >= 1 }
      await runCode.submissionWillBegin()
      let beforeTheChange = try await Self.helpPaths(of: runCode)
      #expect(beforeTheChange.contains(Self.boundaryEchoPath))
      #expect(!beforeTheChange.contains(Self.boundaryExtraPath))

      // The catalog change the case drives: one more tool, and the
      // notification that tells the client to re-list. The wait ends
      // when the rebuilt registry holds the new tool, so the stage is a
      // fact and not a guess.
      await scripted.addEchoTool(named: Self.extraToolName)
      try await scripted.emitToolListChanged()
      try await recording.wait(for: "the tool-list change staged") {
        $0.newestPaths.contains(Self.boundaryExtraPath)
      }

      // Staged, and not applied: the mounted surface holds still.
      let whileStaged = try await Self.helpPaths(of: runCode)
      #expect(whileStaged == beforeTheChange)

      // A submission boundary is the one thing that brings the change in.
      await runCode.submissionWillBegin()
      let afterTheBoundary = try await Self.helpPaths(of: runCode)
      #expect(afterTheBoundary.contains(Self.boundaryExtraPath))
    } catch {
      thrown = error
    }
    // The pool stops the attached refresher before it closes the server,
    // so releasing everything trips no deinit assertion.
    await surface.builder.serverPool.shutdownAll()
    withExtendedLifetime(scripted) {}
    if let thrown {
      throw thrown
    }
  }

  // MARK: - Reconnects

  @Test func aReconnectStagesARebuildAndAnUnchangedCatalogStagesNothing() async throws {
    // Each connect serves a fresh scripted server on a fresh in-memory
    // pair. The factory keeps every served instance alive, because the
    // scripted handlers hold their server weakly.
    let served = Mutex<[ScriptedServer]>([])
    let publishExtraTool = Mutex(false)
    let factory: TransportFactory = {
      let scripted = ScriptedServer(name: Self.reconnectName)
      await scripted.addEchoTool()
      if publishExtraTool.withLock({ $0 }) {
        await scripted.addEchoTool(named: Self.extraToolName)
      }
      served.withLock { $0.append(scripted) }
      return try await scripted.startOnInMemoryPair()
    }
    let server = FoundationModelsMultitool.MCPServer(
      name: Self.reconnectName, userPresence: .interactive)
    try await server.connect(via: factory)
    try await server.waitUntilReady()

    let surface = try await Self.mountSurface(of: server)
    let recording = surface.recording

    // The connect snapshot always rebuilds one time.
    try await recording.wait(for: "the connect snapshot staged") { $0.count >= 1 }

    // A reconnect with the same catalog stages nothing more. The
    // reconnect that follows is what proves it, and no clock does.
    try await server.reconnect()

    // A reconnect that comes back with a moved catalog stages a rebuild.
    // The refresher reads the snapshots of one server in order, so a
    // stage of the unchanged reconnect above would already be recorded
    // when this one is. The wait ends on a fact the rebuilt registry
    // carries, and the count then tells the whole story: two stages, the
    // connect snapshot and this reconnect. A stage from the unchanged
    // reconnect would make it three.
    publishExtraTool.withLock { $0 = true }
    try await server.reconnect()
    try await recording.wait(for: "the changed reconnect staged") {
      $0.newestPaths.contains(Self.reconnectExtraPath)
    }
    #expect(recording.count == 2)

    // The pool stops the attached refresher before it closes the
    // server, so releasing everything trips no deinit assertion.
    await surface.builder.serverPool.shutdownAll()
    #expect(await surface.builder.serverPool.isEmpty)
    withExtendedLifetime(served) {}
  }

  // MARK: - The http transport before the event stream is open

  /// The name of the server of the http cases.
  private static let httpName = "remote-loopback"

  /// The name of the tool that asks two questions in one call.
  private static let twiceElicitingToolName = "askTwice"

  /// The two questions of ``twiceElicitingToolName``.
  private static let questions = (
    first: "Asked before the event stream is open", second: "Asked after the event stream is open"
  )

  /// The text of the field of each answer of the client.
  private static let answerText = "the answer of the client"

  /// The answer of the client to each question.
  private static let httpAccept = ElicitationResponse.accept(
    content: [ScriptedServer.elicitEchoAnswerField: .string(answerText)])

  /// The name of the tool that adds ``extraToolName`` to the catalog and
  /// sends `notifications/tools/list_changed` during its call.
  private static let catalogChangingToolName = "changeCatalog"

  /// The rendered path of the tool that ``catalogChangingToolName`` adds.
  private static let httpExtraPath = "\(httpName).\(extraToolName)"

  /// A loopback of `scripted` whose standalone event stream (the `GET` of
  /// the client) waits until `release` is `true`. A cancel of the `GET`
  /// also ends the wait, so a disconnect does not leave it open.
  ///
  /// - Parameters:
  ///   - scripted: The server to serve.
  ///   - release: The gate of the event stream.
  /// - Returns: The loopback, not yet started.
  private static func loopbackHoldingTheEventStream(
    of scripted: ScriptedServer, until release: WatchedValue<Bool>
  ) -> LoopbackHTTPServer {
    LoopbackHTTPServer(
      serving: scripted,
      beforeEventStream: {
        _ = try? await release.wait(for: "the release of the event stream") { $0 }
      })
  }

  /// Connects `server` to a started loopback over the transport that the
  /// composition gives an http server: an `HTTPClientTransport`. The session
  /// configuration is the one of the loopback, which routes each request to
  /// it in the process, with no socket.
  ///
  /// - Parameters:
  ///   - server: The server to connect.
  ///   - endpoint: The endpoint that `LoopbackHTTPServer.start()` gave.
  ///   - configuration: The session configuration that the start gave.
  /// - Throws: What the connect or the ready wait throws.
  private static func connect(
    _ server: FoundationModelsMultitool.MCPServer, overHTTPTo endpoint: URL,
    configuration: URLSessionConfiguration
  ) async throws {
    try await server.connect(
      via: HTTPClientTransport(endpoint: endpoint, configuration: configuration))
    try await server.waitUntilReady()
  }

  /// The first call after a connect over http asks the user a question
  /// while the event stream of the client is not open, and the call ends
  /// with the answer (card ^v2cjdg4). An old swift-sdk kept such a question
  /// for the event stream and never sent it, so the call waited with no
  /// end.
  ///
  /// The order is fixed by gates, not by time. The loopback holds the `GET`
  /// of the client. The tool asks its first question. The client gets it
  /// with no event stream, and the handler records that. Only then does the
  /// tool open the event stream, wait until it is served, and ask its
  /// second question in the same call.
  ///
  /// On a regression of swift-sdk this test HANGS until the run is
  /// cancelled; it does not fail. The lost first question gives no event
  /// that this test can see: a failure at once needs the event "the server
  /// sent the question" and the order of the receive stream of the client,
  /// and only the recording transports of Multitool's own test target give
  /// them (`SendReportingTransport`, `ReceiveRecordingTransport`; they are
  /// not in the `MCPTestServer` product). Each wait ends on a cancel.
  @Test func aQuestionOfTheFirstHTTPCallBeforeTheEventStreamIsOpenGetsItsAnswer() async throws {
    let scripted = ScriptedServer(name: Self.httpName)
    let eventStreamRelease = WatchedValue(false)
    let firstQuestionArrived = WatchedValue(false)
    let loopback = Self.loopbackHoldingTheEventStream(of: scripted, until: eventStreamRelease)
    await scripted.addTwiceElicitingTool(
      named: Self.twiceElicitingToolName, messages: Self.questions,
      requestedSchema: ScriptedServer.elicitEchoRequestedSchema,
      beforeSecond: { [weak loopback] in
        _ = try await firstQuestionArrived.wait(for: "the first question reached the client") {
          $0
        }
        eventStreamRelease.update { $0 = true }
        await loopback?.waitUntilServingEventStream()
      })
    let askedQuestions = WatchedValue<[String]>([])
    let eventStreamAtFirstQuestion = WatchedValue<Bool?>(nil)
    let server = FoundationModelsMultitool.MCPServer(
      name: Self.httpName,
      elicitationHandler: { [weak loopback] request in
        if request.message == Self.questions.first {
          let isServing = await loopback?.isServingEventStream
          eventStreamAtFirstQuestion.update { $0 = isServing }
          firstQuestionArrived.update { $0 = true }
        }
        askedQuestions.update { $0.append(request.message) }
        return Self.httpAccept
      },
      userPresence: .interactive)

    let (endpoint, configuration) = try await loopback.start()
    let outcome: Result<CallTool.Result, any Error>
    do {
      try await Self.connect(server, overHTTPTo: endpoint, configuration: configuration)
      outcome = .success(try await server.call(name: Self.twiceElicitingToolName, arguments: [:]))
    } catch {
      outcome = .failure(error)
    }
    eventStreamRelease.update { $0 = true }
    await server.disconnect()
    await loopback.stop()
    withExtendedLifetime(scripted) {}

    let result = try outcome.get()
    #expect(eventStreamAtFirstQuestion.value == false)
    #expect(Set(askedQuestions.value) == [Self.questions.first, Self.questions.second])
    #expect(
      result.structuredContent
        == .object([ScriptedServer.elicitEchoAnswerField: .string(Self.answerText)]))
  }

  /// A `notifications/tools/list_changed` that a tool sends during its call
  /// over http reaches the surface refresher, which stages the new catalog
  /// (card ^v2cjdg4). swift-sdk 0286fc2 sends each notification of a call
  /// on the answer stream of that call. The loopback holds the event stream
  /// of the client for the whole case, so the answer stream is the only way
  /// for the notification to come.
  ///
  /// On a regression of swift-sdk this test HANGS until the run is
  /// cancelled; it does not fail. The notification then waits for the held
  /// event stream, and no event of this test tells that it is lost: the end
  /// of the call does not, because the refresher reads the notification in a
  /// task of its own. Each wait ends on a cancel.
  @Test func aToolListChangeDuringAnHTTPCallReachesTheSurfaceRefresher() async throws {
    let scripted = ScriptedServer(name: Self.httpName)
    await scripted.addEchoTool()
    await scripted.addTool(
      ScriptedTool(
        definition: MCP.Tool(
          name: Self.catalogChangingToolName,
          description: "Adds a tool and sends the change during its call.",
          inputSchema: JSONSchemaBuilder.emptySchema)
      ) { [weak scripted] _ in
        await scripted?.addEchoTool(named: Self.extraToolName)
        try await scripted?.emitToolListChanged()
        return CallTool.Result(content: [])
      })
    let eventStreamRelease = WatchedValue(false)
    let loopback = Self.loopbackHoldingTheEventStream(of: scripted, until: eventStreamRelease)
    let server = FoundationModelsMultitool.MCPServer(
      name: Self.httpName, userPresence: .interactive)

    let (endpoint, configuration) = try await loopback.start()
    var thrown: (any Error)?
    var builder: MultiTool.Builder?
    do {
      try await Self.connect(server, overHTTPTo: endpoint, configuration: configuration)
      let surface = try await Self.mountSurface(of: server)
      builder = surface.builder
      try await surface.recording.wait(for: "the connect snapshot staged") { $0.count >= 1 }

      _ = try await server.call(name: Self.catalogChangingToolName, arguments: [:])
      try await surface.recording.wait(for: "the tool-list change of the call staged") {
        $0.newestPaths.contains(Self.httpExtraPath)
      }
      #expect(await !loopback.isServingEventStream)
    } catch {
      thrown = error
    }
    // The pool stops the attached refresher before it closes the server,
    // so releasing everything trips no deinit assertion.
    await builder?.serverPool.shutdownAll()
    await server.disconnect()
    eventStreamRelease.update { $0 = true }
    await loopback.stop()
    withExtendedLifetime(scripted) {}
    if let thrown {
      throw thrown
    }
  }

  // MARK: - The outcome of each server

  /// A stdio command that is not an absolute path, so the server cannot
  /// start.
  private static let relativeCommand = "relative/mcp-test-server"

  /// A url that parses into a URL with no scheme, so the composition
  /// refuses it. It is also the secret url of the no-secret case.
  private static let secretURL = "mcp-composition-secret-url"

  /// The secret command argument of the no-secret case.
  private static let secretArgument = "mcp-composition-secret-argument"

  /// The outcome of a server that failed for `reason`.
  ///
  /// - Parameters:
  ///   - name: The server name.
  ///   - transport: The transport of the server, or `nil` when it is not
  ///     known.
  ///   - origin: The source of the entry of the server. The default is
  ///     the client.
  ///   - reason: Why the server failed.
  /// - Returns: The outcome.
  private static func failedOutcome(
    named name: String,
    transport: MCPComposition.ServerOutcome.Transport?,
    origin: MCPComposition.ServerOutcome.Origin = .client,
    reason: MCPComposition.ServerOutcome.FailureReason
  ) -> MCPComposition.ServerOutcome {
    MCPComposition.ServerOutcome(
      name: name, transport: transport, origin: origin, result: .failed(reason: reason))
  }

  /// A client-supplied stdio server whose command is not an absolute path
  /// gives a `.failed` outcome. The connect does not throw, and nothing
  /// stays connected or spawned.
  @Test func aClientStdioServerWithARelativeCommandGivesAFailedOutcomeAndDoesNotThrow() async throws
  {
    let client = try Self.clientStdioServer(named: Self.gammaName, command: Self.relativeCommand)

    let connected = await MCPComposition.connectServers(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(connected.servers.isEmpty)
    #expect(connected.processes.isEmpty)
    #expect(
      connected.outcomes == [
        Self.failedOutcome(
          named: Self.gammaName, transport: .stdio, reason: .commandNotAbsolute)
      ])
  }

  /// A client-supplied http server whose url does not parse gives a
  /// `.failed` outcome, and the connect does not throw.
  @Test func aClientHTTPServerWhoseURLDoesNotParseGivesAFailedOutcomeAndDoesNotThrow() async throws
  {
    let client = FoundationModelsACP.MCPServer.http(
      MCPServerHTTP(name: Self.remoteName, url: "", headers: []))

    let connected = await MCPComposition.connectServers(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(connected.servers.isEmpty)
    #expect(
      connected.outcomes == [
        Self.failedOutcome(named: Self.remoteName, transport: .http, reason: .invalidURL)
      ])
  }

  /// A config-derived server that fails after a config-derived server that
  /// connected gives a `.failed` outcome, and the connected server stays
  /// connected.
  @Test func aConfigServerThatFailsAfterAConnectedConfigServerGivesAFailedOutcome() async throws {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let section = MCPToolSection.enabled(servers: [
      Self.configServer(named: Self.alphaName, command: command, mode: Self.echoMode),
      Self.configServer(named: Self.betaName, command: Self.relativeCommand, mode: Self.echoMode),
    ])

    let connected = await MCPComposition.connectServers(
      mode: .open, section: section, clientServers: [], timeLimit: nil)
    await MCPComposition.shutDown(servers: connected.servers, processes: connected.processes)

    #expect(
      connected.outcomes == [
        MCPComposition.ServerOutcome(
          name: Self.alphaName, transport: .stdio, origin: .config, result: .connected),
        Self.failedOutcome(
          named: Self.betaName, transport: .stdio, origin: .config, reason: .commandNotAbsolute),
      ])
  }

  // MARK: - The reason of a connect error

  /// An absolute path that names no file, so a spawn of it fails.
  private static let absentCommand = "/nonexistent/mcp-composition-secret-command"

  /// Each error of a stdio process, and the reason of a server that fails
  /// with it.
  private static let stdioErrorReasons:
    [(
      error: StdioServerProcess.StdioServerProcessError,
      reason: MCPComposition.ServerOutcome.FailureReason
    )] = [
      (.commandNotAbsolute(relativeCommand), .commandNotAbsolute),
      (.notAvailable(mode: .sandboxed), .stdioInSandboxedMode),
      (.spawnFailed(command: absentCommand, errno: ENOENT), .spawnFailed),
      (.spawnFailed(command: absentCommand, errno: EACCES), .spawnFailed),
      (.spawnFailed(command: absentCommand, errno: EBADF), .tooManyOpenFiles),
      (.spawnFailed(command: absentCommand, errno: EMFILE), .tooManyOpenFiles),
      (.spawnFailed(command: absentCommand, errno: ENFILE), .tooManyOpenFiles),
      (.pipeCreationFailed(errno: EFAULT), .spawnFailed),
      (.pipeCreationFailed(errno: EMFILE), .tooManyOpenFiles),
      (.pipeCreationFailed(errno: ENFILE), .tooManyOpenFiles),
      (.shutDown(command: absentCommand), .shutDown),
    ]

  /// An error of a stdio process gives its own reason.
  @Test(arguments: stdioErrorReasons)
  func anErrorOfAStdioProcessGivesItsOwnReason(
    error: StdioServerProcess.StdioServerProcessError,
    reason: MCPComposition.ServerOutcome.FailureReason
  ) {
    #expect(MCPComposition.ServerOutcome.FailureReason(connectError: error) == reason)
  }

  /// A connect over a transport that closed for good gives its own reason
  /// (Multitool f71f3068, `MCPServerError.transportClosed`), not the reason
  /// of a failed connect: a retry cannot succeed, and the text tells the fix.
  @Test func aClosedTransportGivesItsOwnReason() {
    let error = MCPServerError.transportClosed(serverName: "remote", underlying: "connection closed")

    #expect(MCPComposition.ServerOutcome.FailureReason(connectError: error) == .transportClosed)
  }

  /// A real spawn of a command that is not there gives a `.failed` outcome
  /// with the reason of a failed spawn. The text of the reason is a fixed
  /// text, so it holds no command, argument or `env` value.
  @Test func aStdioServerWhoseCommandIsNotThereGivesTheReasonOfAFailedSpawn() async throws {
    let section = MCPToolSection.enabled(servers: [
      Self.configServer(named: Self.alphaName, command: Self.absentCommand, mode: Self.echoMode)
    ])

    let connected = await MCPComposition.connectServers(
      mode: .open, section: section, clientServers: [], timeLimit: nil)

    #expect(connected.servers.isEmpty)
    #expect(
      connected.outcomes == [
        Self.failedOutcome(
          named: Self.alphaName, transport: .stdio, origin: .config, reason: .spawnFailed)
      ])
    #expect(
      connected.outcomes.map(\.logMetadata) == [
        [
          ACPAgentTelemetry.LogMetadataKey.mcpServerName: .string(Self.alphaName),
          ACPAgentTelemetry.LogMetadataKey.mcpServerTransport: "stdio",
          ACPAgentTelemetry.LogMetadataKey.mcpServerOrigin: "config",
          ACPAgentTelemetry.LogMetadataKey.mcpServerResult: "failed",
          ACPAgentTelemetry.LogMetadataKey.mcpFailureReason: "spawnFailed",
        ]
      ])
  }

  // MARK: - A server that does not answer

  /// The shell that runs the script of a stdio server that does not
  /// answer.
  private static let shellCommand = "/bin/sh"

  /// The flag that makes the shell run its next argument as a script.
  private static let shellScriptFlag = "-c"

  /// The name of the stdio server that does not answer.
  private static let silentName = "silent"

  /// A config-derived stdio entry that runs `script` in the shell.
  ///
  /// - Parameters:
  ///   - name: The server name.
  ///   - script: The shell script that is the server.
  /// - Returns: The config entry.
  private static func shellServer(named name: String, script: String) -> MCPServerConfiguration {
    MCPServerConfiguration(
      name: name,
      transport: .stdio(command: shellCommand, args: [shellScriptFlag, script], env: [:]))
  }

  /// A config-derived stdio server that exits before it answers the
  /// `initialize` request gives a `.failed` outcome, and the config server
  /// after it still connects. The exit of the process ends the connect, not
  /// a clock.
  @Test(arguments: ["exit 0", "read line; exit 1"])
  func aConfigStdioServerThatExitsBeforeItAnswersFailsAndTheNextServerConnects(script: String)
    async throws
  {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let section = MCPToolSection.enabled(servers: [
      Self.shellServer(named: Self.silentName, script: script),
      Self.configServer(named: Self.alphaName, command: command, mode: Self.echoMode),
    ])

    let connected = await MCPComposition.connectServers(
      mode: .open, section: section, clientServers: [], timeLimit: nil)
    await MCPComposition.shutDown(servers: connected.servers, processes: connected.processes)

    #expect(
      connected.outcomes == [
        Self.failedOutcome(
          named: Self.silentName, transport: .stdio, origin: .config, reason: .connectFailed),
        MCPComposition.ServerOutcome(
          name: Self.alphaName, transport: .stdio, origin: .config, result: .connected),
      ])
  }

  /// A config-derived stdio server that stays alive and never answers
  /// fails at the time limit of the connect, and the reason tells it. The
  /// time limit of the test is zero, so the test waits for no real clock: the
  /// server never answers, thus the time limit always ends the attempt.
  @Test
  func aConfigStdioServerThatNeverAnswersFailsAtTheTimeLimit() async throws {
    let section = MCPToolSection.enabled(servers: [
      Self.shellServer(named: Self.silentName, script: "while read line; do :; done")
    ])

    let connected = await MCPComposition.connectServers(
      mode: .open, section: section, clientServers: [], timeLimit: .zero)

    #expect(
      connected.outcomes == [
        Self.failedOutcome(
          named: Self.silentName, transport: .stdio, origin: .config, reason: .connectTimedOut)
      ])
  }

  /// A client-supplied server that connects gives a `.connected` outcome,
  /// and its server is in the connected list.
  @Test func aClientServerThatConnectsGivesAConnectedOutcome() async throws {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let client = try Self.clientStdioServer(named: Self.gammaName, command: command)

    let connected = await MCPComposition.connectServers(
      mode: .open, section: .enabled(servers: []), clientServers: [client], timeLimit: nil)
    await MCPComposition.shutDown(servers: connected.servers, processes: connected.processes)

    #expect(connected.servers.count == 1)
    #expect(
      connected.outcomes == [
        MCPComposition.ServerOutcome(
          name: Self.gammaName, transport: .stdio, origin: .client, result: .connected)
      ])
  }

  /// The outcomes list the servers in mount order: the config-derived
  /// servers first, then the client-supplied servers. A client server
  /// that fails does not stop the client server after it.
  @Test func theOutcomesListConfigServersFirstThenClientServers() async throws {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let context = try await Self.makeContext(
      clientServers: [
        try Self.clientStdioServer(named: Self.gammaName, command: Self.relativeCommand),
        try Self.clientStdioServer(named: Self.deltaName, command: command),
      ]
    ) { configuration in
      configuration.tools.mcp = .enabled(servers: [
        Self.configServer(named: Self.alphaName, command: command, mode: Self.echoMode)
      ])
    }

    let built = try await ToolCatalog.makeRegistry(context: context)
    await built.pool.shutdownAll()

    #expect(
      built.mcpServerOutcomes == [
        MCPComposition.ServerOutcome(
          name: Self.alphaName, transport: .stdio, origin: .config, result: .connected),
        Self.failedOutcome(
          named: Self.gammaName, transport: .stdio, reason: .commandNotAbsolute),
        MCPComposition.ServerOutcome(
          name: Self.deltaName, transport: .stdio, origin: .client, result: .connected),
      ])
  }

  /// A client name that collides with an earlier server gives one
  /// `.failed` outcome for the refused server.
  @Test func aNameCollisionGivesAFailedOutcomeForTheRefusedServer() async throws {
    let first = try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand)
    let repeated = FoundationModelsACP.MCPServer.http(
      MCPServerHTTP(name: Self.gammaName, url: Self.remoteURL, headers: []))

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [first, repeated])

    #expect(
      roster.refusalOutcomes == [
        Self.failedOutcome(named: Self.gammaName, transport: .http, reason: .nameCollision)
      ])
  }

  /// `mcp: false` gives one `.failed` outcome for each client-supplied
  /// server that has a name, and the connect keeps them.
  @Test func mcpDisabledGivesAFailedOutcomeForEachNamedClientServer() async throws {
    let clients = [
      try Self.clientStdioServer(named: Self.gammaName, command: Self.unusedCommand),
      FoundationModelsACP.MCPServer.http(
        MCPServerHTTP(name: Self.deltaName, url: Self.remoteURL, headers: [])),
      FoundationModelsACP.MCPServer.unknown(
        "carrier-pigeon", .object(["name": .string(Self.remoteName)])),
      FoundationModelsACP.MCPServer.unknown("carrier-pigeon", .object([:])),
    ]

    let connected = await MCPComposition.connectServers(
      mode: .open, section: .disabled, clientServers: clients)

    #expect(
      connected.outcomes == [
        Self.failedOutcome(named: Self.gammaName, transport: .stdio, reason: .mcpDisabled),
        Self.failedOutcome(named: Self.deltaName, transport: .http, reason: .mcpDisabled),
        Self.failedOutcome(named: Self.remoteName, transport: nil, reason: .mcpDisabled),
      ])
  }

  /// An unknown transport with a name gives one `.failed` outcome with no
  /// transport.
  @Test func anUnknownTransportWithANameGivesAFailedOutcome() async throws {
    let client = FoundationModelsACP.MCPServer.unknown(
      "carrier-pigeon", .object(["name": .string(Self.remoteName)]))

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(
      roster.refusalOutcomes == [
        Self.failedOutcome(named: Self.remoteName, transport: nil, reason: .unknownTransport)
      ])
  }

  /// An unknown transport with no name gives no outcome: there is no name
  /// to show.
  @Test func anUnknownTransportWithNoNameGivesNoOutcome() async throws {
    let client = FoundationModelsACP.MCPServer.unknown("carrier-pigeon", .object([:]))

    let roster = MCPComposition.composeRoster(
      mode: .open, section: .enabled(servers: []), clientServers: [client])

    #expect(roster.refusals == [.unknownTransport(serverName: nil)])
    #expect(roster.refusalOutcomes.isEmpty)
  }

  /// No outcome holds an `env` value, a `headers` value, a URL, a command
  /// argument or the description of the error of the connect.
  @Test func noOutcomeHoldsASecretOrTheDescriptionOfTheError() async throws {
    let stdio = FoundationModelsACP.MCPServer.stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: Self.relativeCommand),
        name: Self.gammaName,
        args: [Self.secretArgument],
        env: [EnvVariable(name: "TOKEN", value: Self.secretEnvValue)]))
    let http = FoundationModelsACP.MCPServer.http(
      MCPServerHTTP(
        name: Self.remoteName,
        url: Self.secretURL,
        headers: [HTTPHeader(name: "Authorization", value: Self.secretHeaderValue)]))

    let connected = await MCPComposition.connectServers(
      mode: .open, section: .enabled(servers: []), clientServers: [stdio, http])

    let rendered = String(reflecting: connected.outcomes)
    #expect(connected.outcomes.count == 2)
    for secret in [
      Self.secretArgument, Self.secretEnvValue, Self.secretURL, Self.secretHeaderValue,
      Self.relativeCommand,
    ] {
      #expect(!rendered.contains(secret))
    }
  }

  /// The composition writes one record for each outcome, in the order of
  /// the outcomes. The metadata of the record holds the server name, the
  /// transport, the origin, the result and the reason of a failure. A
  /// connected server gives an `info` record, and a failed server gives a
  /// `warning` record. No record holds the command argument, the `env`
  /// value, the url or the `headers` value, and the message of a record
  /// does not hold the server name.
  @Test func eachOutcomeWritesOneRecordWithItsNameTransportOriginAndResult() async throws {
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let connecting = try Self.clientStdioServer(named: Self.deltaName, command: command)
    let failing = FoundationModelsACP.MCPServer.stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: Self.relativeCommand),
        name: Self.gammaName,
        args: [Self.secretArgument],
        env: [EnvVariable(name: "TOKEN", value: Self.secretEnvValue)]))
    let colliding = FoundationModelsACP.MCPServer.http(
      MCPServerHTTP(
        name: Self.deltaName,
        url: Self.secretURL,
        headers: [HTTPHeader(name: "Authorization", value: Self.secretHeaderValue)]))

    let records = try await TelemetryCapture.run(
      forbidding: [
        Self.secretArgument, Self.secretEnvValue, Self.secretURL, Self.secretHeaderValue,
      ]
    ) { context in
      let connected = await MCPComposition.connectServers(
        mode: .open, section: .enabled(servers: []),
        clientServers: [connecting, failing, colliding], timeLimit: nil)
      await MCPComposition.shutDown(servers: connected.servers, processes: connected.processes)
      return context.logRecords
    }

    let key = ACPAgentTelemetry.LogMetadataKey.self
    let outcomeKeys = [
      key.mcpServerName, key.mcpServerTransport, key.mcpServerOrigin, key.mcpServerResult,
      key.mcpFailureReason,
    ]
    let outcomeRecords = records.filter { $0.metadata[key.mcpServerResult] != nil }
    #expect(
      outcomeRecords.map { record in outcomeKeys.map { record.metadata[$0] } } == [
        [.string(Self.deltaName), .string("stdio"), .string("client"), .string("connected"), nil],
        [
          .string(Self.gammaName), .string("stdio"), .string("client"), .string("failed"),
          .string("commandNotAbsolute"),
        ],
        [
          .string(Self.deltaName), .string("http"), .string("client"), .string("failed"),
          .string("nameCollision"),
        ],
      ])
    #expect(outcomeRecords.map(\.level) == [.info, .warning, .warning])
    for record in outcomeRecords {
      #expect(!"\(record.message)".contains(Self.gammaName))
      #expect(!"\(record.message)".contains(Self.deltaName))
    }
  }

  // MARK: - No persistence

  /// The command of the client server of the persistence case: not an
  /// absolute path, so the server never starts.
  private static let unstartableCommand = "mcp-composition-tests-relative-command"

  /// The key a record would hold the client servers under.
  /// The key of a client server list in the frontmatter. The record can
  /// name the `mcpServers` tool, which is not a server list.
  private static let clientServerListKey = "mcpServers:"

  /// The `index.md` that `session/new` records for a session carries no
  /// client MCP server list and no name of a client server: a client
  /// server lives for its session only.
  @Test func theRecordOfASessionCarriesNoClientServerList() async throws {
    let agent = try await AgentClientHarness.makeInitializedAgent(
      label: "MCPCompositionTests-no-persistence")
    let cwd = makeResolvedDirectory(label: "MCPCompositionTests-no-persistence-repo")
    var request = AgentClientHarness.makeNewSessionRequest(cwd: cwd)
    request.mcpServers = [
      .stdio(
        MCPServerStdio(
          command: AbsolutePath(rawValue: Self.unstartableCommand), name: Self.gammaName))
    ]

    let response = try await agent.newSession(request)

    let root = try projectRecordingRoot(of: cwd, dotfolderName: AgentClientHarness.dotfolderName)
    let text = try String(
      contentsOf: RecordedSessionIndexFile.fileURL(
        ofSession: response.sessionId.rawValue, under: root),
      encoding: .utf8)
    #expect(!text.contains(Self.clientServerListKey))
    #expect(!text.contains(Self.gammaName))
  }
}
