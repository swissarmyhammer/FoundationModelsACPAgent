import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The model tool `graphql` of Multitool in each session (card ^z8700f2): it
/// runs one document on the groups of the registry of the session, with the
/// session of the tool call and with no viewer. Thus a field that only a
/// person can select is refused, and a child run cannot select a field that
/// only a root session can select.
///
/// Each test mounts the test package `remotes` (``RemotesTestGroup``) in the
/// registry of the session, because no package of the agent gives a group to
/// the registry yet. No model loads.
@Suite(.closesHarnesses) struct GraphQLToolTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "GraphQLToolTests"

  /// The query of the session of the endpoint resolver.
  private static let sessionQuery = "{ remotes { session } }"

  /// The mutation that only a person can select.
  private static let pinMutation = #"mutation { remotes { pin(name: "origin") { name } } }"#

  /// The mutation that a child run cannot select.
  private static let addMutation = #"mutation { remotes { add(name: "upstream") { name } } }"#

  /// The prompt that makes the model read the session.
  private static let sessionPrompt = "Read the session with the graphql tool."

  /// The agent that the root session starts.
  private static let childAgent = "remote-adder"

  /// The marker of the prompt of the root session that starts the child.
  private static let rootMarker = "ROOT-STARTS-A-REMOTE-ADDING-CHILD"

  /// The marker of the prompt of the child.
  private static let childMarker = "CHILD-ADDS-A-REMOTE"

  /// The model call of `graphql` that runs `query`.
  ///
  /// - Parameter query: The document.
  /// - Returns: The step.
  /// - Throws: The error of the encode.
  static func graphQLCall(_ query: String) throws -> ScriptedPassStep {
    .toolCall(
      name: ToolCatalog.graphQLToolName,
      argumentsJSON: String(
        decoding: try JSONSerialization.data(withJSONObject: ["query": query]), as: UTF8.self))
  }

  /// Makes a session with the `remotes` package in its registry.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - probe: The probe of the package.
  ///   - name: The name of the test, for the folders.
  ///   - workingDirectory: The working directory, or `nil` for a new one.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent or the session throws.
  private static func fixture(
    script: [ScriptedPassStep], probe: RemotesProbe, name: String, workingDirectory: URL? = nil
  ) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(
      script: script, label: "\(label)-\(name)", workingDirectory: workingDirectory,
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)])
  }

  /// A model call of a query of one group runs with the session of the tool
  /// call: the endpoint resolver of the group gets the id of the session.
  @Test func aQueryOfAGroupRunsWithTheSessionOfTheCall() async throws {
    let probe = RemotesProbe()
    let fixture = try await Self.fixture(
      script: [
        .onPrompt(
          containing: Self.sessionPrompt,
          play: [try Self.graphQLCall(Self.sessionQuery), .endPass]),
        .endPass,
      ],
      probe: probe, name: "session")

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.sessionPrompt)
    await fixture.close()

    #expect(probe.current.sessions.last == fixture.sessionId.rawValue)
  }

  /// A model run calls the tool with no viewer, so a field that only a person
  /// can select gives `PERSON_ONLY`, and the field gets no call.
  @Test func aFieldThatOnlyAPersonCanSelectIsRefused() async throws {
    let probe = RemotesProbe()
    let fixture = try await Self.fixture(script: [.endPass], probe: probe, name: "person")
    let tool = try await GraphQLToolCalls.tool(of: fixture)

    let response = try await ModelRun.run(in: fixture.sessionId) {
      try await tool.call(arguments: GraphQLArguments(query: Self.pinMutation))
    }
    await fixture.close()

    #expect(response.contains(GraphQLFieldDenial.personOnlyCode), "\(response)")
    #expect(!probe.current.ranFields.contains(RemotesTestGroup.pinField))
  }

  /// A child agent run that selects a field that only a root session can
  /// select gets `CHILD_RUN`, and the field gets no call.
  @Test func aChildRunIsRefusedAFieldOfTheRootSession() async throws {
    let probe = RemotesProbe()
    let cwd = makeResolvedDirectory(label: "\(Self.label)-child-repo")
    try AgentsToolTests.writeAgent(named: Self.childAgent, in: cwd)
    let fixture = try await Self.fixture(
      script: [
        .onPrompt(
          containing: Self.childMarker, play: [try Self.graphQLCall(Self.addMutation), .endPass]),
        .onPrompt(
          containing: Self.rootMarker,
          play: [
            AgentsToolTests.startAgentCall(agent: Self.childAgent, prompt: Self.childMarker),
            .endPass,
          ]),
        .endPass,
      ],
      probe: probe, name: "child", workingDirectory: cwd)
    let root = fixture.sessionId
    let prompt = Task {
      try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: Self.rootMarker))
    }

    let updates = try await fixture.collector.wait(for: "the call of the child ends") {
      ChildRunMarketplaceTests.endedCalls(in: $0, otherThan: root) >= 1
    }
    let child = try #require(updates.first { $0.sessionId != root }?.sessionId)
    let output = try ToolOutputText.of(updates, in: child)
    prompt.cancel()
    await fixture.close()

    #expect(output.contains(GraphQLFieldDenial.childRunCode), "\(output)")
    #expect(!probe.current.ranFields.contains(RemotesTestGroup.addField))
  }
}
