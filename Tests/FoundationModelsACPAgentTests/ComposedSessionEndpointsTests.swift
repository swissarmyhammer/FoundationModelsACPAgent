import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The package endpoints behind the groups of a session that the agent
/// composes (EXTRAS-9; `SessionSurface.graphQLEndpoints` of the tests), among
/// them the `snapshots` endpoint over the snapshot store of the agent; and the
/// one `settings` endpoint of the agent, which is a group of the agent itself.
///
/// Each test composes a session through
/// `RoutedACPAgent.composeSession(from:workingDirectory:additionalRoots:clientMCPServers:userPresence:)`,
/// the path of `session/new`, over temporary folders only.
@Suite(.closesHarnesses) struct ComposedSessionEndpointsTests {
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

  /// The package endpoints of one session that the agent composes.
  ///
  /// - Parameter label: The label of the temporary folders of the agent
  ///   and of the session.
  /// - Returns: The endpoints, one for each name.
  /// - Throws: Whatever the agent start, the settings load or the session
  ///   composition throws.
  private static func sessionEndpoints(label: String) async throws -> [any GraphQLEndpoint] {
    try await withComposedSession(label: label) { composition in
      composition.surface.graphQLEndpoints
    }
  }

  /// Runs one document on the `marketplaces` endpoint of one session that the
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
  ///   session has no `marketplaces` endpoint.
  private static func marketplacesReply(to document: String, label: String) async throws -> GraphQLReply {
    let text = try await withComposedSession(label: label) { composition in
      let marketplaces = composition.surface.graphQLEndpoints
        .first { endpoint in endpoint.name == MarketplacesGraph.endpointName }
      return try await marketplaces?.execute(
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
    try AgentFolderFixture.writeDocument(
      text,
      in: AgentFolderFixture.projectAgentFolder(
        id: ConfigOptions.defaultAgentValue, in: workingDirectory))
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

  /// The groups of the agent itself, which a call of each session reaches,
  /// have the `settings` endpoint, with its version and the server scope.
  @Test func theAgentGivesTheSettingsEndpointToEachSession() async throws {
    let agent = try await AgentClientHarness.makeInitializedAgent(
      label: "ComposedSessionEndpointsTests-settings")

    let endpoints = try agent.agentGraphQLEndpoints

    let settings = try #require(
      endpoints.first { endpoint in endpoint.name == SettingsGraph.endpointName })
    #expect(settings.version == Self.schemaVersion)
    #expect(settings.scope == .server)
  }

  /// A composed session has the `snapshots` endpoint, with its version and
  /// the server scope.
  @Test func aComposedSessionGivesTheSnapshotsEndpoint() async throws {
    let endpoints = try await Self.sessionEndpoints(
      label: "ComposedSessionEndpointsTests-snapshots")

    let snapshots = try #require(
      endpoints.first { endpoint in endpoint.name == SnapshotsGraph.endpointName })
    #expect(snapshots.version == Self.schemaVersion)
    #expect(snapshots.scope == .server)
  }

  /// The `marketplaces` endpoint of a composed session gives the `description`
  /// of each marketplace from its `MARKETPLACE.md`. The fixture is a
  /// `file://` marketplace with no `path`: its document is at the root of
  /// the folder, not in its `skills` layer root.
  @Test func theMarketplacesEndpointGivesTheDescriptionOfAMarketplace() async throws {
    let reply = try await Self.marketplacesReply(
      to: "{ marketplaces { items { id description } } }",
      label: "ComposedSessionEndpointsTests-marketplaces")

    let page = try #require(reply.data?["marketplaces"] as? [String: Any], "\(reply.text)")
    let marketplaces = try #require(page["items"] as? [[String: String]], "\(reply.text)")
    #expect(
      marketplaces == [
        [
          "id": ProfileMarketplaceFixture.marketplaceId,
          "description": ProfileMarketplaceFixture.marketplaceDescription,
        ]
      ])
  }
}
