import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsMarketplaces
import FoundationModelsMultitool
import FoundationModelsRules
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The group of each catalog package is in the one GraphQL endpoint `sah` of a real session
/// (card ^hc9q8th): a model's `graphql` reads each group. The session is a session of the stub
/// agent with the `kanban` tool, as the `acp-agent` executable mounts it. No model loads.
@Suite(.closesHarnesses) struct CatalogGroupCompositionTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "CatalogGroupCompositionTests"

  /// The prompt that makes the model call `graphql`.
  private static let prompt = "Run the document with the graphql tool."

  /// Runs one document through the model tool `graphql` of a new session: the model of the
  /// session calls the tool, so the call has the session.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - name: The name of the test, for the folders.
  ///   - projectYAML: The project `config.yaml` of the folder, or `nil` (the default) for no
  ///     file.
  /// - Returns: The output text of the call.
  /// - Throws: Whatever a write, the agent, the session or the prompt throws.
  private static func response(
    to query: String, name: String, projectYAML: String? = nil
  ) async throws -> String {
    let run = try await updates(to: query, name: name, projectYAML: projectYAML)
    return try ToolOutputText.of(run.updates, in: run.sessionId)
  }

  /// Runs one document as ``response(to:name:projectYAML:)`` does, and gives the GraphQL
  /// response of the call, decoded.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - name: The name of the test, for the folders.
  ///   - projectYAML: The project `config.yaml` of the folder, or `nil` for no file.
  /// - Returns: The response.
  /// - Throws: Whatever the run throws, or a failed `#require` for a call with no response
  ///   object.
  private static func graphQLResponse(
    to query: String, name: String, projectYAML: String? = nil
  ) async throws -> GraphQLReply {
    let run = try await updates(to: query, name: name, projectYAML: projectYAML)
    let outputs = ToolOutputText.rawOutputStrings(of: run.updates, in: run.sessionId)
    return try GraphQLReply(try #require(outputs.first))
  }

  /// Runs one document through the model tool `graphql` of a new session, as
  /// ``response(to:name:projectYAML:)`` says.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - name: The name of the test, for the folders.
  ///   - projectYAML: The project `config.yaml` of the folder, or `nil` for no file.
  /// - Returns: The notifications of the prompt, and the session.
  /// - Throws: Whatever a write, the agent, the session or the prompt throws.
  private static func updates(
    to query: String, name: String, projectYAML: String?
  ) async throws -> (updates: [UpdateSessionNotification], sessionId: SessionId) {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-repo")
    if let projectYAML {
      try ConfigFileFixture.write(
        projectYAML,
        in: cwd.appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true))
    }
    let call = ScriptedPassStep.toolCall(
      name: ToolCatalog.graphQLToolName,
      argumentsJSON: String(
        decoding: try JSONSerialization.data(withJSONObject: ["query": query]), as: UTF8.self))
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(
        script: [
          .onPrompt(containing: prompt, play: [call, .endPass]), .textDelta("done"), .endPass,
        ]),
      label: "\(label)-\(name)", workingDirectory: cwd,
      sessionToolFactories: [try KanbanOperationTool.sessionToolFactory])
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    await fixture.close()
    return (run.updates, fixture.sessionId)
  }

  /// A model's `graphql` reads the `list` of each catalog group of the session: the groups of
  /// the noun tools (`mcpServers`, `kanban`, `skills`, `sessions`) and the groups with no noun
  /// tool in the registry (`rules`, `marketplaces`, `agents`, `schedules`). The `list` of
  /// each group is a page with a `total`, also the `list` of `sessions` (its endpoint version 5,
  /// Multitool c4387c7a).
  @Test(arguments: [
    ("rules", "total"), ("agents", "total"), ("schedules", "total"), ("marketplaces", "total"),
    ("mcpServers", "total"), ("kanban", "total"), ("skills", "total"), ("sessions", "total"),
  ])
  func aModelReadsTheListOfEachGroup(group: String, field: String) async throws {
    let response = try await Self.response(
      to: "{ \(group) { list { \(field) } } }", name: "read-\(group)")

    #expect(response.contains("list"), "\(response)")
    #expect(!response.contains("errors"), "\(response)")
  }

  /// The groups of a session with every group (the session of this suite has the `kanban`
  /// tool too, and the code context on for the `code` group, card ^mk1ja7g) compose one schema:
  /// no two groups give two definitions of one type. So a later clash of two packages fails this
  /// test, not each session (the `EmptyTrashPayload` of Skills and Agents, card ^z45pcx5; the
  /// `Diagnostic` and `File` of CodeContext before 899d8c2).
  @Test func theGroupsOfASessionComposeOneSchema() async throws {
    let response = try await Self.response(
      to: "{ __typename }", name: "compose", projectYAML: CodeContextEndpointTests.codeContextOnYAML
    )

    #expect(response.contains("Query"), "\(response)")
    #expect(!response.contains("GRAPHQL_COMPOSITION_FAILED"), "\(response)")
  }

  /// The `code` group of CodeContext (`CodeContextGraph.catalogGroup`, card ^mk1ja7g) is in the
  /// one schema of a session whose code context is on, beside the other groups.
  @Test func theSchemaOfASessionWithTheCodeContextHasTheCodeGroup() async throws {
    let reply = try await Self.graphQLResponse(
      to: #"{ __type(name: "Query") { fields { name } } }"#, name: "code-group",
      projectYAML: CodeContextEndpointTests.codeContextOnYAML)

    let type = reply.data?["__type"] as? [String: Any]
    let fields = try #require(type?["fields"] as? [[String: Any]], "\(reply.text)")
    #expect(fields.contains { $0["name"] as? String == "code" }, "\(reply.text)")
  }

  /// The group `rules` is no gate: no rule of the book denies a
  /// mutation of the group `rules` (Rules, card ^z8700f2): the group keeps each locked built-in
  /// rule, and refuses its change with `RULE_READ_ONLY`.
  @Test func theGroupRulesRefusesAChangeOfALockedRule() async throws {
    let update = #"update(input: {id: "builtin:secrets-out", enabled: false}) { id }"#

    let response = try await Self.response(
      to: "mutation { rules { \(update) } }", name: "deny-rules")

    #expect(response.contains("RULE_READ_ONLY"), "\(response)")
  }

  /// The group of a noun tool of the catalog in the registry of the root `runCode` gives the
  /// endpoint instance of the top-level tool of that noun: the session has one endpoint, with
  /// one change log, for each noun (card ^z45pcx5).
  @Test(arguments: ["skills", "sessions", "mcpServers"])
  func theGroupOfANounIsTheEndpointOfItsTopLevelTool(noun: String) async throws {
    let surface = try await Self.surface(name: "one-endpoint-\(noun)")
    let runCode = try #require(surface.tools.lazy.compactMap { $0 as? MultiTool }.first)
    let group = try #require(runCode.currentRegistry.graphQLGroups.first { $0.name == noun })
    let tool = try #require(surface.tools.first { $0.name == noun } as? any GraphQLEndpointTool)
    let endpoint = try #require(tool.graphQLEndpoints.first)

    #expect(group.endpoint(nil) as AnyObject === endpoint as AnyObject)
  }

  /// The group `marketplaces` of the registry of the root `runCode` gives the endpoint that the
  /// tunnel binds: the noun has no model tool (Marketplaces step 5), and the session has one
  /// endpoint, with one change log, for the model and for the tunnel.
  @Test func theGroupMarketplacesGivesTheModelAndTheTunnelOneEndpoint() async throws {
    let surface = try await Self.surface(name: "one-endpoint-marketplaces")
    let noun = MarketplacesGraph.endpointName
    let runCode = try #require(surface.tools.lazy.compactMap { $0 as? MultiTool }.first)
    let group = try #require(runCode.currentRegistry.graphQLGroups.first { $0.name == noun })
    let tunnelGroup = try #require(surface.registryGraphQLGroups.first { $0.name == noun })

    #expect(group.endpoint(nil) as AnyObject === tunnelGroup.endpoint(nil) as AnyObject)
    #expect(!surface.tools.map(\.name).contains(noun))
  }

  /// The registry of the session gives the `skills` tool one verb of `runCode` for each
  /// operation that Skills declares for the tool (`modelOperationDescriptors`), and none for an
  /// operation that it declares as GraphQL only (card ^z45pcx5).
  @Test func theSkillsVerbsAreTheToolOperationsOfTheSkillsTool() async throws {
    let surface = try await Self.surface(name: "skills-verbs")
    let runCode = try #require(surface.tools.lazy.compactMap { $0 as? MultiTool }.first)
    let tool = try #require(
      surface.tools.first { $0.name == SkillOutputProtection.skillsToolName }
        as? SkillsCatalogTool)

    let verbs = runCode.currentRegistry.surface.entries.filter {
      $0.group == SkillOutputProtection.skillsToolName
    }

    #expect(verbs.count == tool.modelOperationDescriptors.count, "\(verbs.map(\.path))")
  }

  /// The `skills` tool of the session is the `skills` tool of the agent environment, so the
  /// session and its agent runs read one `skills` endpoint (card ^z45pcx5).
  @Test func theSkillsToolOfTheSessionIsTheToolOfTheAgentEnvironment() async throws {
    let surface = try await Self.surface(name: "skills-environment")
    let tool = try #require(
      surface.tools.first { $0.name == SkillOutputProtection.skillsToolName }
        as? SkillsCatalogTool)
    let environment = try #require(surface.agents?.environment.skillsTool)

    #expect(
      tool.graphQLEndpoints.first as AnyObject === environment.graphQLEndpoints.first as AnyObject)
  }

  /// Opens one session of the stub agent, and gives its surface.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The surface of the session.
  /// - Throws: Whatever the agent or the session throws, or a failed `#require` for no session.
  private static func surface(name: String) async throws -> SessionSurface {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)")
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
    let surface = await composed.agent.sessions[session.sessionId]?.surface
    await session.harness.close()
    return try #require(surface)
  }

  /// The registry gives a noun tool of the catalog a verb of `runCode` and a search entry for
  /// each operation that its package declares as a tool operation, and none for an operation
  /// that its package declares as GraphQL only.
  @Test func aGraphQLOnlyOperationIsNoVerbOfRunCode() throws {
    let builder = MultiTool.Builder(mode: .open)
    let mount = SessionOperationMount(noun: ExposureTestTool.toolName, tool: ExposureTestTool())
    CatalogMounts(operationTools: [mount]).queue(in: builder)

    let paths = try builder.buildRegistry().surface.entries.map(\.path)

    #expect(paths == ["\(ExposureTestTool.toolName).\(ExposureTestTool.toolOperation.verb)"])
  }
}

/// A noun tool with one tool operation and one operation that is GraphQL only, and no endpoint.
private struct ExposureTestTool: GraphQLEndpointTool, OperationDescribing {
  /// The name of the tool.
  static let toolName = "exposures"

  /// The operation of the tool and of GraphQL.
  static let toolOperation = OperationDescriptor(
    verb: "show", noun: "exposure", opString: "show exposure", description: "Reads one exposure.",
    parameters: [], isReadOnly: true, facts: [.read])

  /// The operation of GraphQL only.
  static let graphQLOperation = OperationDescriptor(
    verb: "trash", noun: "exposure", opString: "trash exposure",
    description: "Moves one exposure to the Trash.", parameters: [], facts: [.change],
    exposure: .graphQL, statesExposure: true)

  /// The arguments of the tool.
  @Generable
  struct Arguments {
    /// The operation.
    let op: String
  }

  let name = toolName

  let description = "Reads the exposures."

  var operationDescriptors: [OperationDescriptor] { [Self.toolOperation, Self.graphQLOperation] }

  /// No endpoint: the test reads only the verbs of the registry.
  var graphQLEndpoints: [any GraphQLEndpoint] { [] }

  /// Gives the one answer.
  func call(arguments _: Arguments) async throws -> String {
    "exposure"
  }

  /// Gives the one answer.
  func perform(_: GeneratedContent) async throws -> String {
    "exposure"
  }
}
