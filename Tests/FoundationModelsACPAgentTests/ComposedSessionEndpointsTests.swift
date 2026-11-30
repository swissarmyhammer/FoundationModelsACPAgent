import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The GraphQL endpoints of a session that the agent composes (EXTRAS-9): a
/// host reads the endpoints only from the top-level tools of the session
/// (`GraphQLEndpointTool`), and the `runCode` tool gives the endpoints of its
/// registry. Among them are the one `settings` endpoint of the agent and the
/// `snapshots` endpoint over the snapshot store of the agent.
///
/// Each test composes a session through
/// `RoutedACPAgent.composeSession(from:workingDirectory:additionalRoots:clientMCPServers:userPresence:)`,
/// the path of `session/new`, over temporary folders only.
@Suite struct ComposedSessionEndpointsTests {
  /// The version of the schema of the `settings` and the `snapshots`
  /// endpoints. Neither endpoint type gives its version as a static
  /// constant.
  private static let schemaVersion = "1"

  /// Composes one session through the path of `session/new`, runs a body on
  /// the composition, and then shuts down the surface of the session. The
  /// surface shuts down also when the body throws.
  ///
  /// - Parameters:
  ///   - label: The label of the temporary folders of the agent and of the
  ///     session.
  ///   - prepare: The work on the working directory before the agent loads
  ///     the session context. The default does nothing.
  ///   - body: The work on the composed session, while its surface runs.
  /// - Returns: The value that `body` returns.
  /// - Throws: Whatever the agent start, `prepare`, the settings load, the
  ///   session composition or `body` throws.
  private static func withComposedSession<Value>(
    label: String,
    preparing prepare: (URL) throws -> Void = { _ in },
    _ body: (SessionComposition) async throws -> Value
  ) async throws -> Value {
    let agent = try await AgentClientHarness.makeInitializedAgent(label: label)
    let workingDirectory = makeResolvedDirectory(label: "\(label)-repo")
    try prepare(workingDirectory)
    let loaded = try await LoadedSessionContext.load(
      workingDirectory: workingDirectory, from: agent.settingsStore)
    let composition = try await agent.composeSession(
      from: loaded, workingDirectory: workingDirectory, additionalRoots: [], clientMCPServers: [],
      userPresence: .headless)
    do {
      let value = try await body(composition)
      await composition.surface.shutdown()
      return value
    } catch {
      await composition.surface.shutdown()
      throw error
    }
  }

  /// The endpoints of the top-level tools of one composed session, in tool
  /// order.
  ///
  /// - Parameter composition: The composed session.
  /// - Returns: The endpoints of each top-level tool that gives endpoints.
  private static func graphQLEndpoints(of composition: SessionComposition) -> [any GraphQLEndpoint] {
    composition.surface.tools
      .compactMap { tool in tool as? any GraphQLEndpointTool }
      .flatMap(\.graphQLEndpoints)
  }

  /// The endpoints of the top-level tools of one session that the agent
  /// composes, in tool order.
  ///
  /// - Parameter label: The label of the temporary folders of the agent
  ///   and of the session.
  /// - Returns: The endpoints of each top-level tool that gives endpoints.
  /// - Throws: Whatever the agent start, the settings load or the session
  ///   composition throws.
  private static func topLevelEndpoints(label: String) async throws -> [any GraphQLEndpoint] {
    try await withComposedSession(label: label) { composition in graphQLEndpoints(of: composition) }
  }

  /// Runs one document on the `skills` endpoint of one session that the
  /// agent composes. The marketplace list of the stub agent is the
  /// ``ProfileMarketplaceFixture`` alone.
  ///
  /// - Parameters:
  ///   - document: The GraphQL document.
  ///   - label: The label of the temporary folders of the agent and of the
  ///     session.
  /// - Returns: The reply.
  /// - Throws: Whatever the agent start, the settings load, the session
  ///   composition or the run throws, or a failed requirement when the
  ///   session has no `skills` endpoint.
  private static func skillsReply(to document: String, label: String) async throws -> GraphQLReply {
    let text = try await withComposedSession(label: label) { composition in
      let skills = graphQLEndpoints(of: composition)
        .first { endpoint in endpoint.name == SkillsGraph.endpointName }
      return try await skills?.execute(
        query: document, variables: [:], operationName: nil, viewer: nil)
    }
    return try GraphQLReply(try #require(text))
  }

  /// The instructions of one composed session.
  ///
  /// - Parameters:
  ///   - label: The label of the temporary folders.
  ///   - defaultAgent: The `AGENT.md` text of a project `default` agent, or
  ///     `nil` for none.
  /// - Returns: The assembled instructions of the session.
  /// - Throws: Whatever the agent start, the write of the agent file, the
  ///   settings load or the session composition throws.
  private static func composedInstructions(label: String, defaultAgent: String?) async throws
    -> String
  {
    try await withComposedSession(
      label: label,
      preparing: { workingDirectory in
        if let defaultAgent { try writeDefaultAgent(defaultAgent, in: workingDirectory) }
      }
    ) { composition in composition.instructions }
  }

  /// Writes the `AGENT.md` of a project `default` agent in a working
  /// directory.
  ///
  /// - Parameters:
  ///   - text: The `AGENT.md` text.
  ///   - workingDirectory: The working directory of the session.
  /// - Throws: Whatever the folder creation or the file write throws.
  private static func writeDefaultAgent(_ text: String, in workingDirectory: URL) throws {
    let folder = workingDirectory.appendingPathComponent(
      ".agents/agents/default", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try text.write(
      to: folder.appendingPathComponent("AGENT.md"), atomically: true, encoding: .utf8)
  }

  /// The `default` agent of the layers is the base prompt of the root
  /// session, rendered with the tool groups of the session, in place of the
  /// builtin prompt.
  @Test func theDefaultAgentIsTheBasePromptOfTheRootSession() async throws {
    let instructions = try await Self.composedInstructions(
      label: "ComposedSessionEndpointsTests-default",
      defaultAgent:
        "---\nname: default\ndescription: The root.\n---\n\nDEFAULT-AGENT-PROMPT"
        + "{% if tools.files.enabled %} FILES-ON{% endif %}\n")

    #expect(
      instructions.hasPrefix(StyleInstructions.prefixed("DEFAULT-AGENT-PROMPT FILES-ON")),
      "\(instructions.prefix(120))")
    #expect(!instructions.contains(BuiltinInstructions.text))
  }

  /// With no `default` agent in any layer, the base prompt is the builtin.
  @Test func withNoDefaultAgentTheBasePromptIsTheBuiltin() async throws {
    let instructions = try await Self.composedInstructions(
      label: "ComposedSessionEndpointsTests-builtin", defaultAgent: nil)

    #expect(instructions.hasPrefix(StyleInstructions.prefixed(BuiltinInstructions.text)))
  }

  /// The instructions of a composed session start with the style text
  /// (ACPA-20).
  @Test func theInstructionsOfAComposedSessionStartWithTheStyleText() async throws {
    let instructions = try await Self.composedInstructions(
      label: "ComposedSessionEndpointsTests-style",
      defaultAgent: "---\nname: default\ndescription: The root.\n---\n\nDEFAULT-AGENT-PROMPT\n")

    #expect(instructions.hasPrefix(StyleInstructions.text))
  }

  /// The top-level tools of a composed session give the `settings`
  /// endpoint, with its version and the server scope.
  @Test func aComposedSessionGivesTheSettingsEndpoint() async throws {
    let endpoints = try await Self.topLevelEndpoints(
      label: "ComposedSessionEndpointsTests-settings")

    let settings = try #require(
      endpoints.first { endpoint in endpoint.name == SettingsGraph.endpointName })
    #expect(settings.version == Self.schemaVersion)
    #expect(settings.scope == .server)
  }

  /// The top-level tools of a composed session give the `snapshots`
  /// endpoint, with its version and the server scope.
  @Test func aComposedSessionGivesTheSnapshotsEndpoint() async throws {
    let endpoints = try await Self.topLevelEndpoints(
      label: "ComposedSessionEndpointsTests-snapshots")

    let snapshots = try #require(
      endpoints.first { endpoint in endpoint.name == SnapshotsGraph.endpointName })
    #expect(snapshots.version == Self.schemaVersion)
    #expect(snapshots.scope == .server)
  }

  /// The `skills` endpoint of a composed session gives the `description`
  /// of each marketplace from its `MARKETPLACE.md`. The fixture is a
  /// `file://` marketplace with no `path`: its document is at the root of
  /// the folder, not in its `skills` layer root.
  @Test func theSkillsEndpointGivesTheDescriptionOfAMarketplace() async throws {
    let reply = try await Self.skillsReply(
      to: "{ marketplaces { url description } }",
      label: "ComposedSessionEndpointsTests-skills")

    let marketplaces = try #require(reply.data?["marketplaces"] as? [[String: Any]], "\(reply.text)")
    let fixture = marketplaces.first { marketplace in
      marketplace["url"] as? String == ProfileMarketplaceFixture.source.url
    }
    #expect(
      fixture?["description"] as? String == ProfileMarketplaceFixture.marketplaceDescription,
      "\(reply.text)")
  }
}
