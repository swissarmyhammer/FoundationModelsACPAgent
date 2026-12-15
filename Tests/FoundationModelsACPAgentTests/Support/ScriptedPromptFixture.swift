import ACPImport
import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestJudge
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsExtras
import FoundationModelsHooks
import Testing
import Tracing

import protocol FoundationModelsDecision.DecisionModel

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

// MARK: - The shared scripted wire fixture
//
// `PromptExecutionTests` and `CancellationTests` drive the same wiring: a
// scripted agent, a recording harness, an initialized wire, and one
// open session. This fixture owns that wiring, the collector waits,
// and the sequence readers, so a suite adds assertions and does not
// copy the setup.

/// One wired prompt fixture: a scripted agent, a recording
/// harness, an initialized wire, and one new session in `cwd`.
struct ScriptedPromptFixture {
  /// The wired harness.
  let harness: AgentClientHarness

  /// The collector of the raw update sequence.
  let collector: UpdateCollector

  /// The id of the one open session.
  let sessionId: SessionId

  /// The observable model of the one open session. The connection model
  /// of the harness opened it, so the router of the model gives each
  /// elicitation of the session to it.
  let session: SessionModel

  /// The session working directory.
  let cwd: URL

  /// The `configOptions` list the `session/new` response announced
  /// (the model-slot `select`), for the config-options assertions. The response
  /// seeds the list into ``session``, and the fixture reads it there
  /// when `session/new` returns.
  let newSessionConfigOptions: [SessionConfigOption]?

  /// Closes each session of the agent with `session/close`, then closes
  /// the harness wire.
  ///
  /// The agent also closes each open session itself when the connection
  /// closes (task `^56jbp35`), so this explicit
  /// `session/close` is not necessary to stop the MCP servers and their
  /// `SurfaceRefresher`. It stays because it is harmless, and because it
  /// ends each session on the request path that a client uses.
  /// `ConnectionCloseTests` proves the close with no `session/close`.
  ///
  /// The `session/close` of a session returns after the projector of the
  /// session sent each event, so a test can read what the session wrote
  /// after this call (task ^3546eff). Thus a failed `session/close` fails
  /// the test: without it, the session closes on the task of the
  /// connection close, and a read after this call is not a fixed point.
  func close() async {
    for sessionId in await harness.agent.sessions.keys {
      // The close of a session retires each session nested in it. A
      // nested session permits no close of the client, so only a root
      // session gets the request.
      guard let entry = await harness.agent.sessions[sessionId], entry.parentSessionId == nil
      else {
        continue
      }
      do {
        _ = try await harness.connection.closeSession(CloseSessionRequest(sessionId: sessionId))
      } catch {
        Issue.record("session/close of \(sessionId.rawValue) failed: \(error)")
      }
    }
    await harness.close()
  }

  /// Closes the session of this fixture, which writes its history file, and
  /// resumes the session in a second agent over the same working directory.
  /// The resume asks for a replay from the start. The second agent closes
  /// after `read`, also when `read` throws.
  ///
  /// - Parameters:
  ///   - makeSecond: Wires the second fixture in the given working
  ///     directory. The suites differ in the capabilities and in the model
  ///     loader of the second agent.
  ///   - read: What to read of the resumed fixture. It gets the fixture and
  ///     the count of updates its collector held before the resume, so it
  ///     can tell the replay from the updates of the setup.
  /// - Returns: What `read` returned.
  /// - Throws: Whatever the close, the construction, the resume or `read`
  ///   throws.
  func closeAndResume<Reading>(
    makeSecond: (URL) async throws -> ScriptedPromptFixture,
    read: (ScriptedPromptFixture, Int) async throws -> Reading
  ) async throws -> Reading {
    _ = try await harness.connection.closeSession(CloseSessionRequest(sessionId: sessionId))
    await close()

    let second = try await makeSecond(cwd)
    let countBefore = await second.collector.updates.count
    do {
      _ = try await second.harness.connection.resumeSession(
        ResumeSessionRequest(
          cwd: AbsolutePath(rawValue: cwd.path), sessionId: sessionId,
          replayFrom: .start(ReplayFromStart())))
      let reading = try await read(second, countBefore)
      await second.close()
      return reading
    } catch {
      await second.close()
      throw error
    }
  }

  /// Wires a scripted agent, completes `initialize`, and opens one
  /// session.
  ///
  /// - Parameters:
  ///   - script: The steps the model plays on every pass.
  ///   - label: The directory label of the calling suite, so a
  ///     leftover directory says where it came from.
  ///   - capabilities: The client capabilities `initialize` announces.
  ///     The default is the driver's full advertisement; an
  ///     elicitation-gate suite passes a reduced set.
  ///   - workingDirectory: The session working directory to open the
  ///     session in, or `nil` to make a fresh one. A suite passes a
  ///     pre-made directory when the script embeds its path.
  ///   - projectConfigYAML: The project `config.yaml` to write under
  ///     `<cwd>/.<name>/` before `session/new`, or `nil` for none.
  ///   - userConfigYAML: The user `config.yaml` to write in the user layer,
  ///     or `nil` to write none.
  ///   - mcpServers: The client's per-session MCP servers to pass in
  ///     `session/new`, or `nil` for none.
  ///   - additionalDirectories: The `session/new` additional roots, or
  ///     `nil` for none.
  ///   - tapsWire: Whether the harness stands a `WireTap` on the
  ///     client end, so a proof can read the raw line order, and what the
  ///     client received.
  ///   - tapsAgentWire: Whether the harness stands a `WireTap` on the
  ///     agent end, so a proof can read what the client sent. Only the
  ///     cli-plan.md §5.9 cancel proof needs it.
  ///   - tracer: The tracer of each Router session, or `nil` to read
  ///     `InstrumentationSystem.tracer` at call time. A suite that
  ///     captures the Router spans gives the tracer of its capture.
  ///   - commandProviders: The command providers that the agent gets
  ///     before `session/new`, so the session has their commands.
  ///   - runClock: The clock of the runs of the session, or `nil` for the
  ///     real clock. A test that drives the run grace gives a
  ///     `ManualRunClock`.
  ///   - mailOnlyAnswerLimit: The `mailOnlyAnswerLimit` of each session of
  ///     the agent, or `nil` for the Router default. A test of the pause of
  ///     the mail delivery gives `0` (task ^t03jd5h).
  ///   - recorder: Records each prompt that the scripted model gets, or
  ///     `nil` for no record. A test that must read what a background run
  ///     gave the model reads the prompt of the run message here.
  ///   - hookVisitors: The hook visitors that the agent gets before
  ///     `session/new`, so they get the `SessionStart` of the session.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference of the configuration. The default is an empty
  ///     in-memory store.
  ///   - hostTools: The tools that the agent mounts in each session after
  ///     its own tools, registered before `session/new`.
  ///   - sessionToolFactories: The factories of tools for each session,
  ///     registered before `session/new`, as a host gives them to
  ///     `ComposedAgent.compose`.
  ///   - inlineSettleGrace: How long a tool call waits for its run inline
  ///     before the run goes to the background. A test of a background run
  ///     gives `0`, so each run goes to the background at once.
  ///   - sessionShareHost: The share calls of the host, or `nil` (the
  ///     default) for an agent with no sharer. A test of the share of a
  ///     session gives fake calls here.
  ///   - importRoots: The folder of each source agent whose sessions the
  ///     importer lists. None by default. A test of the import gives fixture
  ///     roots here.
  ///   - ruleJudgeModel: The model of the judge of the rules. The default,
  ///     `NoMatchRuleJudgeModel`, says that no rule applies. A test of the
  ///     rules gives its own judge (``ScriptedRuleJudge``), or `nil` for the
  ///     decision slot of the stub profile, which cannot decide.
  ///   - wire: The transport pair of the connection. The in-process pair
  ///     by default. A test that must stop a frame of the agent gives a
  ///     pair whose agent end keeps it back.
  ///   - resolvesRequests: `true` when the test answers each permission request and each
  ///     elicitation of the agent. With `false` the client refuses such a request at once
  ///     (``RecordingClient``).
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction or the handshake throws.
  static func make(
    script: [ScriptedPassStep],
    label: String,
    capabilities: ClientCapabilities = ACPClient.advertisedCapabilities,
    workingDirectory: URL? = nil,
    projectConfigYAML: String? = nil,
    userConfigYAML: String? = nil,
    mcpServers: [MCPServer]? = nil,
    additionalDirectories: [AbsolutePath]? = nil,
    tapsWire: Bool = false,
    tapsAgentWire: Bool = false,
    tracer: (any Tracer)? = nil,
    commandProviders: [any SlashCommandProviding] = [],
    runClock: (any RunClock)? = nil,
    mailOnlyAnswerLimit: Int? = nil,
    recorder: PromptRecorder? = nil,
    hookVisitors: [any HookVisitor] = [],
    secretStore: any SecretStore = InMemorySecretStore(),
    hostTools: [any FoundationModels.Tool] = [],
    sessionToolFactories: [SessionToolFactory] = [],
    inlineSettleGrace: TimeInterval = CatalogContext.defaultInlineSettleGrace,
    sessionShareHost: SessionShareHost? = nil,
    importRoots: [ImportSourceAgent: URL] = [:],
    ruleJudgeModel: (any DecisionModel)? = NoMatchRuleJudgeModel(),
    wire: HarnessWire = .makeInMemory(),
    resolvesRequests: Bool = false
  ) async throws -> ScriptedPromptFixture {
    try await make(
      loader: makeScriptedModelLoader(script: script, recorder: recorder),
      label: label,
      capabilities: capabilities,
      workingDirectory: workingDirectory,
      projectConfigYAML: projectConfigYAML,
      userConfigYAML: userConfigYAML,
      mcpServers: mcpServers,
      additionalDirectories: additionalDirectories,
      tapsWire: tapsWire,
      tapsAgentWire: tapsAgentWire,
      tracer: tracer,
      commandProviders: commandProviders,
      runClock: runClock,
      mailOnlyAnswerLimit: mailOnlyAnswerLimit,
      hookVisitors: hookVisitors,
      secretStore: secretStore,
      hostTools: hostTools,
      sessionToolFactories: sessionToolFactories,
      inlineSettleGrace: inlineSettleGrace,
      sessionShareHost: sessionShareHost,
      importRoots: importRoots,
      ruleJudgeModel: ruleJudgeModel,
      wire: wire,
      resolvesRequests: resolvesRequests)
  }

  /// Wires an agent over `loader`, completes `initialize`, and opens
  /// one session. The config-options suite injects a per-slot loader
  /// here; the plain `make(script:label:)` builds the shared scripted
  /// loader.
  ///
  /// - Parameters:
  ///   - loader: The model loader the agent resolves against.
  ///   - configuration: The agent configuration whose `profile` section
  ///     the agent resolves. The in-code default by default, whose
  ///     `standard` and `flash` slots share one container. A suite whose
  ///     loader plays a different script on each slot gives
  ///     ``distinctFlashConfiguration``.
  ///   - label: The directory label of the calling suite, so a
  ///     leftover directory says where it came from.
  ///   - capabilities: The client capabilities `initialize` announces.
  ///     The default is the driver's full advertisement; an
  ///     elicitation-gate suite passes a reduced set.
  ///   - workingDirectory: The session working directory to open the
  ///     session in, or `nil` to make a fresh one. A suite passes a
  ///     pre-made directory when the script embeds its path.
  ///   - projectConfigYAML: The project `config.yaml` to write under
  ///     `<cwd>/.<name>/` before `session/new`, or `nil` for none.
  ///   - userConfigYAML: The user `config.yaml` to write in the user layer,
  ///     or `nil` to write none.
  ///   - mcpServers: The client's per-session MCP servers to pass in
  ///     `session/new`, or `nil` for none.
  ///   - additionalDirectories: The `session/new` additional roots, or
  ///     `nil` for none.
  ///   - tapsWire: Whether the harness stands a `WireTap` on the
  ///     client end, so a proof can read the raw line order. Only the
  ///     prompt order proof needs it.
  ///   - tapsAgentWire: Whether the harness stands a `WireTap` on the
  ///     agent end, so a proof can read what the client sent. Only the
  ///     cli-plan.md §5.9 cancel proof needs it.
  ///   - tracer: The tracer of each Router session, or `nil` to read
  ///     `InstrumentationSystem.tracer` at call time.
  ///   - commandProviders: The command providers that the agent gets
  ///     before `session/new`, so the session has their commands.
  ///   - runClock: The clock of the runs of the session, or `nil` for the
  ///     real clock. A test that drives the run grace gives a
  ///     `ManualRunClock`.
  ///   - mailOnlyAnswerLimit: The `mailOnlyAnswerLimit` of each session of
  ///     the agent, or `nil` for the Router default.
  ///   - hookVisitors: The hook visitors that the agent gets before
  ///     `session/new`, so they get the `SessionStart` of the session.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference of the configuration. The default is an empty
  ///     in-memory store.
  ///   - hostTools: The tools that the agent mounts in each session after
  ///     its own tools, registered before `session/new`.
  ///   - sessionToolFactories: The factories of tools for each session,
  ///     registered before `session/new`, as a host gives them to
  ///     `ComposedAgent.compose`.
  ///   - inlineSettleGrace: How long a tool call waits for its run inline
  ///     before the run goes to the background. A test of a background run
  ///     gives `0`, so each run goes to the background at once.
  ///   - sessionShareHost: The share calls of the host, or `nil` (the
  ///     default) for an agent with no sharer. A test of the share of a
  ///     session gives fake calls here.
  ///   - importRoots: The folder of each source agent whose sessions the
  ///     importer lists. None by default. A test of the import gives fixture
  ///     roots here.
  ///   - ruleJudgeModel: The model of the judge of the rules. The default,
  ///     `NoMatchRuleJudgeModel`, says that no rule applies. A test of the
  ///     rules gives its own judge (``ScriptedRuleJudge``), or `nil` for the
  ///     decision slot of the stub profile, which cannot decide.
  ///   - wire: The transport pair of the connection. The in-process pair
  ///     by default. A test that must stop a frame of the agent gives a
  ///     pair whose agent end keeps it back.
  ///   - resolvesRequests: `true` when the test answers each permission request and each
  ///     elicitation of the agent. With `false` the client refuses such a request at once
  ///     (``RecordingClient``).
  ///   - mcpHTTPConfiguration: Changes the session configuration of each http MCP server, for
  ///     example to route it to an in-process loopback. `nil` changes nothing.
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction or the handshake throws.
  static func make(
    loader: any ModelLoader,
    configuration: AgentConfiguration = StubProfileConfiguration.configuration,
    label: String,
    capabilities: ClientCapabilities = ACPClient.advertisedCapabilities,
    workingDirectory: URL? = nil,
    projectConfigYAML: String? = nil,
    userConfigYAML: String? = nil,
    mcpServers: [MCPServer]? = nil,
    additionalDirectories: [AbsolutePath]? = nil,
    tapsWire: Bool = false,
    tapsAgentWire: Bool = false,
    tracer: (any Tracer)? = nil,
    commandProviders: [any SlashCommandProviding] = [],
    runClock: (any RunClock)? = nil,
    mailOnlyAnswerLimit: Int? = nil,
    hookVisitors: [any HookVisitor] = [],
    secretStore: any SecretStore = InMemorySecretStore(),
    hostTools: [any FoundationModels.Tool] = [],
    sessionToolFactories: [SessionToolFactory] = [],
    inlineSettleGrace: TimeInterval = CatalogContext.defaultInlineSettleGrace,
    sessionShareHost: SessionShareHost? = nil,
    importRoots: [ImportSourceAgent: URL] = [:],
    ruleJudgeModel: (any DecisionModel)? = NoMatchRuleJudgeModel(),
    wire: HarnessWire = .makeInMemory(),
    resolvesRequests: Bool = false,
    mcpHTTPConfiguration: MCPComposition.HTTPConfiguration? = nil
  ) async throws -> ScriptedPromptFixture {
    let userDirectory = makeResolvedDirectory(label: "\(label)-user")
    let cwd = workingDirectory ?? makeResolvedDirectory(label: "\(label)-repo")
    if let projectConfigYAML {
      try writeProjectConfig(yaml: projectConfigYAML, under: cwd)
    }
    if let userConfigYAML {
      try ConfigFileFixture.write(userConfigYAML, in: userDirectory)
    }
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(label)-cache"),
      recordingsDirectory: makeResolvedDirectory(label: "\(label)-recordings"),
      userDirectory: userDirectory,
      loader: loader,
      configuration: configuration,
      tracer: tracer,
      inlineSettleGrace: inlineSettleGrace,
      secretStore: secretStore,
      sessionShareHost: sessionShareHost,
      importRoots: importRoots,
      ruleJudgeModel: ruleJudgeModel
    ) { router in
      if let runClock {
        await router.useRunClock(runClock)
      }
    }
    await agent.registerCommandProviders(commandProviders)
    await agent.registerHookVisitors(hookVisitors)
    await agent.registerHostTools(hostTools)
    try await agent.registerSessionToolFactories(sessionToolFactories)
    if let mailOnlyAnswerLimit {
      await agent.useMailOnlyAnswerLimit(mailOnlyAnswerLimit)
    }
    if let mcpHTTPConfiguration {
      await agent.useMCPHTTPConfiguration(mcpHTTPConfiguration)
    }
    let harness = await AgentClientHarness.makeRecording(
      agent: agent, tapsWire: tapsWire, tapsAgentWire: tapsAgentWire, wire: wire,
      resolvesRequests: resolvesRequests)
    // The model must send `initialize` itself: it keeps the agent
    // capabilities, and `newSession(_:)` sends MCP servers and
    // additional directories only when the agent advertises them.
    _ = try await harness.client.initialize(
      AgentClientHarness.makeInitializeRequest(capabilities: capabilities))
    let session = try await harness.client.newSession(
      NewSessionRequest(
        cwd: AbsolutePath(rawValue: cwd.path),
        additionalDirectories: additionalDirectories,
        mcpServers: mcpServers))
    let (sessionId, configOptions) = await MainActor.run {
      (session.sessionId, session.configOptions)
    }
    let collector = try #require(harness.collector)
    return ScriptedPromptFixture(
      harness: harness, collector: collector, sessionId: sessionId, session: session, cwd: cwd,
      newSessionConfigOptions: configOptions)
  }

  /// An agent configuration whose `flash` slot names a model of its own.
  ///
  /// The default `flash` slot names the `standard` model, and Router then
  /// shares one container between the two slots: the loader makes the
  /// container of the `standard` slot only, and a call on the `flash` slot
  /// runs on it. A suite whose loader plays a different script on each slot
  /// gives this configuration, so each slot loads its own container. The
  /// project layer cannot do it: the agent resolves its profile once, at
  /// construction, before any session reads its project layer.
  static let distinctFlashConfiguration: AgentConfiguration = {
    var configuration = StubProfileConfiguration.configuration
    configuration.setTestSlot(\.flash, ["mlx-community/Qwen3-4B-4bit"])
    return configuration
  }()

  /// Writes `yaml` as the project-layer `config.yaml` of `cwd`, the
  /// file the session's configuration load reads. The project layer
  /// resolves for each session, from the session working directory.
  ///
  /// - Parameters:
  ///   - yaml: The configuration document to write.
  ///   - cwd: The session working directory the dotfolder roots at.
  /// - Throws: The directory-creation or write error.
  static func writeProjectConfig(yaml: String, under cwd: URL) throws {
    try ConfigFileFixture.write(
      yaml,
      in: cwd.appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true))
  }

  // MARK: - Script builders

  /// The name of the code-mode session tool a scripted tool prompt invokes.
  static let runCodeToolName = "runCode"

  /// The script of one tool prompt: `runCode` with `code`, then the end.
  ///
  /// A snippet that settles inside the inline grace of `runCode` answers
  /// in the `runCode` call itself. A longer run comes back as mail when
  /// it comes back, and the script waits for nothing.
  ///
  /// - Parameter code: The snippet the prompt runs.
  /// - Returns: The script.
  /// - Throws: The arguments-encoding error.
  static func makeToolPromptScript(code: String) throws -> [ScriptedPassStep] {
    [try makeRunCodeCall(code: code), .endPass]
  }

  /// The script of a tool prompt whose `runCode` call plays only on the
  /// pass of the caller prompt that contains `marker`. Each other pass
  /// plays no output.
  ///
  /// An elicitation answer is mail to the session, and that mail starts
  /// an answer of its own (`mailbox.md`, section 5). Each pass plays the
  /// same script, so with ``makeToolPromptScript(code:)`` the answer of
  /// that mail would run the eliciting call again, with no end.
  ///
  /// - Parameters:
  ///   - code: The snippet the call runs.
  ///   - marker: A text that only the caller prompt contains.
  /// - Returns: The script.
  /// - Throws: The arguments-encoding error.
  static func makeToolPromptScript(code: String, onPromptContaining marker: String) throws
    -> [ScriptedPassStep]
  {
    [.onPrompt(containing: marker, play: try makeToolPromptScript(code: code)), .endPass]
  }

  /// The step of one `runCode` call with `code`.
  ///
  /// - Parameter code: The snippet the call runs.
  /// - Returns: The tool-call step.
  /// - Throws: The arguments-encoding error.
  static func makeRunCodeCall(code: String) throws -> ScriptedPassStep {
    let arguments = String(decoding: try JSONEncoder().encode(["code": code]), as: UTF8.self)
    return .toolCall(name: runCodeToolName, argumentsJSON: arguments)
  }

  /// Switches the session of this fixture to `slot` over the wire with
  /// `session/set_config_option`.
  ///
  /// - Parameters:
  ///   - slot: The slot to select. The default is the flash slot.
  ///   - drainingHooks: Whether to drain the hook dispatcher of the agent
  ///     after the switch, so a reader of the hook events sees the
  ///     `SessionEnd` and the `SessionStart` of the switch.
  /// - Throws: Whatever `session/set_config_option` throws.
  func switchModelSlot(to slot: ModelSlot = .flash, drainingHooks: Bool = false) async throws {
    _ = try await harness.connection.setSessionConfigOption(
      SetSessionConfigOptionRequest(
        configId: ConfigOptions.modelOptionId, sessionId: sessionId,
        value: .id(SessionConfigValueId(rawValue: slot.rawValue))))
    if drainingHooks {
      await harness.agent.hooks.dispatcher.drain()
    }
  }

  // MARK: - Waits

  /// Waits until `condition` accepts the collected sequence, then returns
  /// that sequence. Each append to the collector checks the condition
  /// again, so the wait uses no clock and no poll.
  ///
  /// - Parameters:
  ///   - collector: The collector to watch.
  ///   - label: What the wait is for, named in the error of a cancelled
  ///     wait.
  ///   - condition: The acceptance test over the collected sequence.
  /// - Returns: The first accepted sequence.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled
  ///   first.
  static func waitForUpdates(
    of collector: UpdateCollector,
    toReach label: String,
    _ condition: @escaping @Sendable ([UpdateSessionNotification]) -> Bool
  ) async throws -> [UpdateSessionNotification] {
    try await collector.wait(for: label, until: condition)
  }

  /// Waits until `condition` accepts the collected sequence, for an update
  /// that comes before the run settles, then returns that sequence.
  ///
  /// The wait also ends on the failure event of test rule T1: the run
  /// settled. The wait counts the idle state updates at its start. A new
  /// idle state update is the settle of the run. When the run settled
  /// and `condition` does not accept the sequence, the wait throws.
  ///
  /// Use this wait only for an update that the run sends before its idle
  /// state update. Some updates come after the idle, for example a config
  /// option update or the retained history. For those, use
  /// ``waitForUpdates(of:toReach:_:)``.
  ///
  /// - Parameters:
  ///   - collector: The collector to watch.
  ///   - label: What the wait is for, named in the error of the wait.
  ///   - condition: The acceptance test over the collected sequence.
  /// - Returns: The first accepted sequence.
  /// - Throws: ``WaitEndedOnFailure`` when the run settled first, and
  ///   ``ConditionWaitCancelled`` when the test is cancelled first.
  static func waitForUpdatesBeforeSettle(
    of collector: UpdateCollector,
    toReach label: String,
    _ condition: @escaping @Sendable ([UpdateSessionNotification]) -> Bool
  ) async throws -> [UpdateSessionNotification] {
    let baseline = idleCount(in: await collector.updates)
    let updates = try await collector.wait(for: label) { updates in
      condition(updates) || idleCount(in: updates) > baseline
    }
    guard condition(updates) else {
      throw WaitEndedOnFailure(
        condition: label, event: "the run settled", trace: stateTrace(of: updates))
    }
    return updates
  }

  /// One line for each state update and each tool call update of `updates`, in order, with its
  /// position: the trace of a wait that ended at the settle of the run (card
  /// 01M8YAYP7JW877Q3ZKA6FTMAY7). A failure that does not come again then shows which idle
  /// ended the wait.
  ///
  /// - Parameter updates: The collected updates.
  /// - Returns: The trace.
  static func stateTrace(of updates: [UpdateSessionNotification]) -> String {
    updates.enumerated().compactMap { index, notification -> String? in
      switch notification.update {
      case .stateUpdate, .toolCallUpdate:
        return "  \(index) \(notification.sessionId.rawValue): \(notification.update)"
      default:
        return nil
      }
    }.joined(separator: "\n")
  }

  /// Waits until the collector holds `count` idle state updates.
  ///
  /// - Parameters:
  ///   - collector: The collector to watch.
  ///   - count: The number of prompt ends to wait for.
  /// - Returns: The collected sequence.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled
  ///   first.
  static func waitForIdle(
    _ collector: UpdateCollector, count: Int = 1
  ) async throws -> [UpdateSessionNotification] {
    try await waitForUpdates(of: collector, toReach: "\(count) idle update(s)") { updates in
      idleCount(in: updates) >= count
    }
  }

  /// Waits until the prompt is idle and the agent text of the updates is `text`, the text that the
  /// run plays after a question was answered.
  ///
  /// A call that opens a question answers pending at once, so the first `idle` comes before the
  /// answer. The answer reaches the pass as mail, and a second run plays the steps after the
  /// question. A second `idle` ends the wait too, so a text that never comes fails the check of the
  /// caller at once, and a wrong order cannot hang the test.
  ///
  /// - Parameters:
  ///   - collector: The collector to watch.
  ///   - text: The agent text that the run plays after the answer.
  /// - Returns: The collected sequence.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  static func waitForIdle(
    _ collector: UpdateCollector, afterTheText text: String
  ) async throws -> [UpdateSessionNotification] {
    try await waitForUpdates(
      of: collector, toReach: "an idle update and the text \"\(text)\""
    ) { updates in
      let idles = idleCount(in: updates)
      return idles >= 2 || (idles >= 1 && agentText(in: updates) == text)
    }
  }

  /// Waits until the prompt is idle and the output of a tool call holds `text`: the result of an
  /// answered question has arrived.
  ///
  /// An answered question reaches the pass as mail, and the run that plays its result comes after
  /// the `idle` that ends the prompt, so the first `idle` does not say the answer was played. A
  /// test that reads what the answer did waits here, not for the first `idle`.
  ///
  /// - Parameters:
  ///   - collector: The collector of the updates.
  ///   - text: The text of the result, without whitespace (for example
  ///     ``ElicitationWait/acceptedActionText``).
  /// - Returns: The collected sequence.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  static func waitForIdle(
    _ collector: UpdateCollector, afterTheToolText text: String
  ) async throws -> [UpdateSessionNotification] {
    try await waitForUpdates(
      of: collector, toReach: "an idle update and the tool output \"\(text)\""
    ) { updates in
      hasIdleAndToolText(updates, text)
    }
  }

  /// Whether the updates hold an `idle` and a tool call output with `text`.
  ///
  /// - Parameters:
  ///   - updates: The updates.
  ///   - text: The text, without whitespace.
  /// - Returns: Whether both are there.
  static func hasIdleAndToolText(_ updates: [UpdateSessionNotification], _ text: String) -> Bool {
    idleCount(in: updates) >= 1
      && SkillsLibraryTests.toolCallText(in: updates).filter { !$0.isWhitespace }.contains(text)
  }

  /// Waits for the running state update that starts a prompt.
  ///
  /// The running update always comes before the idle update of its run,
  /// so the wait also ends when the run settles (test rule T1).
  ///
  /// - Parameter collector: The collector to watch.
  /// - Throws: ``WaitEndedOnFailure`` when the run settled first, and
  ///   ``ConditionWaitCancelled`` when the test is cancelled first.
  static func waitForRunning(_ collector: UpdateCollector) async throws {
    _ = try await waitForUpdatesBeforeSettle(of: collector, toReach: "a running update") {
      updates in
      updates.contains { notification in
        if case .stateUpdate(.running) = notification.update { return true }
        return false
      }
    }
  }

  /// Waits until the session has no open prompt and the end work of its
  /// last prompt is done (``RoutedACPAgent/awaitPromptsFinished(of:)``).
  ///
  /// The idle update goes out before the end work of the prompt: the
  /// write of the retained history and the reconcile of the config
  /// options. A reader of the session table or of the history file waits
  /// here after the idle. The end work resumes the wait, so it uses no
  /// clock.
  ///
  /// - Parameters:
  ///   - agent: The agent under test.
  ///   - sessionId: The session to watch.
  static func waitForPromptsFinished(_ agent: RoutedACPAgent, _ sessionId: SessionId) async {
    await agent.awaitPromptsFinished(of: sessionId)
  }

  /// One prompt that ran to its end with
  /// ``runPrompt(_:through:count:whileRunning:)``.
  struct PromptRun {
    /// The prompt response, which names the user message.
    let response: PromptResponse

    /// The collected sequence at the idle wait, from the start of the
    /// connection.
    let updates: [UpdateSessionNotification]
  }

  /// Sends one prompt in the session of `fixture` over the wire, and waits
  /// until the prompt and its end work are done.
  ///
  /// - Parameters:
  ///   - fixture: The wired fixture.
  ///   - text: The prompt text.
  ///   - count: The number of idle updates that the collector holds after
  ///     this prompt.
  ///   - whileRunning: The work of the client while the prompt runs.
  /// - Returns: The response and the collected sequence.
  /// - Throws: Whatever the prompt, `whileRunning` or a wait throws.
  @discardableResult
  static func runPrompt(
    on fixture: ScriptedPromptFixture, text: String, count: Int = 1,
    whileRunning: () async throws -> Void = {}
  ) async throws -> PromptRun {
    try await runPrompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: text),
      through: fixture.harness, count: count, whileRunning: whileRunning)
  }

  /// Sends `request` over the wire and waits until the prompt and its end
  /// work are done. Then it drains the hook dispatcher of the agent, so
  /// each post event and each snapshot of the prompt is complete.
  ///
  /// This is the one send, idle-wait and prompts-finished sequence of the
  /// suites. A suite reads its own text from the returned updates.
  ///
  /// - Parameters:
  ///   - request: The prompt request. Its session is the session to watch.
  ///   - harness: The recording harness of the agent.
  ///   - count: The number of idle updates that the collector holds after
  ///     this prompt. The collector counts each session on the wire.
  ///   - whileRunning: The work of the client while the prompt runs.
  /// - Returns: The response and the collected sequence.
  /// - Throws: Whatever the prompt, `whileRunning` or a wait throws, or a
  ///   failed requirement when the harness records no updates.
  @discardableResult
  static func runPrompt(
    _ request: PromptRequest, through harness: AgentClientHarness, count: Int = 1,
    whileRunning: () async throws -> Void = {}
  ) async throws -> PromptRun {
    let collector = try #require(harness.collector)
    let response = try await harness.connection.prompt(request)
    try await whileRunning()
    let updates = try await waitForIdle(collector, count: count)
    await waitForPromptsFinished(harness.agent, request.sessionId)
    await harness.agent.hooks.dispatcher.drain()
    return PromptRun(response: response, updates: updates)
  }

  /// Waits until the session model applied the idle state update that
  /// ends a prompt.
  ///
  /// The collector and the session model read the same updates on two
  /// paths: the collector gets each one from the served `Client`, and
  /// the model reads its own subscription. When the collector holds the
  /// idle update, the model can still be behind. The agent sends the
  /// idle update last in a prompt, so after the model applied it, the
  /// model holds each earlier update of the prompt. A reader of
  /// ``session`` waits here first. Each change of the model ends one
  /// observation, so the wait uses no clock and no poll.
  ///
  /// The wait also ends when the session closes (test rule T1). When the
  /// session closed and the model does not show the idle state, the wait
  /// throws.
  ///
  /// - Throws: ``WaitEndedOnFailure`` when the session closed first, and
  ///   ``ConditionWaitCancelled`` when the test is cancelled first.
  func waitForSessionModelIdle() async throws {
    let condition = "the session model applied the idle state update"
    try await ObservedValue.wait(for: condition) { [session] in
      Self.isIdle(session.agentState) || session.isClosed
    }
    if await !Self.isIdle(session.agentState) {
      throw WaitEndedOnFailure(condition: condition, event: "the session closed")
    }
  }

  /// Whether `state` is the idle state.
  ///
  /// - Parameter state: The state of the agent that a session model shows.
  /// - Returns: `true` for the idle state.
  static func isIdle(_ state: StateUpdate?) -> Bool {
    guard case .idle = state else { return false }
    return true
  }

  // MARK: - Readers

  /// The agent message text of a collected sequence, one item for each
  /// `agent_message_chunk`, in arrival order. A suite that asks about
  /// one chunk reads this; a suite that asks about the whole message
  /// reads ``agentText(in:)``.
  ///
  /// - Parameter updates: The collected notifications.
  /// - Returns: The chunk texts.
  static func agentChunkTexts(in updates: [UpdateSessionNotification]) -> [String] {
    updates.compactMap { notification in
      if case .agentMessageChunk(let chunk) = notification.update,
        case .text(let content) = chunk.content
      {
        return content.text
      }
      return nil
    }
  }

  /// The agent message text of a collected sequence: the text of each
  /// `agent_message_chunk`, joined in arrival order.
  ///
  /// - Parameter updates: The collected notifications.
  /// - Returns: The agent text.
  static func agentText(in updates: [UpdateSessionNotification]) -> String {
    agentChunkTexts(in: updates).joined()
  }

  /// The number of idle state updates in the sequence.
  ///
  /// - Parameter updates: The collected notifications.
  /// - Returns: The count.
  static func idleCount(in updates: [UpdateSessionNotification]) -> Int {
    updates.count { notification in
      if case .stateUpdate(.idle) = notification.update { return true }
      return false
    }
  }

  /// The number of idle state updates in a raw update sequence.
  ///
  /// - Parameter updates: The recorded raw updates.
  /// - Returns: The count.
  static func idleCount(in updates: [SessionUpdate]) -> Int {
    updates.count { update in
      if case .stateUpdate(.idle) = update { return true }
      return false
    }
  }

  /// The stop reason of the first idle state update, or `nil`.
  ///
  /// - Parameter updates: The collected notifications.
  /// - Returns: The stop reason, or `nil` when no idle arrived.
  static func idleStopReason(in updates: [UpdateSessionNotification]) -> StopReason? {
    for notification in updates {
      if case .stateUpdate(.idle(let idle)) = notification.update {
        return idle.stopReason
      }
    }
    return nil
  }

  /// The stop reason of the first idle state update in a raw update
  /// sequence, or `nil`.
  ///
  /// - Parameter updates: The recorded raw updates.
  /// - Returns: The stop reason, or `nil` when no idle arrived.
  static func idleStopReason(in updates: [SessionUpdate]) -> StopReason? {
    for update in updates {
      if case .stateUpdate(.idle(let idle)) = update {
        return idle.stopReason
      }
    }
    return nil
  }
}
