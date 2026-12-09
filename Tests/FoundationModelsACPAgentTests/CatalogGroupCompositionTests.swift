import Foundation
import FoundationModels
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The group of each catalog package is in the one GraphQL endpoint `sah` of a real session
/// (card ^hc9q8th): a model's `graphql` reads each group, and a rule denies a mutation of each
/// group. The session is a session of the stub agent with the `kanban` tool, as the `acp-agent`
/// executable mounts it.
///
/// The judge is the scripted flash slot of the stub profile (`ruleJudgeModel: nil`): it says
/// that each rule of each judge call applies, or it gives an answer that does not decode. No
/// model loads.
@Suite(.closesHarnesses) struct CatalogGroupCompositionTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "CatalogGroupCompositionTests"

  /// The project rule of the suite: its `commands` hint names the declared operation of each
  /// mutation of the tests, so each is a candidate of the judge.
  private static let ruleText = """
    ---
    commands:
      - agents trash agent
      - schedules trash schedule
      - marketplaces trash marketplace
      - mcpServers trash mcp server
      - kanban add task
    ---
    Never change a catalog.

    """

  /// The prompt that makes the model call `graphql`.
  private static let prompt = "Run the document with the graphql tool."

  /// The first line of the text for a model of a check whose judge failed: each error type
  /// other than `RuleChecker.judgeNotAvailable` gives it.
  private static let checkFailedHead = String(
    RuleDenial.checkFailed(errorType: "DecodingError", candidates: []).message
      .prefix { $0 != "\n" })

  /// Runs one document through the model tool `graphql` of a new session in a folder with the
  /// rule of the suite: the model of the session calls the tool, so the call has the session.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - name: The name of the test, for the folders.
  ///   - judges: `true` for a judge that says that each rule applies, `false` for a judge whose
  ///     answer does not decode, so that each check fails (`checkFailed`).
  /// - Returns: The output text of the call.
  /// - Throws: Whatever a write, the agent, the session or the prompt throws.
  private static func response(to query: String, name: String, judges: Bool = true)
    async throws -> String
  {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try ruleText.write(
      to: rules.appendingPathComponent("no-catalog-change.md"), atomically: true, encoding: .utf8)
    let call = ScriptedPassStep.toolCall(
      name: ToolCatalog.graphQLToolName,
      argumentsJSON: String(
        decoding: try JSONSerialization.data(withJSONObject: ["query": query]), as: UTF8.self))
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(
        script: (judges ? [ScriptedRuleJudge.step(matches: true, testRules: 1)] : []) + [
          .onPrompt(containing: prompt, play: [call, .endPass]), .textDelta("done"), .endPass,
        ]),
      label: "\(label)-\(name)", workingDirectory: cwd,
      sessionToolFactories: [KanbanOperationTool.sessionToolFactory], ruleJudgeModel: nil)
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()
    return output
  }

  /// A model's `graphql` reads the `list` of each catalog group of the session: the groups of
  /// the noun tools (`marketplaces`, `mcpServers`, `kanban`) and the groups with no noun tool
  /// in the registry (`rules`, `agents`, `schedules`).
  @Test(arguments: ["rules", "agents", "schedules", "marketplaces", "mcpServers", "kanban"])
  func aModelReadsTheListOfEachGroup(group: String) async throws {
    let response = try await Self.response(
      to: "{ \(group) { list { total } } }", name: "read-\(group)")

    #expect(response.contains("total"), "\(response)")
    #expect(!response.contains("errors"), "\(response)")
  }

  /// A rule denies a mutation of each catalog group of a package: the judged project rule of
  /// the suite.
  @Test(arguments: [
    #"mutation { agents { trash(input: {id: "no-such-agent"}) { __typename } } }"#,
    #"mutation { schedules { trash(input: {id: "no-such-schedule"}) { __typename } } }"#,
    #"mutation { marketplaces { trash(input: {id: "no-such-marketplace"}) { __typename } } }"#,
    #"mutation { mcpServers { trash(input: {id: "no-such-server"}) { __typename } } }"#,
    #"mutation { kanban { add(input: {title: "a task"}) { __typename } } }"#,
  ])
  func aRuleDeniesAMutationOfEachGroup(mutation: String) async throws {
    let response = try await Self.response(
      to: mutation, name: "deny-\(mutation.split(separator: " ")[2])")

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
  }

  /// A change of a rule gets only the fixed checks of Rules, so no rule of the book denies a
  /// mutation of the group `rules` (Rules, card ^z8700f2): the group keeps each locked built-in
  /// rule, and refuses its change with `RULE_READ_ONLY`.
  @Test func theGroupRulesRefusesAChangeOfALockedRule() async throws {
    let update = #"update(input: {id: "builtin:secrets-out", enabled: false}) { id }"#

    let response = try await Self.response(
      to: "mutation { rules { \(update) } }", name: "deny-rules")

    #expect(response.contains("RULE_READ_ONLY"), "\(response)")
  }

  /// A model's change whose rule check fails keeps the text for a model (Rules 7eda8b9, card
  /// ^rb9pb1x): the head of a `checkFailed` denial, with each rule that may apply. A person's
  /// change gets the text for a person (`TunnelRuleJudgeTests`).
  @Test func aModelsChangeWithAFailedCheckKeepsTheModelText() async throws {
    let response = try await Self.response(
      to: #"mutation { kanban { add(input: {title: "a task"}) { __typename } } }"#,
      name: "model-text", judges: false)

    #expect(response.contains(Self.checkFailedHead), "\(response)")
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
