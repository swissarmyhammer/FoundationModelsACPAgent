import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsCodeContext
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The sessions of one working directory share one code context (task
/// ^sxgcjds): each session surface leases the context of its working
/// directory, the close of a session gives its lease back, and the last
/// close stops the context. The index of the context is in the local root of
/// the home, never in the working directory.
@Suite struct CodeContextSharingTests {
  /// The name of the index folder that the code context makes in its root
  /// when the host gives it no index folder.
  private static let rootIndexFolderName = ".code-context"

  /// The projects folder of the local root of a home.
  private static let projectsFolderName = "projects"

  /// The index folder of one project in its state folder.
  private static let indexFolderName = "code-context"

  /// The database file of an index.
  private static let indexDatabaseName = "kit.db"

  /// A source file that the first index pass reads and embeds.
  private static let sourceFileName = "Answer.swift"

  /// The text of ``sourceFileName``.
  private static let sourceText = "func answer() -> Int { 42 }\n"

  /// What the sessions of one agent share: the resolved profile, whose
  /// embedding slot is the embedder of each code context, and the settings
  /// folders, whose home holds each index.
  private struct Agent {
    /// The resolved profile of the agent.
    let profile: LanguageModelProfile

    /// The settings folders of the agent.
    let settingsFolders: SettingsFolders

    /// The `codeContext:` options of each session.
    let options: CodeContextToolOptions
  }

  // MARK: Harness

  /// Makes an agent over a stub profile and a throwaway custom home.
  ///
  /// - Parameters:
  ///   - loader: The loader the stub profile resolves through.
  ///   - semanticSearch: Whether each code context embeds with the profile.
  /// - Returns: The agent.
  /// - Throws: Whatever the profile resolve throws.
  private static func makeAgent(
    loader: StubModelLoader = StubModelLoader(), semanticSearch: Bool = false
  ) async throws -> Agent {
    Agent(
      profile: try await makeStubProfile(
        cacheDirectory: makeResolvedDirectory(label: "CodeContextSharingTests-cache"),
        loader: loader),
      settingsFolders: try SettingsFoldersFixture.make(label: "CodeContextSharingTests"),
      options: CodeContextToolOptions(autoInstall: false, semanticSearch: semanticSearch))
  }

  /// Composes the surface of one session of `agent` in `workingDirectory`.
  /// Each section but the code context is off, so the surface starts
  /// nothing else.
  ///
  /// - Parameters:
  ///   - agent: The agent of the session.
  ///   - workingDirectory: The working directory of the session.
  /// - Returns: The surface.
  /// - Throws: Whatever the composition throws.
  private static func openSession(of agent: Agent, in workingDirectory: URL) async throws
    -> SessionSurface
  {
    var configuration = AgentConfiguration.withoutMarketplaces
    configuration.tools.files = .disabled
    configuration.tools.shell = .disabled
    configuration.tools.codeContext = .enabled(agent.options)
    return try await ToolCatalog.sessionSurface(
      context: CatalogContext(
        workingDirectory: workingDirectory,
        configuration: configuration,
        profile: agent.profile,
        settingsFolders: agent.settingsFolders, mode: .open,
        environment: [:], agentConflictVersions: InertConflictVersionSource(),
        personNoticeSink: DroppingPersonNoticeSink()))
  }

  /// The code context that `surface` leased.
  ///
  /// - Parameter surface: A session surface with the code context on.
  /// - Returns: The context.
  /// - Throws: When the surface leased no context.
  private static func codeContext(
    of surface: SessionSurface
  ) throws -> CodeContext<ProcessLanguageServerConnection> {
    try #require(surface.codeContextLease).context
  }

  /// Whether the code context that `surface` leased has its root at
  /// `directory`. Both paths are compared with their symbolic links
  /// resolved, because the code context keys a root that way: on macOS it
  /// gives `/tmp/x` for `/private/tmp/x`.
  ///
  /// - Parameters:
  ///   - surface: A session surface with the code context on.
  ///   - directory: The expected root.
  /// - Returns: Whether the root is `directory`.
  /// - Throws: When the surface leased no context.
  private static func isRooted(_ surface: SessionSurface, at directory: URL) throws -> Bool {
    try codeContext(of: surface).rootDirectory.resolvingSymlinksInPath().path
      == directory.resolvingSymlinksInPath().path
  }

  /// Makes a new working directory.
  ///
  /// - Parameter name: The role of the directory.
  /// - Returns: The directory, under `/private/tmp`.
  private static func makeWorkingDirectory(named name: String) -> URL {
    makeResolvedDirectory(label: "CodeContextSharingTests-\(name)")
  }

  // MARK: One context per working directory

  @Test func twoSessionsInOneWorkingDirectoryShareOneCodeContext() async throws {
    let agent = try await Self.makeAgent()
    let workingDirectory = Self.makeWorkingDirectory(named: "shared")

    let first = try await Self.openSession(of: agent, in: workingDirectory)
    let second = try await Self.openSession(of: agent, in: workingDirectory)

    #expect(try Self.codeContext(of: first) === Self.codeContext(of: second))
    await first.shutdown()
    await second.shutdown()
  }

  @Test func closingOneOfTwoSessionsKeepsTheSharedContext() async throws {
    let agent = try await Self.makeAgent()
    let workingDirectory = Self.makeWorkingDirectory(named: "keeps")
    let first = try await Self.openSession(of: agent, in: workingDirectory)
    let second = try await Self.openSession(of: agent, in: workingDirectory)

    await first.shutdown()
    let third = try await Self.openSession(of: agent, in: workingDirectory)

    #expect(try Self.codeContext(of: third) === Self.codeContext(of: second))
    await second.shutdown()
    await third.shutdown()
  }

  /// The embedder never answers, so the first index pass of the context
  /// ends only when the context stops. The wait returns, so the close of
  /// the last session stopped the context; a new session then gets a new
  /// context.
  @Test
  func closingTheLastSessionStopsTheContext() async throws {
    var loader = StubModelLoader()
    loader.makeEmbeddingContainer = { _ in NeverAnsweringEmbeddingContainer() }
    let agent = try await Self.makeAgent(loader: loader, semanticSearch: true)
    let workingDirectory = Self.makeWorkingDirectory(named: "stops")
    try Self.sourceText.write(
      to: workingDirectory.appendingPathComponent(Self.sourceFileName), atomically: true,
      encoding: .utf8)
    let first = try await Self.openSession(of: agent, in: workingDirectory)
    let second = try await Self.openSession(of: agent, in: workingDirectory)
    let stopped = try Self.codeContext(of: first)

    await first.shutdown()
    await second.shutdown()
    await stopped.waitForFirstIndexPass()
    let next = try await Self.openSession(of: agent, in: workingDirectory)

    #expect(try Self.codeContext(of: next) !== stopped)
    await next.shutdown()
  }

  /// The shutdown of the leases at the end of the process (card ^30w4z4s) closes each open
  /// context of each manager: a later lease of the same root gets a new context.
  @Test func theShutdownOfTheLeasesClosesEachOpenContext() async throws {
    let agent = try await Self.makeAgent()
    let leases = CodeContextLeases()
    let root = Self.makeWorkingDirectory(named: "shutdown")
    let settings = CodeContextLeases.ManagerSettings(
      profile: agent.profile, embedder: nil, autoInstall: LspAutoInstall(isEnabled: false),
      home: agent.settingsFolders.home)
    let first = try await leases.acquire(root: root, settings: settings)

    await leases.shutdown()
    let second = try await leases.acquire(root: root, settings: settings)

    #expect(first.context !== second.context)
    await second.release()
    await first.release()
  }

  @Test func twoWorkingDirectoriesGetTwoContexts() async throws {
    let agent = try await Self.makeAgent()
    let left = Self.makeWorkingDirectory(named: "left")
    let right = Self.makeWorkingDirectory(named: "right")

    let leftSession = try await Self.openSession(of: agent, in: left)
    let rightSession = try await Self.openSession(of: agent, in: right)

    #expect(try Self.isRooted(leftSession, at: left))
    #expect(try Self.isRooted(rightSession, at: right))
    await leftSession.shutdown()
    await rightSession.shutdown()
  }

  @Test func aSessionInASubfolderSharesTheOpenContextOfItsParent() async throws {
    let agent = try await Self.makeAgent()
    let parent = Self.makeWorkingDirectory(named: "parent")
    let child = parent.appendingPathComponent("child", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)

    let parentSession = try await Self.openSession(of: agent, in: parent)
    let childSession = try await Self.openSession(of: agent, in: child)

    #expect(try Self.codeContext(of: childSession) === Self.codeContext(of: parentSession))
    await childSession.shutdown()
    await parentSession.shutdown()
  }

  /// A session in the parent folder of an open context cannot share it:
  /// the open context covers only the subfolder. The session still gets a
  /// code context over its own working directory.
  @Test func aSessionInTheParentOfAnOpenContextGetsItsOwnContext() async throws {
    let agent = try await Self.makeAgent()
    let parent = Self.makeWorkingDirectory(named: "outer")
    let child = parent.appendingPathComponent("inner", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)

    let childSession = try await Self.openSession(of: agent, in: child)
    let parentSession = try await Self.openSession(of: agent, in: parent)

    #expect(try Self.isRooted(parentSession, at: parent))
    #expect(try Self.isRooted(childSession, at: child))
    await parentSession.shutdown()
    await childSession.shutdown()
  }

  // MARK: The manager key

  /// A manager has one language server install, so two sessions whose
  /// install differs cannot share a manager: their keys differ.
  @Test func settingsThatDifferOnlyInTheLanguageServerInstallGiveTwoManagerKeys() async throws {
    let agent = try await Self.makeAgent()
    let home = agent.settingsFolders.home
    let installing = CodeContextLeases.ManagerSettings(
      profile: agent.profile, embedder: nil, autoInstall: LspAutoInstall(isEnabled: true),
      home: home)
    let notInstalling = CodeContextLeases.ManagerSettings(
      profile: agent.profile, embedder: nil, autoInstall: LspAutoInstall(isEnabled: false),
      home: home)

    #expect(installing.key != notInstalling.key)
  }

  /// A manager has one selection model, which runs on the flash slot of one
  /// profile, so two sessions whose profiles differ cannot share a manager,
  /// also when neither has an embedder.
  @Test func settingsThatDifferOnlyInTheProfileGiveTwoManagerKeys() async throws {
    let first = try await Self.makeAgent()
    let second = try await Self.makeAgent()
    let home = first.settingsFolders.home
    let install = LspAutoInstall(isEnabled: false)
    let firstSettings = CodeContextLeases.ManagerSettings(
      profile: first.profile, embedder: nil, autoInstall: install, home: home)
    let secondSettings = CodeContextLeases.ManagerSettings(
      profile: second.profile, embedder: nil, autoInstall: install, home: home)

    #expect(firstSettings.key != secondSettings.key)
  }

  // MARK: The selection model

  /// Whether `error` is the guardrail error that the scripted flash slot
  /// fails every prompt with.
  ///
  /// - Parameter error: The error of a call.
  /// - Returns: Whether the error is the scripted selection failure.
  private static func isSelectionFailure(_ error: any Error) -> Bool {
    if case LanguageModelError.guardrailViolation = error {
      return true
    }
    return false
  }

  /// Makes an agent whose flash slot fails every prompt, writes a source
  /// file into a new working directory, and gives the pieces a selection
  /// test needs.
  ///
  /// - Parameter name: The role of the working directory.
  /// - Returns: The agent and the working directory, whose index has one
  ///   chunk that a search finds.
  /// - Throws: Whatever the profile resolve or the file write throws.
  private static func makeFailingSelectionAgent(named name: String) async throws
    -> (agent: Agent, workingDirectory: URL)
  {
    let agent = try await makeAgent(
      loader: makeScriptedModelLoader(script: [.fail(.guardrailViolation)]),
      semanticSearch: true)
    let workingDirectory = makeWorkingDirectory(named: name)
    try sourceText.write(
      to: workingDirectory.appendingPathComponent(sourceFileName), atomically: true,
      encoding: .utf8)
    return (agent, workingDirectory)
  }

  /// Waits for the first index pass of the context of `surface`, and then
  /// runs one `search code` on it.
  ///
  /// - Parameter surface: A session surface with the code context on.
  /// - Throws: The error of the search call.
  private static func searchCode(of surface: SessionSurface) async throws {
    let context = try codeContext(of: surface)
    await context.waitForFirstIndexPass()
    _ = try await context.searchCode(query: "answer")
  }

  /// The shared lease gets the selection model of the profile, so an error
  /// of the flash slot is the error of the `search code` call.
  @Test
  func aSelectionErrorIsTheErrorOfSearchCodeOnTheSharedLease() async throws {
    let (agent, workingDirectory) = try await Self.makeFailingSelectionAgent(named: "select-shared")
    let session = try await Self.openSession(of: agent, in: workingDirectory)

    await #expect {
      try await Self.searchCode(of: session)
    } throws: { Self.isSelectionFailure($0) }
    await session.shutdown()
  }

  /// The unshared lease gets the selection model of the profile too: the
  /// session in the parent folder of an open context has a context of its
  /// own.
  @Test
  func aSelectionErrorIsTheErrorOfSearchCodeOnTheUnsharedLease() async throws {
    let (agent, parent) = try await Self.makeFailingSelectionAgent(named: "select-unshared")
    let child = parent.appendingPathComponent("inner", isDirectory: true)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    let childSession = try await Self.openSession(of: agent, in: child)
    let parentSession = try await Self.openSession(of: agent, in: parent)

    await #expect {
      try await Self.searchCode(of: parentSession)
    } throws: { Self.isSelectionFailure($0) }
    await parentSession.shutdown()
    await childSession.shutdown()
  }

  // MARK: The index folder

  @Test func theIndexIsInTheLocalRootOfTheHomeAndNotInTheWorkingDirectory() async throws {
    let agent = try await Self.makeAgent()
    let workingDirectory = Self.makeWorkingDirectory(named: "index")

    let session = try await Self.openSession(of: agent, in: workingDirectory)
    // A throw before the shutdown still gives the lease of the code context
    // back, so a failed test leaves no live context in the run.
    let indexDatabases: [URL]
    do {
      let projects = agent.settingsFolders.home.local
        .appendingPathComponent(Self.projectsFolderName, isDirectory: true)
      indexDatabases = try FileManager.default.contentsOfDirectory(
        at: projects, includingPropertiesForKeys: nil
      ).map {
        $0.appendingPathComponent(Self.indexFolderName, isDirectory: true)
          .appendingPathComponent(Self.indexDatabaseName)
      }.filter { FileManager.default.fileExists(atPath: $0.path) }
    } catch {
      await session.shutdown()
      throw error
    }
    await session.shutdown()

    #expect(indexDatabases.count == 1)
    #expect(
      !FileManager.default.fileExists(
        atPath: workingDirectory.appendingPathComponent(Self.rootIndexFolderName).path))
  }
}
