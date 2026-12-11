import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The rules read each value as the engine uses it. Where the engine changes a
/// value after the rules read it, the document is refused:
///
/// - an integer for an `ID`: the rules read `2024`, the engine gets `"2024"`;
/// - one value where a list goes: the rules read a text, the engine gets a
///   list of one;
/// - a variable inside the literal of a custom scalar: the rules read the
///   value of the variable, the engine drops it.
///
/// The judge matches no rule, so a document that does not run was refused for
/// its value. No model loads.
@Suite(.closesHarnesses) struct GateCoercedValueTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "GateCoercedValueTests"

  /// One call of a mutation of the `ledger` package.
  struct Call: Sendable, CustomTestStringConvertible {
    /// The name of the call.
    let testDescription: String

    /// The code of its refusal, or `nil` for a call that runs.
    let code: String?

    /// The variable definitions, with their parentheses, or no text.
    var definitions = ""

    /// The root field of the package.
    let field: String

    /// The values of the variables, as JSON text.
    var variables = "{}"

    /// The document for the endpoint of the package.
    var packageDocument: String {
      "mutation\(definitions) { \(field) }"
    }

    /// The document for the composed endpoint of the `graphql` tool.
    var composedDocument: String {
      "mutation\(definitions) { \(LedgerTestGroup.name) { \(field) } }"
    }

    /// The arguments of a `graphql` call, as JSON text.
    func argumentsJSON() throws -> String {
      let query = String(decoding: try JSONEncoder().encode(composedDocument), as: UTF8.self)
      return #"{"query": \#(query), "variables": \#(variables)}"#
    }
  }

  /// Calls with an integer for an `ID`.
  static let integersForIDs: [Call] = [
    Call(
      testDescription: "an integer literal for an ID", code: CoercedValues.integerIDCode,
      field: #"column(name: "x", owner: 2024)"#),
    Call(
      testDescription: "an integer variable for an ID", code: CoercedValues.integerIDCode,
      definitions: "($o: ID)", field: #"column(name: "x", owner: $o)"#,
      variables: #"{"o": 2024}"#),
    Call(
      testDescription: "an integer default for an ID", code: CoercedValues.integerIDCode,
      definitions: "($o: ID = 2024)", field: #"column(name: "x", owner: $o)"#,
      variables: #"{"o": "2024"}"#),
  ]

  /// Calls with one value where a list goes.
  static let singleValuesForLists: [Call] = [
    Call(
      testDescription: "a literal for a list", code: CoercedValues.singleValueCode,
      field: #"column(name: "x", tags: "urgent")"#),
    Call(
      testDescription: "a variable value for a list", code: CoercedValues.singleValueCode,
      definitions: "($t: [String])", field: #"column(name: "x", tags: $t)"#,
      variables: #"{"t": "urgent"}"#),
    Call(
      testDescription: "a default for a list", code: CoercedValues.singleValueCode,
      definitions: #"($t: [String] = "urgent")"#, field: #"column(name: "x", tags: $t)"#,
      variables: #"{"t": ["urgent"]}"#),
  ]

  /// Calls with a variable inside the literal of a custom scalar.
  static let variablesInScalars: [Call] = [
    Call(
      testDescription: "a variable in an object", code: CoercedValues.variableInScalarCode,
      definitions: "($p: Int)", field: #"task(title: "t", priority: {a: $p})"#,
      variables: #"{"p": 1}"#),
    Call(
      testDescription: "a variable in a list", code: CoercedValues.variableInScalarCode,
      definitions: "($p: Int)", field: #"task(title: "t", priority: [[$p]])"#,
      variables: #"{"p": 1}"#),
  ]

  /// The correct forms of the same values, which run.
  static let correctCalls: [Call] = [
    Call(testDescription: "a text for an ID", code: nil, field: #"column(name: "x", owner: "2024")"#),
    Call(
      testDescription: "a text variable for an ID", code: nil, definitions: "($o: ID)",
      field: #"column(name: "x", owner: $o)"#, variables: #"{"o": "2024"}"#),
    Call(testDescription: "a list literal", code: nil, field: #"column(name: "x", tags: ["urgent"])"#),
    Call(
      testDescription: "a list variable", code: nil, definitions: "($t: [String!])",
      field: #"column(name: "x", tags: $t)"#, variables: #"{"t": ["urgent"]}"#),
    Call(
      testDescription: "the JSON text of a list", code: nil, definitions: "($t: [String!])",
      field: #"column(name: "x", tags: $t)"#, variables: #"{"t": "[\"urgent\"]"}"#),
    Call(
      testDescription: "a truth value", code: nil, definitions: "($h: Boolean)",
      field: #"column(name: "x", hidden: $h)"#, variables: #"{"h": false}"#),
    Call(
      testDescription: "null for a list", code: nil, field: #"column(name: "x", tags: null)"#),
    Call(
      testDescription: "a whole value as a variable", code: nil, definitions: "($p: JSON)",
      field: #"task(title: "t", priority: $p)"#, variables: #"{"p": {"a": 1}}"#),
    Call(
      testDescription: "a literal of a custom scalar", code: nil,
      field: #"task(title: "t", priority: {a: [1, "2"]})"#),
  ]

  /// Calls with a number for a `Boolean`.
  static let numbersForBooleans: [Call] = [
    Call(
      testDescription: "a number variable for a Boolean", code: CoercedValues.numberForBooleanCode,
      definitions: "($h: Boolean)", field: #"column(name: "x", hidden: $h)"#,
      variables: #"{"h": 0}"#)
  ]

  /// Each call that is refused.
  static let refusedCalls =
    integersForIDs + singleValuesForLists + variablesInScalars + numbersForBooleans

  /// The tunnel refuses each call, and runs no field.
  @Test(arguments: refusedCalls)
  func theTunnelRefuses(call: Call) async throws {
    let probe = LedgerProbe()
    let fixture = try await Self.session(name: "tunnel", probe: probe)

    let result = try await Self.execute(call, on: fixture)
    await fixture.harness.close()

    #expect(result.errorCodes == [call.code], "\(result.errorCodes)")
    #expect(probe.ranFields.isEmpty, "ran: \(probe.ranFields)")
  }

  /// The tunnel runs each correct call.
  @Test(arguments: correctCalls)
  func theTunnelRuns(call: Call) async throws {
    let probe = LedgerProbe()
    let fixture = try await Self.session(name: "tunnel-correct", probe: probe)

    let result = try await Self.execute(call, on: fixture)
    await fixture.harness.close()

    #expect(result.errorCodes.isEmpty, "\(result.errorCodes)")
    #expect(!probe.ranFields.isEmpty)
  }

  /// A model call of the `graphql` tool is blocked.
  @Test(arguments: refusedCalls)
  func theGraphQLToolRefuses(call: Call) async throws {
    let fixture = try await Self.session(name: "model", probe: LedgerProbe())

    let decision = try await Self.decision(of: call, in: fixture)
    await fixture.harness.close()

    guard case .block(let reason) = decision else {
      Issue.record("the call runs: \(decision)")
      return
    }
    #expect(reason.hasPrefix(call.code ?? ""), "\(reason)")
  }

  /// A model call of the `graphql` tool with a correct value is not blocked.
  @Test(arguments: correctCalls)
  func theGraphQLToolAccepts(call: Call) async throws {
    let fixture = try await Self.session(name: "model-correct", probe: LedgerProbe())

    let decision = try await Self.decision(of: call, in: fixture)
    await fixture.harness.close()

    // A call whose gate the agent does not call needs a value for each
    // variable that a field argument reads. Each correct call has one.
    #expect(decision == .proceed)
  }

  /// A `tools.graphql` call inside a snippet is denied.
  @Test(arguments: refusedCalls)
  func toolsGraphQLInASnippetRefuses(call: Call) async throws {
    let fixture = try await Self.session(name: "snippet", probe: LedgerProbe())
    let surface = try #require(await fixture.agent.sessions[fixture.sessionId]?.surface)
    let gate = try #require(surface.ruleGate)

    let verdict = await RuleGateWork.innerCallCheck(
      gate: gate, lookup: RuleGateWork.operationLookup(of: surface.tools), runShell: nil,
      composedDocuments: surface.composedDocuments)(
        InnerCall(
          path: ToolCatalog.graphQLToolName, op: ToolCatalog.graphQLToolName,
          argumentsJSON: try call.argumentsJSON(), facts: [.change]))
    await fixture.harness.close()

    guard case .deny(let code, _) = verdict else {
      Issue.record("the call was allowed")
      return
    }
    #expect(code == call.code)
  }

  /// A document of the `settings` tool with one value where a list goes, or
  /// with a variable inside the literal of a custom scalar, and the code of
  /// its refusal. The schema of the settings takes no `ID`.
  static let settingsCalls: [(query: String, variables: [String: Map], code: String)] = [
    (
      #"mutation { updateSetting(input: {keyPath: "compaction", value: 1, level: USER}) { level } }"#,
      [:], CoercedValues.singleValueCode
    ),
    (
      "mutation($i: UpdateSettingInput!) { updateSetting(input: $i) { level } }",
      [
        "i": .dictionary([
          "keyPath": .string("compaction"), "value": .int(1), "level": .string("USER"),
        ])
      ], CoercedValues.singleValueCode
    ),
    // The rewrite of the names reads `key_path` as `keyPath`.
    (
      "mutation($i: UpdateSettingInput!) { updateSetting(input: $i) { level } }",
      [
        "i": .dictionary([
          "key_path": .string("compaction"), "value": .int(1), "level": .string("USER"),
        ])
      ], CoercedValues.singleValueCode
    ),
    (
      #"mutation($v: Float) { updateSetting(input: {keyPath: ["compaction"], value: {trigger: $v}, level: USER}) { level } }"#,
      ["v": .double(0.5)], CoercedValues.variableInScalarCode
    ),
  ]

  /// The `settings` tool refuses each such document.
  @Test(arguments: settingsCalls.indices)
  func theSettingsToolRefuses(index: Int) async throws {
    let (query, variables, code) = Self.settingsCalls[index]
    let settings = try SettingsGraphFixture(label: "\(Self.label)-settings")
    let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [])

    let response = try GraphQLReply(
      await tool.call(arguments: GraphQLArguments(query: query, variables: variables)))

    #expect(response.codes == [code], "\(response.text)")
  }

  /// Sends a call through the tunnel.
  private static func execute(_ call: Call, on fixture: DeviceSessionFixture) async throws
    -> SAH.GraphQL.ExecutionResult
  {
    try await fixture.harness.execute(
      endpoint: LedgerTestGroup.name, sessionId: fixture.sessionId, query: call.packageDocument,
      variables: try JSONDecoder().decode(JSONValue.self, from: Data(call.variables.utf8)))
  }

  /// The answer of the hook for a model call of `graphql`.
  private static func decision(of call: Call, in fixture: DeviceSessionFixture) async throws
    -> PreDecision<PreToolUse>
  {
    let directory = fixture.workingDirectory
    return await RuleGateHook(agent: fixture.agent).pre(
      HookContext(
        session: HookSession(
          sessionID: fixture.sessionId.rawValue, sessionKey: fixture.sessionId.rawValue,
          parentSessionID: nil, workingDirectory: directory, dataDirectory: directory),
        event: PreToolUse(
          toolCallID: "call", toolName: ToolCatalog.graphQLToolName,
          argumentsJSON: try call.argumentsJSON())))
  }

  /// Composes the stub agent with the `ledger` package and a judge that
  /// matches no rule, and opens one session.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the folders.
  ///   - probe: The probe of the `ledger` group.
  /// - Returns: The session.
  /// - Throws: Whatever the composition or the wire throws.
  private static func session(name: String, probe: LedgerProbe) async throws
    -> DeviceSessionFixture
  {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      ruleJudgeModel: NoMatchRuleJudgeModel())
    await composed.agent.registerSessionToolFactories([
      LedgerTestGroup.sessionToolFactory(probe: probe)
    ])
    return try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
  }
}
