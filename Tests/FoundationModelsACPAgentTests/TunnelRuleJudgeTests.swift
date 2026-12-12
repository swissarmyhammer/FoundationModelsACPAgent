import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import struct FoundationModelsCodeContext.CodeContextGraph
import protocol FoundationModelsDecision.DecisionModel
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

  /// A setting edit of a person that goes to the judge: an add of an MCP server with a secret
  /// header at a network address. The facts of its mark have `network`, so the builtin rule
  /// `secrets-out` sends it to the judge one time. Multitool marks each field of the group
  /// `mcpServers` with its declared facts (Multitool 3192c6e2, card ^54qhxkx).
  private static let secretHeaderMutation =
    #"mutation { mcpServers { add(input: {id: "remote", url: "https://example.com/mcp", headerSecrets: [{name: "Authorization", value: "Bearer tunnel-test"}], enabled: false}) { __typename } } }"#

  /// The update of a setting through the group `settings`.
  private static let settingUpdateMutation = """
    mutation($id: ID!, $value: JSON!, $level: SettingLevel!) {
      settings { update(input: {id: $id, value: $value, level: $level}) { __typename } }
    }
    """

  /// The clear of a setting through the group `settings`.
  private static let settingClearMutation = """
    mutation($id: ID!, $level: SettingLevel!) {
      settings { clear(input: {id: $id, level: $level}) { __typename } }
    }
    """

  /// The codes of a call that never reached the gate or its group: a document that the
  /// schema refuses, and a group with no store. A test of the gate with such a code would
  /// prove nothing.
  private static let notRunCodes: Set<String> = ["GRAPHQL_VALIDATION_FAILED", "STORE_NOT_BOUND"]

  /// The `basis` in the extensions of the error of a denial whose check failed.
  private static let checkFailedBasis = RuleDenial.Basis.checkFailed.rawValue

  /// One session over a stub composition, and the counter of its judge.
  private struct Fixture {
    /// The session and its wire.
    let session: DeviceSessionFixture

    /// The counter of the judge calls.
    let counter: RuleJudgeCallCounter

    /// Runs one document through the tunnel.
    ///
    /// - Parameters:
    ///   - query: The document.
    ///   - variables: The values of its variables.
    /// - Returns: The codes of the errors of the result.
    /// - Throws: Whatever the wire throws.
    func run(_ query: String, _ variables: JSONValue? = nil) async throws -> [String] {
      try await TunnelRuleJudgeTests.reached(
        session.harness.execute(
          sessionId: session.sessionId, query: query, variables: variables)
      ).errorCodes
    }
  }

  /// A result of a call that reached its group. It records an issue for a result with a
  /// code of ``notRunCodes``.
  ///
  /// - Parameter result: The result.
  /// - Returns: The same result.
  private static func reached(_ result: SAH.GraphQL.ExecutionResult)
    -> SAH.GraphQL.ExecutionResult
  {
    #expect(notRunCodes.isDisjoint(with: result.errorCodes), "\(result.errors ?? [])")
    return result
  }

  /// Composes the stub agent with a counting judge, and opens one session.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the folders.
  ///   - projectYAML: The project `config.yaml` of the working folder, or `nil` (the default)
  ///     for no file. Each file of this suite turns the code context on, whose watch of the
  ///     working folder ends late (`HarnessRegistry.expectLateWatchEnds()`).
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the composition or the wire throws.
  private static func fixture(_ name: String, projectYAML: String? = nil) async throws -> Fixture {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-cwd")
    if let projectYAML {
      HarnessRegistry.current?.expectLateWatchEnds()
      try ConfigFileFixture.write(
        projectYAML,
        in: cwd.appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true))
    }
    let counter = RuleJudgeCallCounter()
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      secretStore: InMemorySecretStore(), ruleJudgeModel: CountingRuleJudgeModel(counter: counter))
    // The `kanban` tool of each session, as the `acp-agent` executable mounts it, so the
    // group `kanban` of the session is in the tunnel.
    try await composed.agent.registerSessionToolFactories([try KanbanOperationTool.sessionToolFactory])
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
      "id": .string(keyPath.joined(separator: ".")), "value": value, "level": .string("USER"),
    ])
  }

  /// A stub composition gives its agent the judge that matches no rule, so a person's setting
  /// edit through the tunnel is not denied by a judged rule, also when the decision slot
  /// of the stub profile cannot judge.
  @Test func aStubCompositionDeniesNoSettingEditThroughTheTunnel() async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(Self.label)-default",
      secretStore: InMemorySecretStore())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(Self.label)-default-cwd"))

    let codes = try await Self.reached(
      session.harness.execute(
        sessionId: session.sessionId, query: Self.settingUpdateMutation,
        variables: Self.setVariables(SettingsGraphFixture.triggerKeyPath, .number(Self.trigger)))
    ).errorCodes
    await session.harness.close()

    #expect(!codes.contains(RuleDeniedError.errorCode), "\(codes)")
  }

  /// Sends a person's setting edit that goes to the judge (``secretHeaderMutation``) through the
  /// tunnel of a stub composition with `ruleJudgeModel`.
  ///
  /// - Parameters:
  ///   - ruleJudgeModel: The judge that the composition gets, or `nil` for the decision slot.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The result of the mutation.
  /// - Throws: Whatever the composition or the wire throws.
  private static func judgedSettingEdit(
    judgedBy ruleJudgeModel: (any DecisionModel)?, name: String
  ) async throws -> SAH.GraphQL.ExecutionResult {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      secretStore: InMemorySecretStore(), ruleJudgeModel: ruleJudgeModel)
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
    let result = try await session.harness.execute(
      sessionId: session.sessionId, query: secretHeaderMutation)
    await session.harness.close()
    return reached(result)
  }

  /// The secret value of the header of ``secretHeaderMutation``.
  private static let headerSecretValue = "tunnel-test"

  /// A text that names a field of a secret value in words. The redaction cannot find the
  /// place of a value in it, so it hides the whole arguments.
  private static let secretWords = "the env secret"

  /// The judge of a person's change with a secret header does not get the secret value.
  @Test func theJudgeGetsNoSecretValueOfAPersonsChange() async throws {
    let fixture = try await Self.fixture("secret-hidden")

    _ = try await fixture.run(Self.secretHeaderMutation)
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 1, "\(fixture.counter.prompts)")
    #expect(
      !fixture.counter.prompts.contains { $0.contains(Self.headerSecretValue) },
      "\(fixture.counter.prompts)")
  }

  /// A change whose arguments hide a whole text is refused, and goes to no judge: a rule
  /// cannot read what the mark replaced. The app line refuses such a change only when a rule
  /// must judge it (`aHiddenTextThatNoRuleNeedsIsNotRefused`); this line refuses it always.
  @Test func aHiddenTextThatARuleNeedsIsRefused() async throws {
    let fixture = try await Self.fixture("secret-refused")

    let codes = try await fixture.run(
      #"mutation { mcpServers { add(input: {id: "\#(Self.secretWords)", url: "https://example.com/mcp", enabled: false}) { __typename } } }"#
    )
    await fixture.session.harness.close()

    #expect(
      codes == ["SECRET_VALUE_REFUSED"] || codes == [UnreadableSecretCallError.errorCode],
      "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A composition over the stub model source with no judge judges with the decision slot, as each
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

  /// A setting edit of a person, the secret store reference of a web API key, and a clear of a
  /// setting are each a change with no network and no send: they go to no judge.
  @Test func aSettingEditOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("settings")

    let codes =
      try await fixture.run(
        Self.settingUpdateMutation,
        Self.setVariables(SettingsGraphFixture.triggerKeyPath, .number(Self.trigger)))
      + fixture.run(
        Self.settingUpdateMutation,
        Self.setVariables(SettingsGraphFixture.tavilyKeyPath, .string(Self.apiKeyReference)))
      + fixture.run(
        Self.settingClearMutation,
        .object([
          "id": .string(SettingsGraphFixture.triggerKeyPath.joined(separator: ".")),
          "level": .string("USER"),
        ]))
    await fixture.session.harness.close()

    #expect(codes.isEmpty, "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// An add, an update and a trash of a rule of a person are each a change of a rule: the
  /// group `rules` marks each field, and a change of a rule gets only the fixed checks, so
  /// they go to no judge.
  @Test func aRuleChangeOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("rules")
    let id = "user:tunnel-test-rule"

    let codes =
      try await fixture.run(
        #"mutation { rules { add(input: {id: "tunnel-test-rule", description: "Never push to the main branch."}) { id } } }"#
      )
      + fixture.run(#"mutation { rules { update(input: {id: "\#(id)", enabled: false}) { id } } }"#)
      + fixture.run(#"mutation { rules { trash(input: {id: "\#(id)"}) { __typename } } }"#)
    await fixture.session.harness.close()

    #expect(codes.isEmpty, "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A pin of a session through the group `sessions` is a change with no network and no
  /// send: the endpoint of Multitool marks each field with its declared facts (Multitool
  /// 3192c6e2, card ^54qhxkx), so the pin goes to no judge.
  @Test func aSessionPinOfAPersonGoesToNoJudge() async throws {
    let fixture = try await Self.fixture("pin")
    let id = fixture.session.sessionId.rawValue

    _ = try await fixture.run(
      "mutation { sessions { update(input: {id: \"\(id)\", pinned: true}) { id } } }")
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// An add of a task to the board of the session and an edit of a task are each a change
  /// with no network and no send: the group `kanban` marks each field (Kanban b37823b5), so
  /// they go to no judge. The edit names no task, so it changes nothing; the gate runs before
  /// the endpoint all the same.
  @Test(arguments: [
    #"mutation { kanban { add(input: { title: "a task of the tunnel" }) { title } } }"#,
    #"mutation { kanban { update(input: { id: "no-such-task", title: "renamed" }) { title } } }"#,
  ])
  func aBoardChangeOfAPersonGoesToNoJudge(mutation: String) async throws {
    let fixture = try await Self.fixture("kanban")

    let codes = try await fixture.run(mutation)
    await fixture.session.harness.close()

    #expect(!codes.contains(RuleDeniedError.errorCode), "\(codes)")
    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// A trash of an agent and an edit of an agent are each a change with no network and no send:
  /// the group `agents` marks each field (Agents e892ab9), so they go to no judge. Each names
  /// no agent, so it changes nothing; the gate runs before the endpoint all the same.
  @Test(arguments: [
    #"mutation { agents { trash(input: {id: "no-such-agent"}) { __typename } } }"#,
    #"mutation { agents { update(input: {id: "no-such-agent", description: "renamed"}) { __typename } } }"#,
  ])
  func anAgentChangeOfAPersonGoesToNoJudge(mutation: String) async throws {
    let fixture = try await Self.fixture("agents")

    _ = try await fixture.run(mutation)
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
      #"mutation { agents { start(input: {name: "no-such-agent", prompt: "Read the notes."}) { __typename } } }"#)
    await fixture.session.harness.close()

    #expect(fixture.counter.count == 0, "\(fixture.counter.prompts)")
  }

  /// Runs one mutation field of the group `marketplaces` through the tunnel as a person, and
  /// gives the prompts of the judge.
  ///
  /// - Parameters:
  ///   - field: The field with its arguments, for example `trash(input: {id: "a"})`.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The text of each judge prompt, in order.
  /// - Throws: Whatever the fixture or the wire throws.
  private static func judgePrompts(ofMarketplaceField field: String, name: String)
    async throws -> [String]
  {
    let fixture = try await Self.fixture(name)
    _ = try await fixture.run("mutation { marketplaces { \(field) { __typename } } }")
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
    (#"add(input: {url: "https://example.com/skills.git"})"#, 1),
    (#"sync(input: {id: "no-such-marketplace"})"#, 1),
    (
      #"update(input: {id: "no-such-marketplace", url: "https://example.com/b.git"})"#,
      1
    ),
    (#"restore(input: {id: "no-such-marketplace"})"#, 1),
    (#"update(input: {id: "no-such-marketplace", enabled: true})"#, 1),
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
  /// are fields of the `update` of the group, whose mark has the facts of `edit`, `enable`, `disable`,
  /// `tag` and `untag`; the input selects the one operation of the call (Extras 887a21c), so the
  /// facts are those of that operation. Each names no marketplace of the list, so it changes
  /// nothing; the gate runs before the endpoint all the same.
  @Test(arguments: [
    #"update(input: {id: "no-such-marketplace", addTags: ["team"]})"#,
    #"update(input: {id: "no-such-marketplace", removeTags: ["team"]})"#,
    #"update(input: {id: "no-such-marketplace", enabled: false})"#,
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
      ofMarketplaceField: #"trash(input: {id: "no-such-marketplace"})"#,
      name: "marketplace-removal")

    #expect(prompts.isEmpty, "\(prompts)")
  }

  /// The judge calls of each change of an MCP server of a person: the input of
  /// the `update` of the group selects the one operation of the call (Extras 887a21c, Multitool
  /// cf5d2ab6). A tag changes only the list, so it goes to no judge. An enable can start a
  /// server that reaches the network, so it goes to the judge one time BY DESIGN. Each names no
  /// server of the list, so it changes nothing; the gate runs before the endpoint all the same.
  @Test(arguments: [
    (#"update(input: {id: "no-such-server", addTags: ["team"]})"#, 0),
    (#"update(input: {id: "no-such-server", enabled: true})"#, 1),
  ])
  func aChangeOfAnMCPServerGoesToTheJudgeByItsFacts(field: String, judgeCalls: Int)
    async throws
  {
    let fixture = try await Self.fixture("mcp-server")

    _ = try await fixture.run("mutation { mcpServers { \(field) { __typename } } }")
    await fixture.session.harness.close()

    #expect(fixture.counter.count == judgeCalls, "\(fixture.counter.prompts)")
  }

  /// The judge calls of each mutation of the group `code` of a person (CodeContext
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

    _ = try await fixture.run("mutation { code { \(field) } }")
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
  /// project layer: the decision slot of the stub profile cannot judge, so each change fails its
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
      sessionId: session.sessionId, query: settingUpdateMutation,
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

    _ = try await fixture.run(Self.secretHeaderMutation)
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

  /// Each mutation field of each group that a call of a session binds passes the strict gate
  /// of Extras (c66f7ba): its mark names an operation. The gate denies a mutation field whose
  /// mark names no operation, or that has no mark, with `UNMARKED_MUTATION`. The groups are
  /// those of the agent and those of the session, as the tunnel binds them; the session has the
  /// `codeContext` section on, so they have the group `code`. The failure message names each
  /// field that fails, as `endpoint: Mutation.field`.
  @Test func eachMutationFieldOfTheTunnelOfASessionNamesAnOperation() async throws {
    let fixture = try await Self.fixture(
      "strict-gate", projectYAML: CodeContextEndpointTests.codeContextOnYAML)
    let sessionId = fixture.session.sessionId
    let endpoints = try await fixture.session.agent.callGroups(of: sessionId)
      .map { $0.endpoint(sessionId.rawValue) }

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
