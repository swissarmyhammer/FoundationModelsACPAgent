import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The start schema of the one endpoint `sah` (step 5, card ^4gj3a0j): the agent composes it one
/// time, before a session exists, from the schema-only group of each package and of each session
/// tool factory, and binds the store of each group at the call.
@Suite(.closesHarnesses) struct StartCompositionTests {
  /// A query of the server-scope test group `remotes` that gives the session of its endpoint
  /// resolver.
  private static let remotesSessionQuery = "{ remotes { session } }"

  /// A query of the session-folder group `git`.
  private static let gitQuery = "{ git { __typename } }"

  /// The agent of a test, with the `kanban` and `remotes` factories, and one session of a
  /// `userDevice` connection.
  private struct Fixture {
    /// The session and its connection.
    let session: DeviceSessionFixture

    /// The agent.
    var agent: RoutedACPAgent { session.agent }

    /// Makes the agent and opens the session.
    ///
    /// - Parameter label: The prefix that names the throwaway folders.
    /// - Returns: The fixture.
    /// - Throws: Whatever the agent or the wire throws.
    static func make(label: String) async throws -> Fixture {
      let composed = try await composeStubAgent(name: AgentClientHarness.dotfolderName, label: label)
      try await composed.agent.registerSessionToolFactories([
        try KanbanOperationTool.sessionToolFactory,
        RemotesTestGroup.sessionToolFactory(probe: RemotesProbe()),
      ])
      let session = try await DeviceSessionFixture.open(
        on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-cwd"))
      return Fixture(session: session)
    }
  }

  /// The code in `extensions.code` of the first error of a response, or `nil` for none.
  ///
  /// - Parameter response: The response as JSON text.
  /// - Returns: The code.
  /// - Throws: An error of the JSON decoder.
  private static func firstErrorCode(of response: String) throws -> String? {
    let object = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
    let errors = object?["errors"] as? [[String: Any]]
    return (errors?.first?["extensions"] as? [String: Any])?["code"] as? String
  }

  /// The start schema has the group of each factory, besides the groups of the packages.
  @Test func theStartSchemaHasTheGroupOfEachFactory() async throws {
    let fixture = try await Fixture.make(label: "StartCompositionTests-factories")

    let names = Set(await fixture.agent.startComposition.endpoint.wireGroups.map(\.name))
    await fixture.session.harness.close()

    #expect(names.isSuperset(of: ["kanban", "remotes", "settings", "profiles", "files", "rules"]), "\(names)")
  }

  /// The start schema and the registry of a session give the same schema text and the same field
  /// marks for each group that both have.
  @Test func theStartSchemaAndASessionGiveTheSameSchemaForEachSharedGroup() async throws {
    let fixture = try await Fixture.make(label: "StartCompositionTests-same")
    let surface = try #require(await fixture.agent.sessions[fixture.session.sessionId]?.surface)

    let start = await fixture.agent.startComposition.groups
    let live = surface.registryGraphQLGroups + fixture.agent.agentGraphQLGroups
    await fixture.session.harness.close()

    let shared = start.compactMap { group in
      live.first { $0.name == group.name }.map { (start: group, live: $0) }
    }
    #expect(shared.count > 1)
    for pair in shared {
      #expect(pair.start.sdl == pair.live.sdl, "\(pair.start.name)")
      #expect(pair.start.fieldMarks == pair.live.fieldMarks, "\(pair.start.name)")
    }
  }

  /// A call with a session reaches the live group of that session: the endpoint resolver gets
  /// the session of the call.
  @Test func aCallWithASessionReachesTheGroupOfTheSession() async throws {
    let fixture = try await Fixture.make(label: "StartCompositionTests-session")
    let sessionId = fixture.session.sessionId

    let response = try await fixture.agent.executeOnStartComposition(
      TunnelCall(query: Self.remotesSessionQuery, variables: [:], operationName: nil, sessionId: sessionId),
      viewer: GraphQLViewer(clientId: "StartCompositionTests-person"))
    await fixture.session.harness.close()

    #expect(response.contains(sessionId.rawValue), "\(response)")
  }

  /// A call with no session that selects a session-folder group gets `SESSION_REQUIRED`.
  @Test func aCallWithNoSessionOnASessionFolderGroupGetsSessionRequired() async throws {
    let fixture = try await Fixture.make(label: "StartCompositionTests-required")

    let response = try await fixture.agent.executeOnStartComposition(
      TunnelCall(query: Self.gitQuery, variables: [:], operationName: nil, sessionId: nil),
      viewer: GraphQLViewer(clientId: "StartCompositionTests-person"))
    await fixture.session.harness.close()

    #expect(try Self.firstErrorCode(of: response) == ComposedGraphQLRefusal.sessionRequiredCode, "\(response)")
  }

  /// An `external` viewer that does not own the session of the call cannot read a session-folder
  /// group of it: the folder check gives `NOT_FOUND`.
  @Test func anExternalViewerCannotReadTheFolderOfASessionThatItDoesNotOwn() async throws {
    let fixture = try await Fixture.make(label: "StartCompositionTests-folder")

    let response = try await fixture.agent.executeOnStartComposition(
      TunnelCall(
        query: Self.gitQuery, variables: [:], operationName: nil, sessionId: fixture.session.sessionId),
      viewer: GraphQLViewer(clientId: "StartCompositionTests-external", trust: .external))
    await fixture.session.harness.close()

    #expect(try Self.firstErrorCode(of: response) == GraphQLTunnelError.sessionNotFound(fixture.session.sessionId).code, "\(response)")
  }

  /// A factory that comes after the first connection is refused: the schema of `sah` does not
  /// change after a client saw it.
  @Test func aFactoryAfterTheFirstConnectionIsRefused() async throws {
    let fixture = try await Fixture.make(label: "StartCompositionTests-late")

    await #expect(throws: StartCompositionError.registrationAfterFirstConnection) {
      try await fixture.agent.registerSessionToolFactories([
        RemotesTestGroup.sessionToolFactory(probe: RemotesProbe())
      ])
    }
    await fixture.session.harness.close()
  }
}
