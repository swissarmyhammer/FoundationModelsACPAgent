import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// What an endpoint of the agent gives to `GraphQLGate`, so that the gate reads the document
/// that the engine runs: the schema that runs the endpoint, with each default that the engine
/// gets, and the name rules of the engine. No model loads.
@Suite(.closesHarnesses) struct EndpointGateReadTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "EndpointGateReadTests"

  /// A read of the `settings` endpoint that the gate reads with no check.
  private static let settingsDocument =
    #"{ setting(keyPath: ["compaction", "trigger"]) { value } }"#

  /// A change of the `settings` endpoint under an old name (`set`), which the name rules of the
  /// endpoint rewrite to `updateSetting`.
  private static let renamedSettingsDocument =
    #"mutation { set(keyPath: ["compaction", "trigger"], value: 0.8, level: USER) { value } }"#

  /// A read of the `models` endpoint with a default of its schema (`first`) that the gate reads
  /// with no check.
  private static let modelsDocument = "{ profiles { __typename } }"

  /// The endpoints with a document that the gate reads: the `settings` and the `models` endpoint
  /// of a new agent.
  enum Subject: String, CaseIterable, Sendable {
    /// The `settings` endpoint.
    case settings

    /// The `models` endpoint.
    case models

    /// The endpoint of an agent.
    ///
    /// - Parameter agent: The agent.
    /// - Returns: The endpoint.
    func endpoint(of agent: RoutedACPAgent) -> any GraphQLEndpoint {
      switch self {
      case .settings: agent.settingsEndpoint
      case .models: agent.modelsEndpoint
      }
    }

    /// A read that the gate reads with no check.
    var document: String {
      switch self {
      case .settings: EndpointGateReadTests.settingsDocument
      case .models: EndpointGateReadTests.modelsDocument
      }
    }
  }

  /// Composes the stub agent.
  ///
  /// - Parameter subject: The endpoint of the test, for the folders.
  /// - Returns: The agent.
  /// - Throws: Whatever the composition throws.
  private static func agent(for subject: Subject) async throws -> RoutedACPAgent {
    try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(subject.rawValue)"
    ).agent
  }

  /// An endpoint gives the schema that runs it, so that the gate reads the default of each
  /// argument that the SDL does not hold.
  @Test(arguments: Subject.allCases)
  func anEndpointGivesTheSchemaThatRunsIt(subject: Subject) async throws {
    let endpoint = subject.endpoint(of: try await Self.agent(for: subject))

    #expect(endpoint.executableSchema != nil)
  }

  /// The gate reads a read of the endpoint: it denies it with no `GATE_CANNOT_CHECK`.
  @Test(arguments: Subject.allCases)
  func theGateReadsADocumentOfTheEndpoint(subject: Subject) async throws {
    let endpoint = subject.endpoint(of: try await Self.agent(for: subject))

    let denial = await GraphQLGate.check(
      query: subject.document, variables: [:], operationName: nil, endpoint: endpoint,
      viewer: nil, checks: [])

    #expect(denial?.code == nil, "\(String(describing: denial))")
  }

  /// The gate reads a document with a name that the engine of the endpoint rewrites: the
  /// endpoint declares its name rules, also when they are the standard rules. An endpoint that
  /// declares none gets `GATE_CANNOT_CHECK` for such a call.
  @Test(arguments: [
    (Subject.settings, Self.renamedSettingsDocument),
    (Subject.models, "{ profiles(first: 1) { __typename } }"),
  ])
  func theGateReadsADocumentThatTheNameRewriteChanges(subject: Subject, document: String)
    async throws
  {
    let endpoint = subject.endpoint(of: try await Self.agent(for: subject))

    let denial = await GraphQLGate.check(
      query: document, variables: [:], operationName: nil, endpoint: endpoint, viewer: nil,
      checks: [])

    #expect(denial?.code != GraphQLFieldDenial.cannotCheckCode, "\(String(describing: denial))")
  }

  /// The marks of the group of a catalog noun that the agent mounts are the marks of its
  /// endpoint, so that the gate of the group and the gate of the endpoint decide the same.
  @Test(arguments: ["agents", "schedules"])
  func theMarksOfAGroupAreTheMarksOfItsEndpoint(noun: String) async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-group-\(noun)")
    let session = try await DeviceSessionFixture.open(
      on: composed.agent,
      workingDirectory: makeResolvedDirectory(label: "\(Self.label)-group-\(noun)-cwd"))
    let surface = await composed.agent.sessions[session.sessionId]?.surface
    await session.harness.close()
    let runCode = try #require(surface?.tools.lazy.compactMap { $0 as? MultiTool }.first)
    let group = try #require(runCode.currentRegistry.graphQLGroups.first { $0.name == noun })
    let endpointMarks = group.endpoint(nil).fieldMarks

    #expect(group.fieldMarks.coordinates == endpointMarks.coordinates)
    #expect(
      group.fieldMarks.coordinates.allSatisfy { group.fieldMarks[$0] == endpointMarks[$0] })
  }
}
