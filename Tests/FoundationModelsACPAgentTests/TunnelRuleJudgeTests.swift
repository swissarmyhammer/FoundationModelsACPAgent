import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import struct FoundationModelsCodeContext.CodeContextGraph
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsRules
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The rule check of a person's mutation through the GraphQL tunnel (card ^014r33j): each
/// mutation gets the same checks as the call of a model, so each field of a group gives its
/// declared facts with a field mark. A setting edit is a change with no network and no send,
/// so the builtin rules send it to no judge. A mutation with no mark gets each fact, and the
/// builtin rule `secrets-out` sends it to the judge.
///
/// The judge counts its calls (``CountingRuleJudgeModel``). No model loads.
@Suite(.closesHarnesses) struct TunnelRuleJudgeTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "TunnelRuleJudgeTests"

  /// The value of `compaction.trigger` that a setting edit writes.
  private static let trigger = 0.8

  /// The secret store reference of a web API key that a setting edit stores.
  private static let apiKeyReference =
    ConfiguredSecret.referencePrefix + SecretItemName.webAPIKey(.tavily)

  /// The name of the endpoint of the MCP servers. It is Multitool's, and it marks each field
  /// with its declared facts (Multitool 3192c6e2, card ^54qhxkx).
  private static let mcpServersEndpoint = "mcpServers"

  /// A setting edit of a person that goes to the judge: an add of an MCP server with a secret
  /// header at a network address. The facts of its mark have `network`, so the builtin rule
  /// `secrets-out` sends it to the judge one time.
  private static let secretHeaderMutation =
    #"mutation { addMCPServer(input: {id: "remote", url: "https://example.com/mcp", headerSecrets: [{name: "Authorization", value: "Bearer tunnel-test"}], enabled: false}) { __typename } }"#

  /// The `basis` in the extensions of the error of a denial whose check failed.
  private static let checkFailedBasis = RuleDenial.Basis.checkFailed.rawValue

  /// One session over a stub composition, and the counter of its judge.
  private struct Fixture {
    /// The session and its wire.
    let session: DeviceSessionFixture

    /// The counter of the judge calls.
    let counter: RuleJudgeCallCounter

    /// Runs one document on an endpoint through the tunnel.
    ///
    /// - Parameters:
    ///   - endpoint: The name of the endpoint.
    ///   - query: The document.
    ///   - variables: The values of its variables.
    /// - Returns: The codes of the errors of the result.
    /// - Throws: Whatever the wire throws.
    func run(_ endpoint: String, _ query: String, _ variables: JSONValue? = nil) async throws
      -> [String]
    {
      try await session.harness.execute(
        endpoint: endpoint, sessionId: session.sessionId, query: query, variables: variables
      ).errorCodes
    }
  }

  /// Composes the stub agent with a counting judge, and opens one session.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the folders.
  ///   - projectYAML: The project `config.yaml` of the working folder, or `nil` (the default)
  ///     for no file.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the composition or the wire throws.
  private static func fixture(_ name: String, projectYAML: String? = nil) async throws -> Fixture {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-cwd")
    if let projectYAML {
      try ConfigFileFixture.write(
        projectYAML,
        in: cwd.appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true))
    }
    let counter = RuleJudgeCallCounter()
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      secretStore: InMemorySecretStore(), ruleJudgeModel: CountingRuleJudgeModel(counter: counter))
    // The `kanban` tool of each session, as the `acp-agent` executable mounts it, so the
    // `kanban` endpoint of the session is in the tunnel.
    await composed.agent.registerSessionToolFactories([KanbanOperationTool.sessionToolFactory])
    let session = try await DeviceSessionFixture.open(on: composed.agent, workingDirectory: cwd)
    return Fixture(session: session, counter: counter)
  }

  /// The variables of a setting edit at the user level.
  ///
  /// - Parameters:
  ///   - keyPath: The key path of the setting.
  ///   - value: The new value.
  /// - Returns: The variables.
  private static func setVariables(_ keyPath: [String], _ value: JSONValue) -> JSONValue {
    .object([
      "keyPath": .array(keyPath.map { .string($0) }), "value": value, "level": .string("USER"),
    ])
  }

  /// A stub composition gives its agent the judge that matches no rule, so a person's setting
  /// edit through the tunnel is not denied by a judged rule, also when the scripted flash slot
  /// of the stub profile cannot judge.
  @Test func aStubCompositionDeniesNoSettingEditThroughTheTunnel() async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-default",
      secretStore: InMemorySecretStore())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-default-cwd"))

    let codes = try await session.harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: session.sessionId,
      query: SettingsGraphFixture.setMutation,
      variables: Self.setVariables(SettingsGraphFixture.triggerKeyPath, .number(Self.trigger))
    ).errorCodes
    await session.harness.close()

    #expect(!codes.contains(RuleDeniedError.errorCode), "\(codes)")
  }

  /// Sends a person's setting edit that goes to the judge (``secretHeaderMutation``) through the
  /// tunnel of a stub composition with `ruleJudgeModel`.
  ///
  /// - Parameters:
  ///   - ruleJudgeModel: The judge that the composition gets, or `nil` for the flash slot.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The result of the mutation.
  /// - Throws: Whatever the composition or the wire throws.
  private static func judgedSettingEdit(
    judgedBy ruleJudgeModel: (any LanguageModel)?, name: String
  ) async throws -> SAH.GraphQL.ExecutionResult {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      secretStore: InMemorySecretStore(), ruleJudgeModel: ruleJudgeModel)
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
    let result = try await session.harness.execute(
      endpoint: mcpServersEndpoint, sessionId: session.sessionId, query: secretHeaderMutation,
      variables: nil)
    await session.harness.close()
    return result
  }

  /// A composition over the stub model source with no judge judges with the flash slot, as each
  /// model source does. The stub model cannot judge, so the gate denies a person's setting edit
  /// that goes to the judge, with the basis `checkFailed`. No model source turns the rules off.
  @Test func aStubCompositionWithNoJudgeDeniesAJudgedSettingEdit() async throws {
    let result = try await Self.judgedSettingEdit(judgedBy: nil, name: "no-judge")

    let bases = (result.errors ?? []).compactMap {
      jsonString(of: jsonObject(of: jsonObject(of: $0)?["extensions"])?["basis"])
    }
    #expect(bases.contains(Self.checkFailedBasis), "\(result.errorCodes) \(bases)")
  }

  /// A composition over the stub model source that test code gives ``NoMatchRuleJudgeModel``
  /// allows a person's setting edit that goes to the judge. This is the composition of the UI
  /// test of an app, which cannot link the test support.
  @Test func aStubCompositionWithTheNoMatchJudgeAllowsAJudgedSettingEdit() async throws {
    let result = try await Self.judgedSettingEdit(
      judgedBy: NoMatchRuleJudgeModel(), name: "no-match-judge")

    #expect(!result.errorCodes.contains(RuleDeniedError.errorCode), "\(result.errorCodes)")
  }

  /// The secret value of the header of ``secretHeaderMutation``.
  private static let headerSecretValue = "tunnel-test"

  /// The code of a call whose arguments hide a text that a rule needs.
  private static let secretValueRefused = "SECRET_VALUE_REFUSED"

  /// A text that names a field of a secret value in words. The redaction cannot find the place
  /// of a value in it, so it hides the whole arguments.
  private static let secretWords = "the env secret"

  /// The judge of a person's change with a secret header does not get the secret value.
  @Test func theJudgeGetsNoSecretValueOfAPersonsChange() async throws {
    let fixture = try await Self.fixture("secret-hidden")

    _ = try await fixture.run(Self.mcpServersEndpoint, Self.secretHeaderMutation)
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 1, "\(fixture.counter.prompts)")
    #expect(
      !fixture.counter.prompts.contains { $0.contains(Self.headerSecretValue) },
      "\(fixture.counter.prompts)")
  }

  /// A change whose arguments hide a whole text, and that a rule must judge, is refused: the
  /// rule cannot read what the mark replaced.
  @Test func aHiddenTextThatARuleNeedsIsRefused() async throws {
    let fixture = try await Self.fixture("secret-refused")

    let codes = try await fixture.run(
      Self.mcpServersEndpoint,
      #"mutation { addMCPServer(input: {id: "\#(Self.secretWords)", url: "https://example.com/mcp", enabled: false}) { __typename } }"#
    )
    await fixture.session.harness.close()

    #expect(codes.contains(Self.secretValueRefused), "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A change that no rule must judge needs no text, so a hidden text does not refuse it.
  @Test func aHiddenTextThatNoRuleNeedsIsNotRefused() async throws {
    let fixture = try await Self.fixture("secret-no-rule")

    let codes = try await fixture.run(
      SettingsGraph.endpointName, SettingsGraphFixture.setMutation,
      Self.setVariables(SettingsGraphFixture.tavilyKeyPath, .string(Self.secretWords)))
    await fixture.session.harness.close()

    #expect(!codes.contains(Self.secretValueRefused), "\(codes)")
    #expect(!codes.contains(RuleDeniedError.errorCode), "\(codes)")
  }

  /// A setting edit of a person, the secret store reference of a web API key, and a clear of a
  /// setting are each a change with no network and no send: they go to no judge.
  @Test func aSettingEditOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("settings")

    let codes =
      try await fixture.run(
        SettingsGraph.endpointName, SettingsGraphFixture.setMutation,
        Self.setVariables(SettingsGraphFixture.triggerKeyPath, .number(Self.trigger)))
      + fixture.run(
        SettingsGraph.endpointName, SettingsGraphFixture.setMutation,
        Self.setVariables(SettingsGraphFixture.tavilyKeyPath, .string(Self.apiKeyReference)))
      + fixture.run(
        SettingsGraph.endpointName, SettingsGraphFixture.clearMutation,
        .object([
          "keyPath": .array(SettingsGraphFixture.triggerKeyPath.map { .string($0) }),
          "level": .string("USER"),
        ]))
    await fixture.session.harness.close()

    #expect(codes.isEmpty, "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// An add, an update and a trash of a rule of a person are each a change of a rule: the
  /// `rules` endpoint marks each field, and a change of a rule gets only the fixed checks, so
  /// they go to no judge.
  @Test func aRuleChangeOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("rules")
    let id = "user:tunnel-test-rule"

    let codes =
      try await fixture.run(
        "rules",
        #"mutation { addRule(input: {id: "tunnel-test-rule", description: "Never push to the main branch."}) { id } }"#
      )
      + fixture.run(
        "rules", #"mutation { updateRule(input: {id: "\#(id)", enabled: false}) { id } }"#)
      + fixture.run("rules", #"mutation { trashRule(input: {id: "\#(id)"}) { __typename } }"#)
    await fixture.session.harness.close()

    #expect(codes.isEmpty, "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A pin of a session through the `sessions` endpoint is a change with no network and no
  /// send: the endpoint of Multitool marks each field with its declared facts (Multitool
  /// 3192c6e2, card ^54qhxkx), so the pin goes to no judge.
  @Test func aSessionPinOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("pin")
    let id = fixture.session.sessionId.rawValue

    _ = try await fixture.run(
      "sessions", "mutation { updateSession(input: {id: \"\(id)\", pinned: true}) { id } }")
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// An add of a task to the board of the session and an edit of a task are each a change
  /// with no network and no send: the `kanban` endpoint marks each field (Kanban b37823b5), so
  /// they go to no judge. The edit names no task, so it changes nothing; the gate runs before
  /// the endpoint all the same.
  @Test(arguments: [
    #"mutation { addTask(input: { title: "a task of the tunnel" }) { title } }"#,
    #"mutation { updateTask(input: { id: "no-such-task", title: "renamed" }) { title } }"#,
  ])
  func aBoardChangeOfAPersonGoesToNoJudge(mutation: String) async throws {
    let fixture = try await Self.fixture("kanban")

    let codes = try await fixture.run("kanban", mutation)
    await fixture.session.harness.close()

    #expect(!codes.contains(RuleDeniedError.errorCode), "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A trash of an agent and an edit of an agent are each a change with no network and no send:
  /// the `agents` endpoint marks each field (Agents e892ab9), so they go to no judge. Each names
  /// no agent, so it changes nothing; the gate runs before the endpoint all the same.
  @Test(arguments: [
    #"mutation { trashAgent(input: {id: "no-such-agent"}) { __typename } }"#,
    #"mutation { updateAgent(input: {id: "no-such-agent", description: "renamed"}) { __typename } }"#,
  ])
  func anAgentChangeOfAPersonGoesToNoJudge(mutation: String) async throws {
    let fixture = try await Self.fixture("agents")

    _ = try await fixture.run("agents", mutation)
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A start of an agent delegates work, and its mark has the fact `delegate` (Agents e892ab9).
  /// Each built-in rule with `delegate` has an `apps` or a `tools` hint, and the start names no
  /// app and no tool of such a hint, so no built-in rule is a candidate: the start goes to no
  /// judge.
  @Test func aStartOfAnAgentOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("agents-start")

    _ = try await fixture.run(
      "agents",
      #"mutation { startAgent(input: {name: "no-such-agent", prompt: "Read the notes."}) { __typename } }"#)
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// Runs one mutation field of the `marketplaces` endpoint through the tunnel as a person, and
  /// gives the prompts of the judge.
  ///
  /// - Parameters:
  ///   - field: The field with its arguments, for example `trashMarketplace(input: {id: "a"})`.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The text of each judge prompt, in order.
  /// - Throws: Whatever the fixture or the wire throws.
  private static func judgePrompts(ofMarketplaceField field: String, name: String)
    async throws -> [String]
  {
    let fixture = try await Self.fixture(name)
    _ = try await fixture.run("marketplaces", "mutation { \(field) { __typename } }")
    await fixture.session.harness.close()
    return fixture.counter.prompts
  }

  /// The judge calls of each change of a marketplace of a person (coordinator decision,
  /// 2026-12-08): an add, a sync, an edit of the url, a restore and an enable can reach the
  /// network, and a URL can hold a secret (`?token=`), so each goes to the judge one time BY
  /// DESIGN; a tag, an untag and an empty of the Trash change only the list, so they go to no
  /// judge. Each names no marketplace of the list, so it changes nothing; the gate runs before
  /// the endpoint all the same.
  @Test(arguments: [
    (#"addMarketplace(input: {url: "https://example.com/skills.git"})"#, 1),
    (#"syncMarketplace(input: {id: "no-such-marketplace"})"#, 1),
    (
      #"updateMarketplace(input: {id: "no-such-marketplace", url: "https://example.com/b.git"})"#,
      1
    ),
    (#"restoreMarketplace(input: {id: "no-such-marketplace"})"#, 1),
    (#"updateMarketplace(input: {id: "no-such-marketplace", enabled: true})"#, 1),
    (#"emptyTrash(input: {ids: ["no-such-marketplace"]})"#, 0),
  ])
  func aChangeOfAMarketplaceGoesToTheJudgeByItsFacts(field: String, judgeCalls: Int)
    async throws
  {
    let prompts = try await Self.judgePrompts(ofMarketplaceField: field, name: "marketplaces")

    #expect(prompts.count == judgeCalls, "\(prompts)")
  }

  /// A tag, an untag and a disable of a marketplace read no remote, with no send, so they go to
  /// no judge by the decision of the coordinator (the disable since Marketplaces 0a4cf33). They
  /// are fields of `updateMarketplace`, whose mark has the facts of `edit`, `enable`, `disable`,
  /// `tag` and `untag`; the input selects the one operation of the call (Extras 887a21c), so the
  /// facts are those of that operation. Each names no marketplace of the list, so it changes
  /// nothing; the gate runs before the endpoint all the same.
  @Test(arguments: [
    #"updateMarketplace(input: {id: "no-such-marketplace", addTags: ["team"]})"#,
    #"updateMarketplace(input: {id: "no-such-marketplace", removeTags: ["team"]})"#,
    #"updateMarketplace(input: {id: "no-such-marketplace", enabled: false})"#,
  ])
  func anUpdateOfAMarketplaceWithNoRemoteGoesToNoJudge(field: String) async throws {
    let prompts = try await Self.judgePrompts(ofMarketplaceField: field, name: "marketplace-tag")

    #expect(prompts.isEmpty, "\(prompts)")
  }

  /// A trash of a marketplace takes it out of the active list, reads no remote and sends
  /// nothing: its mark has only `change` (Marketplaces 0a4cf33, card ^6c1kbb8), so it goes to no
  /// judge. It names no marketplace of the list, so it changes nothing; the gate runs before the
  /// endpoint all the same.
  @Test func aTrashOfAMarketplaceGoesToNoJudge() async throws {
    let prompts = try await Self.judgePrompts(
      ofMarketplaceField: #"trashMarketplace(input: {id: "no-such-marketplace"})"#,
      name: "marketplace-removal")

    #expect(prompts.isEmpty, "\(prompts)")
  }

  /// The judge calls of each change of an MCP server of a person: the input of
  /// `updateMCPServer` selects the one operation of the call (Extras 887a21c, Multitool
  /// cf5d2ab6). A tag changes only the list, so it goes to no judge. An enable can start a
  /// server that reaches the network, so it goes to the judge one time BY DESIGN. Each names no
  /// server of the list, so it changes nothing; the gate runs before the endpoint all the same.
  @Test(arguments: [
    (#"updateMCPServer(input: {id: "no-such-server", addTags: ["team"]})"#, 0),
    (#"updateMCPServer(input: {id: "no-such-server", enabled: true})"#, 1),
  ])
  func aChangeOfAnMCPServerGoesToTheJudgeByItsFacts(field: String, judgeCalls: Int)
    async throws
  {
    let fixture = try await Self.fixture("mcp-server")

    _ = try await fixture.run(Self.mcpServersEndpoint, "mutation { \(field) { __typename } }")
    await fixture.session.harness.close()

    #expect(fixture.counter.count == judgeCalls, "\(fixture.counter.prompts)")
  }

  /// The judge calls of each mutation of the `codeContext` endpoint of a person (CodeContext
  /// 6c9927f marks each field with its declared facts): a stop of the language servers and a
  /// rebuild of the index change only local state, so they go to no judge; a start of the
  /// language servers can install a server from the network, so it goes to the judge one time
  /// BY DESIGN. The session has the `codeContext` section on, with no install.
  @Test(arguments: [
    ("stopLanguageServers { __typename }", 0),
    ("rebuildIndex(input: {layer: TREE_SITTER}) { __typename }", 0),
    ("startLanguageServers { __typename }", 1),
  ])
  func aChangeOfTheCodeContextGoesToTheJudgeByItsFacts(field: String, judgeCalls: Int)
    async throws
  {
    let fixture = try await Self.fixture(
      "code-context", projectYAML: CodeContextEndpointTests.codeContextOnYAML)

    _ = try await fixture.run(CodeContextGraph.endpointName, "mutation { \(field) }")
    await fixture.session.harness.close()

    #expect(fixture.counter.count == judgeCalls, "\(fixture.counter.prompts)")
  }

  // MARK: - A failed check (card ^rb9pb1x)

  /// The rule of the failed-check tests: no hint, so each change is a candidate of the judge.
  private static let changeRule = """
    ---
    actions: [change]
    ---
    Never change a setting.

    """

  /// The field of a person's setting edit.
  private static let settingEditField = SettingsGraphFixture.updateField

  /// A session over a stub composition with no judge model and the rule ``changeRule`` in its
  /// project layer: the flash slot of the stub profile cannot judge, so each change fails its
  /// check (`checkFailed`).
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The session.
  /// - Throws: Whatever a write, the composition or the wire throws.
  private static func failingCheckSession(_ name: String) async throws -> DeviceSessionFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-cwd")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try changeRule.write(
      to: rules.appendingPathComponent("no-change.md"), atomically: true, encoding: .utf8)
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      secretStore: InMemorySecretStore(), ruleJudgeModel: nil)
    return try await DeviceSessionFixture.open(on: composed.agent, workingDirectory: cwd)
  }

  /// The first error of a person's setting edit with a failed check, as a JSON object.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The error.
  /// - Throws: Whatever the session throws, or a failed `#require` for no error.
  private static func failedSettingEditError(_ name: String) async throws -> [String: JSONValue] {
    let session = try await failingCheckSession(name)
    let result = try await session.harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: session.sessionId,
      query: SettingsGraphFixture.setMutation,
      variables: setVariables(SettingsGraphFixture.triggerKeyPath, .number(trigger)))
    await session.harness.close()
    return try #require(result.errors?.first.flatMap { jsonObject(of: $0) })
  }

  /// A person's setting edit whose check fails gets the text for a person: the change that
  /// did not save, and what to do (Rules 7eda8b9).
  @Test func aPersonsEditWithAFailedCheckGetsThePersonText() async throws {
    let error = try await Self.failedSettingEditError("person-text")

    let message = jsonString(of: error["message"]) ?? ""
    #expect(message.hasPrefix("Your change to \(Self.settingEditField)"), "\(message)")
  }

  /// A person's setting edit whose check fails names the basis `checkFailed` in its
  /// extensions, so that an app can show the right control.
  @Test func aPersonsEditWithAFailedCheckHasTheBasisCheckFailed() async throws {
    let error = try await Self.failedSettingEditError("person-basis")

    let extensions = jsonObject(of: error["extensions"])
    #expect(jsonString(of: extensions?["basis"]) == Self.checkFailedBasis, "\(error)")
  }

  /// An MCP server with a secret header at a network address can send the secret to that
  /// address: the edit goes to the judge one time, with each builtin rule that it can break.
  /// The mark of the field has the facts of the operation (Multitool 3192c6e2), with `network`,
  /// so the builtin rule `secrets-out` is a candidate.
  @Test func aSecretToANetworkAddressGoesToTheJudgeOneTime() async throws {
    let fixture = try await Self.fixture("mcp")

    _ = try await fixture.run(Self.mcpServersEndpoint, Self.secretHeaderMutation)
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 1, "\(fixture.counter.prompts)")
  }

  /// Each root field of each endpoint of the agent has a mark, so the gate gives each mutation
  /// its declared facts, and keeps the rule of a viewer of the endpoint for each other field. A
  /// new field with no mark fails this test.
  @Test(arguments: [SettingsGraph.endpointName, ModelsGraph.endpointName])
  func eachRootFieldOfAnEndpointOfTheAgentHasAMark(endpointName: String) async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-marks-\(endpointName)")
    let endpoint = try #require(
      composed.agent.agentGraphQLEndpoints.first { $0.name == endpointName })
    let schema = try buildSchema(source: endpoint.schema)
    let roots: [(String, GraphQLObjectType?)] = [
      ("Query", schema.queryType), ("Mutation", schema.mutationType),
      ("Subscription", schema.subscriptionType),
    ]

    let unmarked = try roots.flatMap { name, type in
      try (type?.fields().keys.sorted() ?? []).map { "\(name).\($0)" }
    }.filter { endpoint.fieldMarks[$0] == nil }

    #expect(unmarked.isEmpty, "\(unmarked)")
  }

  /// Each mutation field of each endpoint in the tunnel list of a session passes the strict gate
  /// of Extras (c66f7ba): its mark names an operation. The gate denies a mutation field whose
  /// mark names no operation, or that has no mark, with `UNMARKED_MUTATION`. The list is the
  /// endpoints of the agent and the endpoints of the session, as the tunnel gives them; the
  /// session has the `codeContext` section on, so the list has the `codeContext` endpoint. The
  /// failure message names each field that fails, as `endpoint: Mutation.field`.
  @Test func eachMutationFieldOfTheTunnelOfASessionNamesAnOperation() async throws {
    let fixture = try await Self.fixture(
      "strict-gate", projectYAML: CodeContextEndpointTests.codeContextOnYAML)
    let agent = fixture.session.agent
    let sessionEndpoints =
      await agent.sessions[fixture.session.sessionId]?.surface.graphQLEndpoints ?? []
    var names: Set<String> = []
    let endpoints = (agent.agentGraphQLEndpoints + sessionEndpoints).filter {
      names.insert($0.name).inserted
    }

    let unmarked = try endpoints.flatMap { endpoint in
      try Self.mutationCoordinates(of: endpoint).filter {
        endpoint.fieldMarks[$0]?.operations.isEmpty ?? true
      }.map { "\(endpoint.name): \($0)" }
    }
    await fixture.session.harness.close()

    #expect(endpoints.contains { $0.name == CodeContextGraph.endpointName })
    #expect(unmarked.isEmpty, "\(unmarked)")
  }

  /// The coordinate of each mutation root field of an endpoint, for example `Mutation.addRule`.
  ///
  /// - Parameter endpoint: The endpoint.
  /// - Returns: The coordinates, sorted; none for an endpoint with no mutation type.
  /// - Throws: The error of the schema build.
  private static func mutationCoordinates(of endpoint: any GraphQLEndpoint) throws -> [String] {
    guard let mutation = try buildSchema(source: endpoint.schema).mutationType else {
      return []
    }
    return try mutation.fields().keys.sorted().map { "\(mutation.name).\($0)" }
  }
}
