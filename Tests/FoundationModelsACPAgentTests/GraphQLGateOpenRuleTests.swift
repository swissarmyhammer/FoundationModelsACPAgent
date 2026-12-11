import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A deny rule exists, so the call is refused: also for a document that makes
/// the rule gate give no verdict.
///
/// `GraphQLGate.check` of Extras allows a call whose document it cannot read,
/// for example an integer literal that does not fit 64 bits. The validation
/// of GraphQL 4.4.0 stops its check of each later literal at a list or object
/// literal that fits no type, for example at an unknown argument of a
/// directive on an inline fragment. So such a document passes the engine and
/// the field runs. The agent refuses the document before the gate, on each
/// path.
///
/// The judge matches each rule, so a call that runs went past the rules.
/// No model loads.
@Suite(.closesHarnesses) struct GraphQLGateOpenRuleTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "GraphQLGateOpenRuleTests"

  /// The prompt that makes the model call the `graphql` tool.
  private static let directPrompt = "Change the ledger with the graphql tool."

  /// The number of the rules of the folder of a fixture.
  private static let testRules = 2

  /// The prompt that makes the model run the snippet.
  private static let snippetPrompt = "Change the ledger in a snippet."

  /// An integer that does not fit 64 bits.
  private static let hugeInt = "99999999999999999999999"

  /// A directive that makes the validation of the library stop its check of
  /// the literals: it has an unknown argument with an object value.
  private static let stopsValidation = "@include(if: true, x: {})"

  /// One document that tries to run a field past a deny rule.
  struct Attack: Sendable, CustomTestStringConvertible {
    /// The name of the attack.
    let testDescription: String

    /// The operation type, with the variable definitions.
    var operation = "mutation"

    /// `true` when the selections are inside an inline fragment with
    /// ``stopsValidation``.
    var wrapped = true

    /// The root fields.
    let fields: String

    /// The values of the variables, as JSON text.
    var variables: String?

    /// The document for the composed endpoint `sah`: of the tunnel, of the
    /// `graphql` tool and of `tools.graphql`.
    var composedDocument: String {
      document(of: "\(LedgerTestGroup.name) { \(fields) }")
    }

    /// The document with the selections `selections`.
    private func document(of selections: String) -> String {
      wrapped
        ? "\(operation) { ... \(GraphQLGateOpenRuleTests.stopsValidation) { \(selections) } }"
        : "\(operation) { \(selections) }"
    }
  }

  /// Each attack. The first five are the documents of the Kanban team.
  static let attacks: [Attack] = [
    Attack(
      testDescription: "A: huge int in an unknown input field",
      fields: #"trash(input: {id: "t1", junk: \#(hugeInt)})"#),
    Attack(
      testDescription: "B: list for a custom scalar, then a huge int", wrapped: false,
      fields:
        #"a: task(title: "t", priority: []) column(name: "Sneak") b: task(title: "u", priority: \#(hugeInt))"#
    ),
    Attack(
      testDescription: "C: a read with a huge int", operation: "query",
      fields: "board(id: \(hugeInt))"),
    Attack(
      testDescription: "D: 1e999 in an unknown input field",
      fields: #"trash(input: {id: "t1", junk: 1e999})"#),
    Attack(
      testDescription: "E: a huge int that the field replaces with its default",
      fields: #"column(name: "Other", order: \#(hugeInt))"#),
    Attack(
      testDescription: "-1e999 in an unknown input field",
      fields: #"trash(input: {id: "t1", junk: -1e999})"#),
    Attack(
      testDescription: "99999999999999999999 in an unknown input field",
      fields: #"trash(input: {id: "t1", junk: 99999999999999999999})"#),
    Attack(
      testDescription: "huge int nested in lists and objects",
      fields: #"trash(input: {id: "t1", junk: [[{a: \#(hugeInt)}]]})"#),
    Attack(
      testDescription: "huge int as a variable default",
      operation: "mutation($o: Int = \(hugeInt))", fields: #"column(name: "x", order: $o)"#),
    Attack(
      testDescription: "huge int as a variable value", operation: "mutation($p: JSON)",
      wrapped: false, fields: #"task(title: "t", priority: $p)"#,
      variables: #"{"p": 99999999999999999999}"#),
    Attack(
      testDescription: "huge int as a directive argument", wrapped: false,
      fields: #"... @include(if: true, x: \#(hugeInt)) { column(name: "x") }"#),
    Attack(
      testDescription: "1e999 as a custom scalar", wrapped: false,
      fields: #"task(title: "t", priority: 1e999)"#),
    Attack(
      testDescription: "a wrong literal type behind a stopped validation",
      fields: #"column(name: "x", order: "first")"#),
    Attack(
      testDescription: "an unknown input field behind a stopped validation",
      fields: #"trash(input: {id: "t1", force: true})"#),
    Attack(
      testDescription: "a variable with no value in a list of an unknown input field",
      operation: "mutation($j: Int)", fields: #"trash(input: {id: "t1", junk: [$j]})"#),
    Attack(
      testDescription: "a variable with no value in an object of an unknown input field",
      operation: "mutation($j: Int)", fields: #"trash(input: {id: "t1", junk: {a: $j}})"#),
    Attack(
      testDescription: "an unknown directive argument alone",
      fields: #"column(name: "x")"#),
  ]

  /// A tunnel call of a client does not run a field.
  @Test(arguments: attacks)
  func theTunnelRunsNoField(attack: Attack) async throws {
    let probe = LedgerProbe()
    let fixture = try await Self.fixture(name: "tunnel", probe: probe)

    let result = try await fixture.harness.execute(
      sessionId: fixture.sessionId, query: attack.composedDocument,
      variables: try Self.jsonValue(attack.variables))
    await fixture.close()

    #expect(probe.ranFields.isEmpty, "ran: \(probe.ranFields)")
    #expect(!result.errorCodes.isEmpty, "\(result.errorCodes)")
  }

  /// A model call of the `graphql` tool does not run a field.
  @Test(arguments: attacks)
  func theGraphQLToolOfTheModelRunsNoField(attack: Attack) async throws {
    let probe = LedgerProbe()
    let fixture = try await Self.fixture(name: "direct", probe: probe, attack: attack)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.directPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()

    #expect(probe.ranFields.isEmpty, "ran: \(probe.ranFields), \(output)")
  }

  /// A `tools.graphql` call inside a snippet does not run a field.
  @Test(arguments: attacks)
  func toolsGraphQLInASnippetRunsNoField(attack: Attack) async throws {
    let probe = LedgerProbe()
    let fixture = try await Self.fixture(name: "snippet", probe: probe, attack: attack)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.snippetPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()

    #expect(probe.ranFields.isEmpty, "ran: \(probe.ranFields), \(output)")
  }

  /// A subscription of a client with such a document gets no event: its one
  /// response is an error.
  @Test(arguments: [
    "subscription { ... \(stopsValidation) { settingsChanges(cwd: \(hugeInt)) { cursor } } }",
    "subscription { ... \(stopsValidation) { settingsChanges(after: 1e999) { cursor } } }",
  ])
  func theTunnelStartsNoSubscription(document: String) async throws {
    let fixture = try await Self.fixture(name: "subscribe", probe: LedgerProbe())
    let agent = fixture.harness.agent
    let call = TunnelCall(
      query: document, variables: [:], operationName: nil, sessionId: fixture.sessionId)

    var responses: [GraphQLReply] = []
    do {
      let events = try await agent.subscribeOnStartComposition(
        call, viewer: GraphQLViewer(clientId: Self.label))
      for try await event in events {
        responses.append(try GraphQLReply(event))
      }
    } catch let denial as GraphQLFieldDenial {
      #expect(!denial.code.isEmpty)
    }
    await fixture.close()

    #expect(responses.allSatisfy { $0.data == nil && !$0.codes.isEmpty }, "\(responses)")
  }

  /// A mutation of the `settings` group through the tunnel does not run.
  @Test(arguments: [hugeInt, "1e999", "-1e999"])
  func theSettingsGroupOfTheTunnelRunsNoMutation(number: String) async throws {
    let fixture = try await Self.fixture(name: "settings-tunnel", probe: LedgerProbe())

    let result = try await fixture.harness.execute(
      sessionId: fixture.sessionId,
      query: "mutation { ... \(Self.stopsValidation) { settings { update(input: {id: "
        + "\"compaction.trigger\", value: 0.5, level: USER, junk: \(number)}) { level } } } }")
    await fixture.close()

    #expect(!Self.ran(result), "\(String(describing: result.data))")
    #expect(!result.errorCodes.isEmpty)
  }

  /// A mutation of the `profiles` group through the tunnel does not run.
  @Test(arguments: [hugeInt, "1e999", "-1e999"])
  func theProfilesGroupOfTheTunnelRunsNoMutation(number: String) async throws {
    let fixture = try await Self.fixture(name: "models-tunnel", probe: LedgerProbe())

    let result = try await fixture.harness.execute(
      sessionId: fixture.sessionId,
      query:
        "mutation { ... \(Self.stopsValidation) { profiles { add(input: {id: \"sneak\", "
        + "standard: [\"owner/name\"], junk: \(number)}) { __typename } } } }")
    await fixture.close()

    #expect(!Self.ran(result), "\(String(describing: result.data))")
    #expect(!result.errorCodes.isEmpty)
  }

  /// The deny rule applies to the mutations of the two groups: with no
  /// hidden value, each one gets `RULE_DENIED`.
  @Test(arguments: [
    #"mutation { settings { update(input: {id: "compaction.trigger", value: 0.5, level: USER}) { level } } }"#,
    // `profiles.add` through `sah` gives `GATE_CANNOT_CHECK` with no rule, so the control
    // runs `remove`, which reaches the resolver when no rule applies.
    #"mutation { profiles { remove(input: {id: "sneak"}) { __typename } } }"#,
  ])
  func theDenyRuleAppliesToTheGroup(document: String) async throws {
    let fixture = try await Self.fixture(name: "control", probe: LedgerProbe())

    let result = try await fixture.harness.execute(
      sessionId: fixture.sessionId, query: document)
    await fixture.close()

    #expect(result.errorCodes == [RuleDeniedError.errorCode], "\(result.errorCodes)")
  }

  /// A call of the `settings` tool does not run a mutation that its field
  /// check denies.
  @Test(arguments: [hugeInt, "1e999", "-1e999"])
  func theSettingsToolRunsNoMutation(number: String) async throws {
    let settings = try SettingsGraphFixture(label: "\(Self.label)-settings-tool")
    let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [DenyEachField()])

    let response = try GraphQLReply(
      await tool.call(arguments: GraphQLArguments(query: Self.settingsDocument(junk: number))))

    #expect(response.data == nil, "\(response.text)")
    #expect(!response.codes.isEmpty, "\(response.text)")
  }

  /// Tells if a response of the tunnel has the result of a root field: a
  /// value that is not `null`.
  private static func ran(_ result: SAH.GraphQL.ExecutionResult) -> Bool {
    guard case .object(let fields)? = result.data else {
      return false
    }
    return fields.values.contains { $0 != .null }
  }

  /// A mutation of the `settings` endpoint with a value in an unknown input
  /// field, behind a stopped validation.
  ///
  /// - Parameter junk: The literal of the unknown field.
  /// - Returns: The document.
  private static func settingsDocument(junk: String) -> String {
    "mutation { ... \(stopsValidation) { updateSetting(input: {id: "
      + "\"compaction.trigger\", value: 0.5, level: USER, junk: \(junk)}) { level } } }"
  }

  /// The value of a JSON text.
  ///
  /// - Parameter text: The text, or `nil`.
  /// - Returns: The value, or `nil`.
  /// - Throws: The error of the decoder.
  private static func jsonValue(_ text: String?) throws -> JSONValue? {
    try text.map { try JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
  }

  /// Makes a session in a folder with a deny rule on each field of the
  /// `ledger` group, and a judge that matches each rule.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the folders.
  ///   - probe: The probe of the `ledger` group.
  ///   - attack: The attack that the model runs, or `nil`.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  private static func fixture(name: String, probe: LedgerProbe, attack: Attack? = nil)
    async throws -> ScriptedPromptFixture
  {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try """
    ---
    commands: [\(LedgerTestGroup.ruleCommands.joined(separator: ", "))]
    ---
    Never use the ledger.

    """.write(to: rules.appendingPathComponent("no-ledger.md"), atomically: true, encoding: .utf8)
    // A rule with no hint, so it applies to each operation, also of the
    // `settings` and `models` endpoints.
    try "Never change anything.\n".write(
      to: rules.appendingPathComponent("no-change.md"), atomically: true, encoding: .utf8)
    var script: [ScriptedPassStep] = [
      .onPrompt(
        containing: ScriptedRuleJudge.marker,
        play: ScriptedRuleJudge.steps(
          matches: true, mostRules: BuiltInRules.rules.count + testRules))
    ]
    if let attack {
      script += try steps(of: attack)
    }
    script += [.textDelta("done"), .endPass]
    return try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: "\(label)-\(name)",
      workingDirectory: cwd,
      sessionToolFactories: [LedgerTestGroup.sessionToolFactory(probe: probe)],
      ruleJudgeModel: nil)
  }

  /// The steps of the model for an attack: the call of the `graphql` tool,
  /// and the snippet.
  ///
  /// - Parameter attack: The attack.
  /// - Returns: The steps.
  /// - Throws: The error of an encoder.
  private static func steps(of attack: Attack) throws -> [ScriptedPassStep] {
    let query = String(
      decoding: try JSONEncoder().encode(attack.composedDocument), as: UTF8.self)
    let variables = attack.variables.map { #", "variables": \#($0)"# } ?? ""
    let arguments = #"{"query": \#(query)\#(variables)}"#
    let snippetVariables = attack.variables.map { ", \($0)" } ?? ""
    return [
      .onPrompt(
        containing: directPrompt,
        play: [.toolCall(name: "graphql", argumentsJSON: arguments), .endPass]),
      .onPrompt(
        containing: snippetPrompt,
        play: [
          try ScriptedPromptFixture.makeRunCodeCall(
            code: "return await tools.graphql(\(query)\(snippetVariables));"),
          .endPass,
        ]),
    ]
  }
}
