import FolderWatch
import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import FoundationModelsRouter
import Logging
import Testing

@testable import FoundationModelsACPAgent

/// The measurement of the open file descriptors of each part of the agent (card ^2x6wdc2): the
/// base of the agent, one session, one stdio MCP server, one shell command, one code index, and
/// one folder watch. Each step takes a ``DescriptorCensus`` of this process before and after the
/// part starts, and logs the change with a `Logger`. The report gives the macOS default soft
/// `RLIMIT_NOFILE` of 256 a number for each part, so a reader can see how many parts fit in it.
///
/// Each case uses the real code path of its part: the stub agent of the unit tests
/// (``AgentClientHarness/makeInitializedAgent(label:)``) and its `session/new`, and the session
/// tool surface of ``ToolCatalog/sessionSurface(context:skills:agentRegistry:)`` with one section
/// on.
///
/// Each step first waits for the completion signal of its part: the return of
/// `initialize`, `session/new` and `session/close`, the return of the surface (its MCP server is
/// connected), the open of the write end of the pipe (the shell command reads it), the end of
/// the execute call, `waitForFirstIndexPass()`, the return of `watch(_:)`, and the await of each
/// `shutdown()` and `stop()`. Then ``DescriptorCensus/settled(by:)`` polls only for the work
/// that goes on after that signal (``SettlePolicy/leftoverWork``). A count that does not settle
/// is marked "NOT SETTLED" in the report.
///
/// The suite is serialized: a census counts each descriptor of the process, so a case that runs
/// beside another case counts the parts of both. Run it alone:
///
/// ```
/// swift test --package-path Benchmarks --filter DescriptorCountMeasurementTests
/// ```
///
/// This suite is in the `Benchmarks` package, which the root manifest and the CI do not name.
@Suite(.serialized) struct DescriptorCountMeasurementTests {
  // MARK: - Constants

  /// The log of the report. Its handler writes each line to the standard error of the test
  /// run, with no bootstrap of the logging system of the process.
  private static let logger = Logger(label: "DescriptorCountMeasurement") {
    StreamLogHandler.standardError(label: $0)
  }

  /// The prefix of the throwaway folders of the suite.
  private static let label = "DescriptorCountMeasurementTests"

  /// The surface path of the shell execute verb.
  private static let shellExecutePath = "shell.execute"

  /// The name of the stdio MCP server of the measurement.
  private static let mcpServerName = "measured"

  /// The arguments that start the `mcp-test-server` executable in its echo mode.
  private static let mcpServerArguments = ["--mode", "echo"]

  /// The name of the named pipe that holds the shell command of the measurement open.
  private static let pipeName = "hold"

  /// The name of the source file that the first pass of the code index reads.
  private static let sourceFileName = "Answer.swift"

  /// The text of ``sourceFileName``.
  private static let sourceText = "func answer() -> Int { 42 }\n"

  // MARK: - The report

  /// The mark of a step whose census before or after did not settle.
  private static let notSettledMark = "NOT SETTLED"

  /// Logs the change of the descriptors over one step, with the read count of each wait. A
  /// step whose census before or after did not settle gets the mark ``notSettledMark``.
  ///
  /// - Parameters:
  ///   - step: The name of the step.
  ///   - before: The census before the step.
  ///   - after: The census after the step.
  private static func report(_ step: String, from before: SettledCensus, to after: SettledCensus) {
    let mark = before.isSettled && after.isSettled ? "" : " \(notSettledMark)"
    let line =
      "\(step): \(after.census.change(since: before.census)) (open now: \(after.total); "
      + "reads: \(before.readCount), \(after.readCount))\(mark)"
    logger.info("\(line)")
  }

  // MARK: - The session surface

  /// The configuration of a session surface that starts no part: each section that holds a
  /// descriptor is off, and no marketplace is fetched. A case turns one section on.
  private static var quietConfiguration: AgentConfiguration {
    var configuration = AgentConfiguration.withoutMarketplaces
    configuration.tools.files = .disabled
    configuration.tools.shell = .disabled
    configuration.tools.codeContext = .disabled
    configuration.tools.mcp = .enabled(servers: [])
    return configuration
  }

  /// What each surface of a case shares: the resolved stub profile and the settings folders.
  /// A case makes them before its first census, so the census counts the surface only.
  private struct SurfaceParts {
    /// The resolved stub profile.
    let profile: LanguageModelProfile

    /// The settings folders.
    let settingsFolders: SettingsFolders

    /// Makes the shared parts.
    ///
    /// - Returns: The parts.
    /// - Throws: What the profile resolve or the settings folders throw.
    static func make() async throws -> SurfaceParts {
      SurfaceParts(
        profile: try await makeStubProfile(
          cacheDirectory: makeResolvedDirectory(label: "\(label)-cache")),
        settingsFolders: try SettingsFoldersFixture.make(label: label))
    }

    /// Composes the tool surface of one session in `workingDirectory`, over
    /// ``DescriptorCountMeasurementTests/quietConfiguration`` changed by `configure`.
    ///
    /// - Parameters:
    ///   - workingDirectory: The working directory of the session.
    ///   - configure: The change that turns one section on.
    /// - Returns: The surface.
    /// - Throws: What the composition throws.
    func surface(
      in workingDirectory: URL, configure: (inout AgentConfiguration) throws -> Void = { _ in }
    ) async throws -> SessionSurface {
      var configuration = quietConfiguration
      try configure(&configuration)
      return try await ToolCatalog.sessionSurface(
        context: CatalogContext(
          workingDirectory: workingDirectory, configuration: configuration, profile: profile,
          settingsFolders: settingsFolders, mode: .open, environment: [:],
          agentConflictVersions: InertConflictVersionSource()))
    }
  }

  // MARK: - The base and the sessions

  /// The base of an agent, its first session, and one more session: an open session holds
  /// descriptors of its own. The report also gives the change at the close of the second
  /// session.
  @Test func measureTheBaseOfTheAgentAndOneSession() async throws {
    let start = try await DescriptorCensus.settled()
    let agent = try await AgentClientHarness.makeInitializedAgent(label: Self.label)
    let base = try await DescriptorCensus.settled()
    Self.report("the base of the agent (construction and initialize)", from: start, to: base)

    _ = try await agent.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "\(Self.label)-first")))
    let oneSession = try await DescriptorCensus.settled()
    Self.report("the first session (session/new)", from: base, to: oneSession)

    let second = try await agent.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "\(Self.label)-second")))
    let twoSessions = try await DescriptorCensus.settled()
    Self.report("one more session (session/new)", from: oneSession, to: twoSessions)

    _ = try await agent.closeSession(CloseSessionRequest(sessionId: second.sessionId))
    let closed = try await DescriptorCensus.settled()
    Self.report("the close of the second session", from: twoSessions, to: closed)
    await agent.shutdown()

    #expect(twoSessions.total > oneSession.total)
  }

  // MARK: - The stdio MCP server

  /// One stdio MCP server holds pipes to its process while it is connected, and its shutdown
  /// gives them back.
  @Test func measureOneStdioMCPServer() async throws {
    let parts = try await SurfaceParts.make()
    let command = try BuiltProductLocator.mcpTestServerURL().path
    let start = try await DescriptorCensus.settled()
    let quiet = try await parts.surface(in: makeResolvedDirectory(label: "\(Self.label)-quiet"))
    let afterQuiet = try await DescriptorCensus.settled()
    Self.report("a session surface with no part on", from: start, to: afterQuiet)

    let connected = try await parts.surface(in: makeResolvedDirectory(label: "\(Self.label)-mcp")) {
      $0.tools.mcp = .enabled(servers: [
        MCPServerConfiguration(
          name: Self.mcpServerName,
          transport: .stdio(command: command, args: Self.mcpServerArguments, env: [:]))
      ])
    }
    let afterServer = try await DescriptorCensus.settled()
    Self.report("one stdio MCP server (connected)", from: afterQuiet, to: afterServer)

    await connected.shutdown()
    let afterShutdown = try await DescriptorCensus.settled()
    Self.report("the shutdown of the stdio MCP server", from: afterServer, to: afterShutdown)
    await quiet.shutdown()

    #expect(afterServer.count(of: .pipe) > afterQuiet.count(of: .pipe))
  }

  // MARK: - The shell command

  /// One running shell command holds descriptors to its process, and gives them back when it
  /// ends. The command reads a named pipe, so it runs until the case closes the write end.
  @Test func measureOneShellCommand() async throws {
    let parts = try await SurfaceParts.make()
    let folder = makeResolvedDirectory(label: "\(Self.label)-shell")
    let pipe = folder.appendingPathComponent(Self.pipeName)
    try BlockingFIFO.makePipe(at: pipe)
    let start = try await DescriptorCensus.settled()
    let surface = try await parts.surface(in: folder) {
      $0.tools.shell = .enabled(
        ShellToolOptions(storeDirectory: makeResolvedDirectory(label: "\(Self.label)-store")))
    }
    let afterSection = try await DescriptorCensus.settled()
    Self.report(
      "the shell section of a session surface (no command)", from: start, to: afterSection)

    let execute = try Self.shellExecuteTool(of: surface)
    let arguments = try Self.shellArgumentsJSON(command: "cat \(pipe.path)", in: folder)
    async let run = ToolInvoker.invoke(execute, content: try GeneratedContent(json: arguments))
    let writeEnd = try await BlockingFIFO.openWriteEnd(at: pipe)
    let running = try await DescriptorCensus.settled()
    Self.report(
      "one running shell command (the count holds 1 write end of the case)", from: afterSection,
      to: running)

    try writeEnd.close()
    _ = try await run
    let ended = try await DescriptorCensus.settled()
    Self.report(
      "the end of the shell command and the close of the write end", from: running, to: ended)
    await surface.shutdown()

    #expect(ended.total < running.total)
  }

  /// The shell execute verb of `surface`.
  ///
  /// - Parameter surface: A session surface with the shell section on.
  /// - Returns: The verb.
  /// - Throws: When the surface has no `runCode` tool or no execute verb.
  private static func shellExecuteTool(of surface: SessionSurface) throws -> any FoundationModels
    .Tool
  {
    let runCode = try #require(surface.tools.compactMap { $0 as? MultiTool }.first)
    return try #require(runCode.currentRegistry.tools[shellExecutePath])
  }

  /// The JSON arguments of one shell execute call.
  ///
  /// - Parameters:
  ///   - command: The shell command.
  ///   - folder: The working directory of the command.
  /// - Returns: The arguments as JSON text.
  /// - Throws: What the encode throws.
  private static func shellArgumentsJSON(command: String, in folder: URL) throws -> String {
    let arguments = ["command": command, "workingDirectory": folder.path]
    return String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
  }

  // MARK: - The code index

  /// One code index holds its database files after its first index pass.
  @Test func measureOneCodeIndex() async throws {
    let parts = try await SurfaceParts.make()
    let folder = makeResolvedDirectory(label: "\(Self.label)-index")
    try Self.sourceText.write(
      to: folder.appendingPathComponent(Self.sourceFileName), atomically: true, encoding: .utf8)
    let start = try await DescriptorCensus.settled()
    let surface = try await parts.surface(in: folder) {
      $0.tools.codeContext = .enabled(
        CodeContextToolOptions(autoInstall: false, semanticSearch: false))
    }
    let lease = try #require(surface.codeContextLease)
    await lease.context.waitForFirstIndexPass()
    let indexed = try await DescriptorCensus.settled()
    Self.report(
      "one code index (\(Self.sourceFileName), first index pass done, no language server install)",
      from: start, to: indexed)

    await surface.shutdown()
    let stopped = try await DescriptorCensus.settled()
    Self.report("the stop of the code index", from: indexed, to: stopped)

    #expect(indexed.count(of: .vnode) > start.count(of: .vnode))
  }

  // MARK: - The folder watch

  /// The first watch of a watcher starts its FSEvents stream, and one more folder joins that
  /// stream. The stop of both watches gives back each descriptor that the watches took.
  @Test func measureOneFolderWatch() async throws {
    let watcher = FolderWatcher()
    let first = makeResolvedDirectory(label: "\(Self.label)-watch-first")
    let second = makeResolvedDirectory(label: "\(Self.label)-watch-second")
    let start = try await DescriptorCensus.settled()
    let firstWatch = try await watcher.watch(first)
    let oneWatch = try await DescriptorCensus.settled()
    Self.report("the first watch of a watcher (one FSEvents stream)", from: start, to: oneWatch)

    let secondWatch = try await watcher.watch(second)
    let twoWatches = try await DescriptorCensus.settled()
    Self.report("one more watched folder on the same watcher", from: oneWatch, to: twoWatches)

    await secondWatch.stop()
    await firstWatch.stop()
    let stopped = try await DescriptorCensus.settled()
    Self.report("the stop of both watches", from: twoWatches, to: stopped)

    #expect(stopped.total <= start.total)
  }
}
