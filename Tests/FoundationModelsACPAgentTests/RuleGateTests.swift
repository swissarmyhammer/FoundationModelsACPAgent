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
/// to main from a model tool call. The denial names the rule, and nothing ran.
///
/// The judge is a ``ScriptedRuleJudge``: it says that each rule of the call
/// applies when the action holds ``remoteMarker``, else that no rule applies.
/// No model loads.
@Suite(.closesHarnesses) struct RuleGateTests {
  /// The name of the deny rule of the tests, in the project layer.
  fileprivate static let ruleName = "no-push-to-main"

  /// The full id of the deny rule.
  private static let ruleID = "project:no-push-to-main"

  /// The remote of each push of the tests. The rule sentence does not hold
  /// it, so the judge sees it only in an action that names it.
  fileprivate static let remoteMarker = "origin"

  /// The prompt that makes the model call the `git` tool.
  private static let directPrompt = "Push the branch with the git tool."

  /// The answer of each other pass.
  private static let reply = "done"

  /// The arguments of the direct call of the `git` tool.
  private static let directArgumentsJSON =
    #"{"op":"push branch","remote":"origin","branch":"main"}"#

  /// The arguments of a `rules` call that disables the rule with the alias
  /// `change` of the verb `edit`.
  private static let aliasEditArgumentsJSON =
    #"{"op":"change rule","id":"no-push-to-main","enabled":false}"#

  /// A model tool call of a push to main does not run: the tool gets no
  /// call, and the model gets the denial with the rule id.
  @Test
  func aPushToMainFromAModelToolCallIsDenied() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(), label: "RuleGateTests-direct")

    let run = try await ScriptedPromptFixture.runPrompt(
      on: fixture.prompts, text: Self.directPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()

    #expect(output.contains("Denied by rule \(Self.ruleID)"))
    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// When the judge fails, a push to main is denied: a check never allows
  /// in silence.
  @Test
  func aPushToMainIsDeniedWhenTheJudgeFails() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(), label: "RuleGateTests-judge-fails", judge: .failing)

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.directPrompt)
    await fixture.prompts.close()

    #expect(!fixture.didRun(GitPushTool.directMark))
  }

  /// A `rules` call with an alias of an edit is a change of a rule, so
  /// Rules gives it only the hard check: the work has the op that the tool
  /// resolves the alias to.
  @Test
  func aRulesCallWithAnAliasOfAnEditIsARuleEdit() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.makeScript(), label: "RuleGateTests-alias")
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
      script: makeScript(), label: label)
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
      script: Self.makeScript(), label: label)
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

  /// The script of the standard and the flash slot: each test prompt plays its
  /// call; each other pass plays the reply.
  ///
  /// - Returns: The script.
  /// - Throws: When the arguments of the `runCode` call cannot be encoded.
  private static func makeScript() throws -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: directPrompt,
        play: [
          .toolCall(name: GitPushTool.toolName, argumentsJSON: directArgumentsJSON), .endPass,
        ]),
      .textDelta(reply), .endPass,
    ]
  }
}

/// One session in a folder with the deny rule in its project layer and the
/// `git` host tool, over the scripted model with the
/// hook layers.
struct RuleGateFixture {
  /// The folder of the marker files.
  let markers: URL

  /// The file of the deny rule.
  let ruleFile: URL

  /// The session and its client.
  let prompts: ScriptedPromptFixture

  /// Makes the folder with the rule, the agent with the `git` tool, and the
  /// session.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - label: The prefix of the names of the folders.
  ///   - withRule: `false` for a folder with no deny rule. `true` by default.
  ///   - sessionToolFactories: The other session tool factories of the
  ///     agent. None by default.
  ///   - judge: The judge of the rules. By default, each rule applies to an
  ///     action with ``RuleGateTests/remoteMarker``, and no rule applies to
  ///     another action.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  static func make(
    script: [ScriptedPassStep], label: String, withRule: Bool = true,
    sessionToolFactories: [SessionToolFactory] = [],
    judge: ScriptedRuleJudge = .objects(to: RuleGateTests.remoteMarker)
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
      sessionToolFactories: sessionToolFactories,
      ruleJudgeModel: judge)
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

/// A host tool `git` with one operation, `push branch`. Each run makes a
/// marker file, so a test can see that a denied push did not run.
struct GitPushTool: FoundationModels.Tool, OperationDescribing {
  /// The name of the tool.
  static let toolName = "git"

  /// The marker of a run of the tool.
  static let directMark = "direct"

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
