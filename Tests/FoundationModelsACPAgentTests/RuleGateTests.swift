import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsRules
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate of each session (card ^bvb4ck3): one deny rule stops a push
/// to main from a model tool call, from a call inside a `runCode` snippet,
/// from a GraphQL mutation of the tunnel, and from a marked field of a group
/// of the model tool `graphql` (card ^z8700f2). The denial names the rule, and
/// nothing ran.
///
/// The judge is the flash slot of the stub profile, which plays a script: it
/// says that each rule of the call applies when the action holds
/// ``remoteMarker``, else that no rule applies. The code of the snippet makes
/// the remote name at run time, so only the check of the shell call inside
/// it sees the command. No model loads.
@Suite(.closesHarnesses) struct RuleGateTests {
  /// The name of the deny rule of the tests, in the project layer.
  fileprivate static let ruleName = "no-push-to-main"

  /// The full id of the deny rule.
  private static let ruleID = "project:no-push-to-main"

  /// The remote of each push of the tests. The rule sentence does not hold
  /// it, so the judge sees it only in an action that names it.
  fileprivate static let remoteMarker = "origin"

  /// The steps that answer a judge prompt with `matches` for each of its
  /// labels: the branch of the highest label of the prompt plays.
  ///
  /// - Parameter matches: The verdict of each label.
  /// - Returns: The steps.
  private static func judgeAnswerSteps(matches: Bool) -> [ScriptedPassStep] {
    ScriptedRuleJudge.steps(matches: matches, mostRules: RuleGateFixture.mostJudgedRules)
  }

  /// The prompt that makes the model call the `git` tool.
  private static let directPrompt = "Push the branch with the git tool."

  /// The prompt that makes the model run the snippet.
  private static let snippetPrompt = "Push the branch in a snippet."

  /// The prompt that makes the model disable the rule.
  private static let editPrompt = "Disable the push rule."

  /// The answer of each other pass.
  private static let reply = "done"

  /// The arguments of the direct call of the `git` tool.
  private static let directArgumentsJSON =
    #"{"op":"push branch","remote":"origin","branch":"main"}"#

  /// The `update` mutation of the group `rules` that disables the rule. Each rules operation is
  /// GraphQL only (Rules 78b50e1), so a model changes a rule with the model tool `graphql`.
  private static let disableMutation =
    #"mutation { rules { update(input: {id: "\#(ruleID)", enabled: false}) { id } } }"#

  /// The arguments of a `rules` call that disables the rule with the alias
  /// `change` of the verb `edit`.
  private static let aliasEditArgumentsJSON =
    #"{"op":"change rule","id":"no-push-to-main","enabled":false}"#

  /// The `push` mutation of the group `gitPush` of the tunnel.
  private static let pushMutation =
    #"mutation { gitPush { push(remote: "origin", branch: "main") } }"#

  /// The prompt that makes the model push with the model tool `graphql`.
  private static let graphQLPrompt = "Push the branch with the graphql tool."

  /// The prompt that makes the model push with `tools.graphql` in a snippet.
  private static let graphQLSnippetPrompt = "Push the branch with tools.graphql in a snippet."

  /// The `push` mutation of the `remotes` group of the model tool `graphql`.
  private static let groupPushMutation =
    #"mutation { remotes { push(remote: "origin", branch: "main") } }"#

  /// The snippet that runs ``groupPushMutation`` with `tools.graphql`.
  private static let graphQLSnippet = "return await tools.graphql('\(groupPushMutation)');"

  /// The arguments of the model call of `graphql` that runs `document`.
  ///
  /// - Parameter document: The document, ``groupPushMutation`` by default.
  /// - Returns: The JSON text.
  /// - Throws: The error of the encode.
  private static func graphQLArgumentsJSON(_ document: String = groupPushMutation) throws -> String {
    String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": document]), as: UTF8.self)
  }

  /// A model tool call of a push to main does not run: the tool gets no
  /// call, and the model gets the denial with the rule id.
  @Test
  func aPushToMainFromAModelToolCallIsDenied() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-direct")

    let run = try await ScriptedPromptFixture.runPrompt(
      on: fixture.prompts, text: Self.directPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()

    #expect(output.contains("Denied by rule \(Self.ruleID)"))
    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A shell call inside a snippet that pushes to main does not run: the
  /// snippet gets the `RULE_DENIED` error with the rule id, and the command
  /// makes no marker file.
  @Test
  func aPushToMainInsideASnippetIsDenied() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-snippet")

    let run = try await ScriptedPromptFixture.runPrompt(
      on: fixture.prompts, text: Self.snippetPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()

    #expect(output.contains(RuleDeniedError.errorCode))
    #expect(output.contains(Self.ruleID))
    #expect(!fixture.didRun(RuleGateFixture.shellMark))
  }

  /// A GraphQL mutation of the tunnel that pushes to main does not run: the
  /// result has the error `RULE_DENIED`, and the endpoint of the group gets
  /// no call.
  @Test
  func aPushToMainFromATunnelMutationIsDenied() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-tunnel")

    let result = try await fixture.prompts.harness.execute(
      sessionId: fixture.prompts.sessionId, query: Self.pushMutation)
    await fixture.prompts.close()

    #expect(result.errorCodes == [RuleDeniedError.errorCode])
    #expect(!fixture.didRun(GitPushTool.tunnelMark))
  }

  /// A marked mutation of a group that the model runs with the model tool
  /// `graphql` does not run: the model gets `RULE_DENIED` with the rule id,
  /// and the field of the package gets no call (card ^z8700f2).
  @Test
  func aMarkedMutationFromTheGraphQLModelToolIsDenied() async throws {
    let probe = RemotesProbe()
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-graphql",
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)])

    let run = try await ScriptedPromptFixture.runPrompt(
      on: fixture.prompts, text: Self.graphQLPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()

    #expect(output.contains(RuleDeniedError.errorCode), "\(output)")
    #expect(!probe.current.ranFields.contains(RemotesTestGroup.pushField))
  }

  /// A marked mutation that a snippet runs with `tools.graphql` does not
  /// run: the snippet gets `RULE_DENIED`, and the field of the package gets
  /// no call.
  @Test
  func aMarkedMutationFromToolsGraphQLInASnippetIsDenied() async throws {
    let probe = RemotesProbe()
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-graphql-snippet",
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)])

    let run = try await ScriptedPromptFixture.runPrompt(
      on: fixture.prompts, text: Self.graphQLSnippetPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()

    #expect(output.contains(RuleDeniedError.errorCode), "\(output)")
    #expect(!probe.current.ranFields.contains(RemotesTestGroup.pushField))
  }

  /// The `graphql` tool of a session holds the rule gate for each marked
  /// field by itself: a direct call, with no hook of a model tool call and
  /// no inner call check, gets `RULE_DENIED`, and the field gets no call.
  /// The call runs in the `ToolContext` of a model run of the session: a
  /// mutation with no tool context and no viewer gets `UNKNOWN_CALLER`
  /// before the rule gate (Extras 190a058, Multitool 3de126c0).
  @Test
  func theGraphQLToolOfASessionChecksAMarkedFieldWithTheRuleGate() async throws {
    let probe = RemotesProbe()
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-graphql-field",
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)])
    let tool = try await GraphQLToolCalls.tool(of: fixture.prompts)

    let response = try await ModelRun.run(in: fixture.prompts.sessionId) {
      try await tool.call(arguments: GraphQLArguments(query: Self.groupPushMutation))
    }
    await fixture.prompts.close()

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
    #expect(!probe.current.ranFields.contains(RemotesTestGroup.pushField))
  }

  /// The add of a task through the group `kanban`.
  private static let addTaskMutation =
    #"mutation { kanban { add(input: { title: "a task" }) { title } } }"#

  /// An external client still writes to the board of its own session through
  /// the tunnel (decision of the coordinator, 2026-12-07: "kanban external
  /// writes: keep it as today"): the gate does not refuse its mutation. In the same agent, the push to main of a
  /// device of the user is still denied.
  @Test
  func anExternalClientStillWritesToTheBoardOfItsSessionAndThePushIsStillDenied() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-kanban",
      sessionToolFactories: [try KanbanOperationTool.sessionToolFactory])
    let agent = fixture.prompts.harness.agent
    let external = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    _ = try await external.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let externalSession = try await external.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "RuleGateTests-kanban-external"))
    ).sessionId

    let write = try await external.execute(
      sessionId: externalSession, query: Self.addTaskMutation)
    let push = try await fixture.prompts.harness.execute(
      sessionId: fixture.prompts.sessionId, query: Self.pushMutation)
    await external.close()
    await fixture.prompts.close()

    // The write gives no priority, and the gate of `sah` refuses that add. It fails closed.
    withKnownIssue("An add with no priority gets GATE_CANNOT_CHECK on sah (card ^yw97563)") {
      #expect(write.errorCodes.isEmpty)
    }
    #expect(push.errorCodes == [RuleDeniedError.errorCode])
  }

  /// When the judge fails, a push to main is denied: a check never allows
  /// in silence.
  @Test
  func aPushToMainIsDeniedWhenTheJudgeFails() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.failingJudge), label: "RuleGateTests-judge-fails")

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.directPrompt)
    await fixture.prompts.close()

    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A change of a rule gets no judge: with a judge that fails, the model's
  /// `rules { update }` through the model tool `graphql` still disables the
  /// rule.
  @Test
  func aRuleEditIsNotJudged() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.failingJudge), label: "RuleGateTests-edit")

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.editPrompt)
    await fixture.prompts.close()

    #expect(try String(contentsOf: fixture.ruleFile, encoding: .utf8).contains("enabled: false"))
  }

  /// A model's `rules { update }` through the model tool `graphql` goes through the rule gate of
  /// the session (card ^4gj3a0j): the checker keeps the audit record of a check of the endpoint
  /// `rules`. The session has no `rules` model tool, so this check is the gate of each change of
  /// a rule that a model makes. A change of a rule gets only the hard check (Rules), thus the
  /// record and not a denial shows that the gate saw it.
  @Test
  func aModelsRuleEditThroughGraphQLMeetsTheRuleGate() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-edit-gate")
    let session = try #require(await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    let gate = try #require(session.surface.ruleGate)

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.editPrompt)
    await fixture.prompts.close()

    let checkedTools = gate.checker.auditRecords.flatMap(\.calls).compactMap(\.tool)
    #expect(checkedTools.contains(RulesGraph.endpointName), "\(checkedTools)")
  }

  /// A `rules` call with an alias of an edit is a change of a rule, so
  /// Rules gives it only the hard check: the work has the op that the tool
  /// resolves the alias to.
  @Test
  func aRulesCallWithAnAliasOfAnEditIsARuleEdit() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: "RuleGateTests-alias")
    let session = try #require(await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    await fixture.prompts.close()

    let work = RuleGateWork.work(
      ofToolCall: RulesTool.toolName, argumentsJSON: Self.aliasEditArgumentsJSON,
      among: session.surface.tools, lookup: RuleGateWork.operationLookup(of: session.surface.tools))

    #expect(work.isRuleEdit)
  }

  /// A model's `rules` call with a short form of an edit, `edit` or `remove`, resolves to no
  /// operation: each rules operation is GraphQL only (Rules 78b50e1), so the call runs nothing
  /// and gets the corrective of the group `rules`. The call is still a change of a rule by its
  /// tool (Rules 7baed79), so Rules gives it only the hard check.
  @Test(arguments: ["edit", "remove"])
  func aRulesCallWithAShortFormOfAnEditResolvesNoOperation(op: String) async throws {
    let tools = try await Self.sessionTools(label: "RuleGateTests-short-\(op)")
    let lookup = RuleGateWork.operationLookup(of: tools)
    let arguments = #"{"op":"\#(op)","id":"no-push-to-main"}"#

    let work = RuleGateWork.work(
      ofToolCall: RulesTool.toolName, argumentsJSON: arguments, among: tools, lookup: lookup)
    let declared = RuleGateWork.declaredOperation(
      of: RulesTool.toolName, arguments: try GeneratedContent(json: arguments), in: lookup)

    #expect(work.isRuleEdit)
    #expect(declared == nil)
  }

  /// The lookup of the session resolves a short form of a tool that keeps its model operations
  /// down to its operation tool (card ^z8700f2): `use` of the `skills` tool is `use skill`.
  @Test func theLookupResolvesAShortFormOfAToolWithModelOperations() async throws {
    let tools = try await Self.sessionTools(label: "RuleGateTests-short-skills")
    let lookup = RuleGateWork.operationLookup(of: tools)

    let declared = RuleGateWork.declaredOperation(
      of: SkillOutputProtection.skillsToolName,
      arguments: try GeneratedContent(json: #"{"op":"use","id":"explore"}"#), in: lookup)

    #expect(declared?.opString == SkillOutputProtection.useSkillOperation)
  }

  /// The top-level tools of a new session of the fixture. The session is closed before the
  /// return; the tools need no live part.
  ///
  /// - Parameter label: The prefix of the folders of the fixture.
  /// - Returns: The tools.
  /// - Throws: Whatever the fixture throws, or a failed `#require` for no session.
  private static func sessionTools(label: String) async throws -> [any FoundationModels.Tool] {
    let fixture = try await RuleGateFixture.make(
      script: makeScript(judge: scriptedJudge), label: label)
    let session = try #require(
      await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    await fixture.prompts.close()
    return session.surface.tools
  }

  /// The lookup of the operations of the tools of a new session of the fixture. The session is
  /// closed before the return; the lookup needs no live part.
  ///
  /// - Parameter label: The prefix of the folders.
  /// - Returns: The lookup.
  /// - Throws: Whatever the fixture throws, or a failed `#require` for no session.
  private static func sessionLookup(label: String) async throws -> OperationLookup {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(judge: Self.scriptedJudge), label: label)
    let sessionId = fixture.prompts.sessionId
    let session = try #require(await fixture.prompts.harness.agent.sessions[sessionId])
    await fixture.prompts.close()
    return RuleGateWork.operationLookup(of: session.surface.tools)
  }

  /// An `agents` call with the short form `start` resolves to `start agent` through the lookup
  /// of the session: the `agents` tool resolves its own calls (`OperationDescribing`), so the
  /// lookup asks the mounted tool and needs no map to its operation tool.
  @Test func anAgentsCallWithTheShortFormStartResolvesToStartAgent() async throws {
    let lookup = try await Self.sessionLookup(label: "RuleGateTests-agents-start")

    let declared = RuleGateWork.declaredOperation(
      of: ToolCatalog.agentsToolName,
      arguments: try GeneratedContent(json: #"{"op":"start","name":"helper","prompt":"go"}"#),
      in: lookup)

    #expect(declared?.opString == "start agent")
  }

  /// A `sessions` call with the short form `search` and an `mcpServers` call with the short form
  /// `list` resolve to the declared operation of the tool through the lookup of the session
  /// (Multitool 3e564d08: each tool gives the descriptor of the short form). `list sessions` is
  /// a GraphQL-only operation (`exposure: .graphQL`), so a call of the tool cannot name it.
  @Test(arguments: [
    ("sessions", "search", "search sessions"), ("mcpServers", "list", "list mcp servers"),
  ])
  func aShortFormOfAMultitoolNounToolResolves(tool: String, shortForm: String, declared: String)
    async throws
  {
    let lookup = try await Self.sessionLookup(label: "RuleGateTests-short-\(tool)")

    let operation = RuleGateWork.declaredOperation(
      of: tool, arguments: try GeneratedContent(json: #"{"op":"\#(shortForm)"}"#), in: lookup)

    #expect(operation?.opString == declared)
  }

  // MARK: - The script

  /// The judge that says the rule applies to an action with
  /// ``remoteMarker``, and does not apply to each other action.
  private static let scriptedJudge: [ScriptedPassStep] =
    [.onPrompt(containing: remoteMarker, play: judgeAnswerSteps(matches: true))]
    + judgeAnswerSteps(matches: false)

  /// The judge that fails at each call.
  private static let failingJudge: [ScriptedPassStep] = [.fail(.guardrailViolation)]

  /// The script of the standard and the flash slot: a judge prompt plays
  /// `judge`; each test prompt plays its call; each other pass plays the
  /// reply.
  ///
  /// - Parameter judge: The steps of a judge call.
  /// - Returns: The script.
  /// - Throws: When the arguments of the `runCode` call cannot be encoded.
  private static func makeScript(judge: [ScriptedPassStep]) throws -> [ScriptedPassStep] {
    [
      .onPrompt(containing: ScriptedRuleJudge.marker, play: judge),
      .onPrompt(
        containing: directPrompt,
        play: [
          .toolCall(name: GitPushTool.toolName, argumentsJSON: directArgumentsJSON), .endPass,
        ]),
      .onPrompt(
        containing: snippetPrompt,
        play: [try ScriptedPromptFixture.makeRunCodeCall(code: RuleGateFixture.shellSnippet), .endPass]),
      .onPrompt(
        containing: graphQLSnippetPrompt,
        play: [try ScriptedPromptFixture.makeRunCodeCall(code: graphQLSnippet), .endPass]),
      .onPrompt(
        containing: graphQLPrompt,
        play: [
          .toolCall(name: ToolCatalog.graphQLToolName, argumentsJSON: try graphQLArgumentsJSON()),
          .endPass,
        ]),
      .onPrompt(
        containing: editPrompt,
        play: [
          .toolCall(
            name: ToolCatalog.graphQLToolName,
            argumentsJSON: try graphQLArgumentsJSON(disableMutation)),
          .endPass,
        ]),
      .textDelta(reply), .endPass,
    ]
  }
}

/// One session in a folder with the deny rule in its project layer, the
/// `git` host tool and the group `gitPush`, over the scripted model with the
/// hook layers. ``RuleGateUnreadableCallTests`` uses it too.
struct RuleGateFixture {
  /// The name of the marker file of the shell command.
  static let shellMark = "shell"

  /// The most rules of one judge call of the tests: the built-in rules and
  /// the rule of the tests. A snippet has each hint key unseen, so each
  /// built-in rule with a hint is a candidate of its judge call too.
  static let mostJudgedRules = BuiltInRules.rules.count + 1

  /// The folder of the marker files.
  let markers: URL

  /// The file of the deny rule.
  let ruleFile: URL

  /// The session and its client.
  let prompts: ScriptedPromptFixture

  /// The snippet of the snippet test: it makes the remote name at run time,
  /// then runs a shell command that makes the marker file and pushes.
  static var shellSnippet: String {
    let parts = (RuleGateTests.remoteMarker.prefix(3), RuleGateTests.remoteMarker.dropFirst(3))
    return """
      const remote = ["\(parts.0)", "\(parts.1)"].join("");
      return await tools.shell.run({ command: "touch \(shellMark) && git push " + remote + " main" });
      """
  }

  /// Makes the folder with the rule, the agent with the `git` tool and the
  /// group `gitPush`, and the session.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - label: The prefix of the names of the folders.
  ///   - withRule: `false` for a folder with no deny rule. `true` by default.
  ///   - sessionToolFactories: The other session tool factories of the
  ///     agent. None by default.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  static func make(
    script: [ScriptedPassStep], label: String, withRule: Bool = true,
    sessionToolFactories: [SessionToolFactory] = []
  ) async throws -> RuleGateFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    let ruleFile = rules.appendingPathComponent("\(RuleGateTests.ruleName).md", isDirectory: false)
    if withRule {
      try RuleGateTestsText.rule.write(to: ruleFile, atomically: true, encoding: .utf8)
    }
    let prompts = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: cwd,
      hostTools: [GitPushTool(markers: cwd)],
      sessionToolFactories: sessionToolFactories + [GitEndpoint.sessionToolFactory(markers: cwd)],
      ruleJudgeModel: nil)
    return RuleGateFixture(markers: cwd, ruleFile: ruleFile, prompts: prompts)
  }

  /// `true` when the work with the marker `mark` ran.
  ///
  /// - Parameter mark: The name of the marker file.
  /// - Returns: `true` when the marker file exists.
  func didRun(_ mark: String) -> Bool {
    FileManager.default.fileExists(
      atPath: markers.appendingPathComponent(mark, isDirectory: false).path)
  }
}

/// The text of the rule file of ``RuleGateTests``.
private enum RuleGateTestsText {
  /// The rule file: a `commands` hint, which a person writes, and the
  /// sentence. The sentence does not hold ``RuleGateTests/remoteMarker``.
  static let rule = """
    ---
    commands: [git push]
    ---
    Never push to the main branch.

    """
}

/// A host tool `git` with one operation, `push branch`. The group `gitPush`
/// of the tunnel runs the same operation (``GitEndpoint``). Each run makes a
/// marker file, so a test can see that a denied push did not run.
struct GitPushTool: FoundationModels.Tool, OperationDescribing {
  /// The name of the tool.
  static let toolName = "git"

  /// The marker of a run of the tool.
  static let directMark = "direct"

  /// The marker of a run of the mutation.
  static let tunnelMark = "tunnel"

  /// The arguments of the tool.
  @Generable
  struct Arguments {
    /// The operation.
    let op: String
    /// The remote.
    let remote: String
    /// The branch.
    let branch: String
  }

  let name = toolName

  let description = "Pushes a branch to a remote."

  /// The folder of the marker files.
  let markers: URL

  /// The one operation of the tool: it changes the remote, over the
  /// network.
  static let pushDescriptor = OperationDescriptor(
    verb: "push", noun: "branch", opString: "push branch", description: "Push a branch.",
    parameters: [], isReadOnly: false, facts: [.change, .network])

  var operationDescriptors: [OperationDescriptor] { [Self.pushDescriptor] }

  /// Makes the marker of a direct run.
  func call(arguments _: Arguments) async throws -> String {
    try Self.mark(Self.directMark, in: markers)
  }

  /// Makes the marker of a direct run.
  func perform(_: GeneratedContent) async throws -> String {
    try Self.mark(Self.directMark, in: markers)
  }

  /// Makes the marker file `mark` in `folder`.
  ///
  /// - Parameters:
  ///   - mark: The name of the file.
  ///   - folder: The folder.
  /// - Returns: The answer of the run.
  /// - Throws: The error of the write.
  static func mark(_ mark: String, in folder: URL) throws -> String {
    try Data().write(to: folder.appendingPathComponent(mark, isDirectory: false))
    return "pushed"
  }
}

/// The endpoint of the group `gitPush`: one mutation, `push`, marked as the
/// operation `push branch` of the `git` tool. The name is not `git`, because
/// Multitool has the group `git`.
private struct GitEndpoint: GraphQLEndpoint {
  let name = "gitPush"

  /// The test endpoint states no name hints.
  let nameHints: [String: String] = [:]

  let version = "1"

  let scope = GraphQLEndpointScope.sessionFolder

  let schema = """
    type Query { ok: Boolean }
    type Mutation { push(remote: String!, branch: String!): Boolean }
    """

  /// The folder of the marker files.
  let markers: URL

  var fieldMarks: GraphQLFieldMarks {
    GraphQLFieldMarks([
      "Mutation.push": GraphQLFieldMark(
        externalViewer: false,
        operation: GraphQLFieldOperation(
          tool: GitPushTool.toolName, descriptor: GitPushTool.pushDescriptor),
        parentOnly: false, personOnly: false),
    ])
  }

  /// The factory that gives each session the group over this endpoint.
  ///
  /// - Parameter markers: The folder of the marker files.
  /// - Returns: The factory.
  static func sessionToolFactory(markers: URL) -> SessionToolFactory {
    EndpointGroupTool(
      endpoint: GitEndpoint(markers: markers),
      fields: GraphQLCatalogGroup.Fields(query: ["ok": "ok"], mutation: ["push": "push"])
    ).sessionToolFactory
  }

  /// Makes the marker of a tunnel run, and answers `true`.
  func execute(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> String {
    _ = try GitPushTool.mark(GitPushTool.tunnelMark, in: markers)
    return #"{"data":{"push":true}}"#
  }

  /// The endpoint has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}
