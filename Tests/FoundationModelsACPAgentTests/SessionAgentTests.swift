import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import Testing

@testable import FoundationModelsACPAgent

/// The agent of a session (ACPA-1, D61, D71): the `agent` config option of
/// `session/new`, the resolution of the session agent, and the record that a
/// resume reads.
///
/// The resolution has this order: the `agent` option, else the `AGENT.md` at
/// the root of the `cwd`, else the default agent, else the builtin floor.
/// Each test opens its session on a stub agent over throwaway folders.
@Suite(.closesHarnesses) struct SessionAgentTests {
  // MARK: - Constants

  /// The prefix that names the throwaway folders of each test.
  private static let label = "SessionAgentTests"

  /// The id of the catalog agent that a client selects.
  private static let catalogAgentID = "coder"

  /// An agent id that no layer gives.
  private static let unknownAgentID = "no-such-agent"

  /// The marker body of the catalog agent.
  private static let catalogAgentBody = "SESSION-AGENT-CATALOG-BODY"

  /// The marker body of the default agent.
  private static let defaultAgentBody = "SESSION-AGENT-DEFAULT-BODY"

  /// The marker body of the `AGENT.md` of the working directory.
  private static let folderAgentBody = "SESSION-AGENT-FOLDER-BODY"

  /// A folder name that is not a valid agent id.
  private static let invalidFolderName = "My Project!"

  /// The agent id that the invalid folder name gives.
  private static let invalidFolderAgentID = "my-project"

  /// The name of a catalog agent folder that is the working directory.
  private static let catalogFolderName = "writer"

  /// The name of the agent document.
  private static let documentName = AgentFolderFixture.documentName

  // MARK: - Helpers

  /// The text of one agent document with a marker body.
  ///
  /// - Parameters:
  ///   - id: The agent id, which is the `name` field.
  ///   - body: The body of the document.
  /// - Returns: The document text.
  private static func document(id: String, body: String) -> String {
    AgentFolderFixture.document(id: id, description: "The \(id) test agent.", body: body)
  }

  /// The `session/new` request for `cwd`, with the `agent` option in
  /// `_meta.sah.configOptions` when `agent` is not `nil`.
  ///
  /// - Parameters:
  ///   - cwd: The working directory.
  ///   - agent: The value id of the `agent` option, or `nil` for none.
  /// - Returns: The request.
  private static func newSessionRequest(cwd: URL, agent: String?) -> NewSessionRequest {
    let meta = agent.map { id -> JSONValue in
      .object([SAH.metaKey: .object(["configOptions": .object(["agent": .string(id)])])])
    }
    return NewSessionRequest(cwd: AbsolutePath(rawValue: cwd.path), meta: meta)
  }

  /// The value ids of a select, in announcement order.
  ///
  /// - Parameter select: The select payload.
  /// - Returns: The value ids.
  /// - Throws: When the raw JSON does not decode as the flat list.
  private static func valueIDs(of select: SessionConfigSelect) throws -> [String] {
    try ConfigOptionSelect.decodedOptions(of: select).map(\.value.rawValue)
  }

  /// One session of a new stub agent.
  struct OpenedSession {
    /// The agent of the session.
    let agent: RoutedACPAgent

    /// The `session/new` response.
    let response: NewSessionResponse

    /// The assembled instructions of the session.
    let instructions: String

    /// The current value of the `agent` option.
    let currentAgent: String
  }

  /// Opens one session on a new stub agent.
  ///
  /// - Parameters:
  ///   - cwd: The working directory.
  ///   - agent: The value id of the `agent` option, or `nil` for none.
  ///   - userDirectory: The synced root of the home, or `nil` for a new
  ///     throwaway folder.
  /// - Returns: The session.
  /// - Throws: What the agent or `session/new` throws.
  private static func openSession(
    in cwd: URL, agent: String? = nil, userDirectory: URL? = nil
  ) async throws -> OpenedSession {
    let routed = try await AgentClientHarness.makeInitializedAgent(
      label: label, userDirectory: userDirectory)
    let response = try await routed.newSession(newSessionRequest(cwd: cwd, agent: agent))
    let entry = try #require(await routed.sessions[response.sessionId])
    return OpenedSession(
      agent: routed, response: response, instructions: entry.instructions,
      currentAgent: try ConfigOptionSelect.select(
        in: response.configOptions, configId: ConfigOptions.agentOptionId
      ).currentValue.rawValue)
  }

  // MARK: - The agent option

  /// With `agent: X`, the session instructions start with the body of X.
  @Test func theAgentOptionSelectsTheAgentOfTheSession() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-option")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)

    let session = try await Self.openSession(in: cwd, agent: Self.catalogAgentID)

    #expect(
      session.instructions.hasPrefix(StyleInstructions.prefixed(Self.catalogAgentBody)),
      "\(session.instructions.prefix(80))")
  }

  /// The main session of a catalog agent has the style text one time. The
  /// agent environment gives the style text to each agent run as its
  /// preamble, but the instructions of a session agent do not hold that
  /// preamble. Only the assembler adds the style text to the main session.
  @Test func theMainSessionOfACatalogAgentHasTheStyleTextOneTime() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-style-once")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)

    let session = try await Self.openSession(in: cwd, agent: Self.catalogAgentID)

    #expect(session.instructions.ranges(of: StyleInstructions.text).count == 1)
  }

  /// The current value of the `agent` option is the selected agent.
  @Test func theCurrentValueOfTheAgentOptionIsTheSelectedAgent() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-current")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)

    let session = try await Self.openSession(in: cwd, agent: Self.catalogAgentID)

    #expect(session.currentAgent == Self.catalogAgentID)
  }

  /// The `agent` option lists `default` first, then each catalog agent that
  /// a user can start.
  @Test func theAgentOptionListsTheDefaultAndTheCatalogAgents() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-list")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)

    let session = try await Self.openSession(in: cwd)

    let select = try ConfigOptionSelect.select(
      in: session.response.configOptions, configId: ConfigOptions.agentOptionId)
    #expect(
      try Self.valueIDs(of: select) == [ConfigOptions.defaultAgentValue, Self.catalogAgentID])
  }

  /// With `agent: X`, an `AGENT.md` of the working directory is project
  /// instructions with its path header.
  @Test func withAnAgentTheAgentMdOfTheWorkingDirectoryIsProjectInstructions() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-project")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    let session = try await Self.openSession(in: cwd, agent: Self.catalogAgentID)

    #expect(
      session.instructions.contains(
        "===== \(cwd.appendingPathComponent(Self.documentName).path) ====="))
  }

  /// An unknown agent id is refused with `invalidConfigOptionValue`.
  @Test func anUnknownAgentIsRefused() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-unknown")
    let agent = try await AgentClientHarness.makeInitializedAgent(label: Self.label)

    await #expect(throws: RequestError.invalidConfigOptionValue(id: ConfigOptions.agentOptionId)) {
      _ = try await agent.newSession(Self.newSessionRequest(cwd: cwd, agent: Self.unknownAgentID))
    }
  }

  /// An agent that the user turned off (`enabled: false`) is in the catalog, but a session cannot
  /// start with it: the `agent` option refuses it as an unknown agent.
  @Test func anAgentThatIsOffIsRefused() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-off")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, extraKeys: ["enabled: false"], body: Self.catalogAgentBody)
    let agent = try await AgentClientHarness.makeInitializedAgent(label: Self.label)

    await #expect(throws: RequestError.invalidConfigOptionValue(id: ConfigOptions.agentOptionId)) {
      _ = try await agent.newSession(Self.newSessionRequest(cwd: cwd, agent: Self.catalogAgentID))
    }
  }

  /// A `session/set_config_option` for `agent` after the start is refused.
  @Test func theAgentCannotChangeAfterTheStart() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-set")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)
    let session = try await Self.openSession(in: cwd)

    await #expect(throws: RequestError.agentFixedAtSessionStart(id: ConfigOptions.agentOptionId)) {
      _ = try await session.agent.setSessionConfigOption(
        SetSessionConfigOptionRequest(
          configId: ConfigOptions.agentOptionId, sessionId: session.response.sessionId,
          value: .id(SessionConfigValueId(rawValue: Self.catalogAgentID))))
    }
  }

  // MARK: - The resolution with no agent option

  /// With no `agent` and an `AGENT.md` in the working directory, that file
  /// is the session agent.
  @Test func withNoAgentTheAgentMdOfTheWorkingDirectoryIsTheSessionAgent() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-folder")
    try AgentFolderFixture.writeProjectAgent(
      id: ConfigOptions.defaultAgentValue, in: cwd, body: Self.defaultAgentBody)
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    let session = try await Self.openSession(in: cwd)

    #expect(
      session.instructions.hasPrefix(StyleInstructions.prefixed(Self.folderAgentBody)),
      "\(session.instructions.prefix(80))")
  }

  /// The `AGENT.md` of the working directory that is the session agent is
  /// not repeated as project instructions.
  @Test func theSessionAgentMdIsNotRepeatedAsProjectInstructions() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-norepeat")
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    let session = try await Self.openSession(in: cwd)

    #expect(!session.instructions.contains(cwd.appendingPathComponent(Self.documentName).path))
  }

  /// With no `agent` and no `AGENT.md` in the working directory, the
  /// default agent is the session agent.
  @Test func withNoAgentAndNoAgentMdTheDefaultAgentIsTheSessionAgent() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-default")
    try AgentFolderFixture.writeProjectAgent(
      id: ConfigOptions.defaultAgentValue, in: cwd, body: Self.defaultAgentBody)

    let session = try await Self.openSession(in: cwd)

    #expect(
      session.instructions.hasPrefix(StyleInstructions.prefixed(Self.defaultAgentBody)),
      "\(session.instructions.prefix(80))")
    #expect(session.currentAgent == ConfigOptions.defaultAgentValue)
  }

  // MARK: - The four resolution cases over the catalog of a session

  /// The agent catalog of a session over `cwd`: the agent registry that the
  /// session composition makes, over the catalog context of
  /// ``CatalogRegistryFixture``, loaded and stopped
  /// (``AgentRegistryFixture/loadedCatalog(of:)``).
  ///
  /// - Parameter cwd: The working directory.
  /// - Returns: The catalog.
  /// - Throws: What the context or the load throws.
  private static func makeCatalog(workingDirectory cwd: URL) async throws -> AgentCatalog {
    let context = try await CatalogRegistryFixture.makeContext(
      workingDirectory: cwd, configuration: StubProfileConfiguration.configuration)
    return try await AgentRegistryFixture.loadedCatalog(
      of: AgentsComposition.makeAgentRegistry(context: context.groups, marketplaces: nil))
  }

  /// Resolves the agent of a new session over `cwd` with no catalog layer
  /// root.
  ///
  /// - Parameters:
  ///   - cwd: The working directory.
  ///   - requested: The value of the `agent` option, or `nil` for none.
  /// - Returns: The resolved agent.
  /// - Throws: What the catalog or the resolution throws.
  private static func resolve(in cwd: URL, requested: String?) async throws
    -> ResolvedSessionAgent
  {
    try await SessionAgentResolution.resolve(
      requested: requested, catalog: try await makeCatalog(workingDirectory: cwd),
      workingDirectory: cwd, layerRoots: [])
  }

  /// Case 1: the `agent` option selects the catalog agent.
  @Test func theOptionResolvesToTheCatalogAgent() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-case-option")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, body: Self.catalogAgentBody)
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    let resolved = try await Self.resolve(in: cwd, requested: Self.catalogAgentID)

    #expect(resolved.choice == SessionAgentChoice(id: Self.catalogAgentID, source: .option))
  }

  /// An agent that the user turned off is in the catalog, but the resolution of each path (the
  /// `agent` option, a root launch, a schedule) refuses it, as an unknown agent.
  @Test func theResolutionRefusesAnAgentThatIsOff() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-case-off")
    try AgentFolderFixture.writeProjectAgent(
      id: Self.catalogAgentID, in: cwd, extraKeys: ["enabled: false"], body: Self.catalogAgentBody)

    await #expect(throws: RequestError.invalidConfigOptionValue(id: ConfigOptions.agentOptionId)) {
      _ = try await Self.resolve(in: cwd, requested: Self.catalogAgentID)
    }
  }

  /// Case 2: with no option, the `AGENT.md` of the working directory is the
  /// agent.
  @Test func noOptionResolvesToTheAgentMdOfTheWorkingDirectory() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-case-folder")
    try AgentFolderFixture.writeProjectAgent(
      id: ConfigOptions.defaultAgentValue, in: cwd, body: Self.defaultAgentBody)
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    let resolved = try await Self.resolve(in: cwd, requested: nil)

    #expect(resolved.choice.source == .workingDirectory)
  }

  /// Case 3: with no option and no `AGENT.md`, the default agent is the
  /// agent.
  @Test func noOptionAndNoAgentMdResolvesToTheDefaultAgent() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-case-default")
    try AgentFolderFixture.writeProjectAgent(
      id: ConfigOptions.defaultAgentValue, in: cwd, body: Self.defaultAgentBody)

    let resolved = try await Self.resolve(in: cwd, requested: nil)

    #expect(resolved.definition?.id == ConfigOptions.defaultAgentValue)
  }

  /// Case 4: with no option, no `AGENT.md` and no default agent, the session
  /// has the builtin floor.
  @Test func noAgentAnywhereResolvesToTheBuiltinFloor() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-case-builtin")

    let resolved = try await Self.resolve(in: cwd, requested: nil)

    #expect(resolved.definition == nil)
  }

  /// Case 4 in a session: the builtin floor is the base prompt.
  @Test func theBuiltinFloorIsTheBasePromptWhenNoAgentResolves() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-builtin")

    let session = try await Self.openSession(in: cwd)

    #expect(session.instructions.hasPrefix(StyleInstructions.prefixed(BuiltinInstructions.text)))
  }

  // MARK: - The id of the agent of the working directory

  /// A working directory whose name is not a valid agent id gives a valid
  /// id, so its `AGENT.md` loads as the session agent.
  @Test func aFolderNameThatIsNotAValidIDGivesAValidAgentID() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-invalid")
      .appendingPathComponent(Self.invalidFolderName, isDirectory: true)
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    let session = try await Self.openSession(in: cwd)

    #expect(session.currentAgent == Self.invalidFolderAgentID)
    #expect(
      session.instructions.hasPrefix(StyleInstructions.prefixed(Self.folderAgentBody)),
      "\(session.instructions.prefix(80))")
  }

  /// A working directory that is a catalog folder `Agents/<name>/` gives the
  /// agent id `<name>`.
  @Test func aCatalogFolderGivesItsCatalogID() async throws {
    let synced = makeResolvedDirectory(label: "\(Self.label)-synced")
    let cwd = synced.appendingPathComponent(Self.catalogFolderName, isDirectory: true)
    try AgentFolderFixture.writeDocument(
      Self.document(id: Self.catalogFolderName, body: Self.folderAgentBody), in: cwd)

    let session = try await Self.openSession(in: cwd, userDirectory: synced)

    #expect(session.currentAgent == Self.catalogFolderName)
  }

  /// The root settings folder as the working directory gives the agent id
  /// `default`.
  @Test func theRootSettingsFolderGivesTheDefaultID() async throws {
    let synced = makeResolvedDirectory(label: "\(Self.label)-root")
    try AgentFolderFixture.writeDocument(
      Self.document(id: ConfigOptions.defaultAgentValue, body: Self.folderAgentBody), in: synced)

    let session = try await Self.openSession(in: synced, userDirectory: synced)

    #expect(session.currentAgent == ConfigOptions.defaultAgentValue)
  }

  /// The host id rule maps a folder name to a valid agent id.
  @Test(arguments: [
    ("My Project!", "my-project"),
    ("--Two__Words--", "two-words"),
    ("coder", "coder"),
  ])
  func theFolderNameMapsToAValidAgentID(name: String, id: String) {
    #expect(SessionAgentResolution.agentID(forFolderNamed: name) == id)
  }

  /// A folder name with no letter or digit gives the fallback id.
  @Test func aFolderNameWithNoLetterOrDigitGivesTheFallbackID() {
    #expect(
      SessionAgentResolution.agentID(forFolderNamed: "!!!")
        == SessionAgentResolution.fallbackFolderAgentID)
  }

  /// A long folder name gives an id of at most 64 characters with no
  /// hyphen at the end.
  @Test func aLongFolderNameGivesAnIDOfTheMaximumLength() {
    let name = String(repeating: "a", count: 63) + "-bc"

    #expect(
      SessionAgentResolution.agentID(forFolderNamed: name) == String(repeating: "a", count: 63))
  }

  // MARK: - The resume

  /// A resumed session has the agent that it had before, also when the
  /// working directory got an `AGENT.md` after the start.
  @Test func aResumedSessionKeepsItsAgent() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-resume")
    try AgentFolderFixture.writeProjectAgent(
      id: ConfigOptions.defaultAgentValue, in: cwd, body: Self.defaultAgentBody)
    let resume = try await ResumeSessionFixture.make(
      label: "\(Self.label)-resume", workingDirectory: cwd)
    try await resume.runPrompt("one prompt before the resume")
    _ = try await resume.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: resume.fixture.sessionId))
    try AgentFolderFixture.writeDocument(
      Self.document(id: "folder", body: Self.folderAgentBody), in: cwd)

    _ = try await resume.fixture.harness.connection.resumeSession(resume.makeResumeRequest())

    let entry = try #require(await resume.fixture.harness.agent.sessions[resume.fixture.sessionId])
    #expect(
      entry.instructions.hasPrefix(StyleInstructions.prefixed(Self.defaultAgentBody)),
      "\(entry.instructions.prefix(80))")
    await resume.fixture.close()
  }
}
