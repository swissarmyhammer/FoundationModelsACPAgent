import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Operations
import Testing

@testable import FoundationModelsACPAgent

/// A rule whose `commands` hint names the long form of an operation holds for
/// the short form and for a verb synonym of that operation (card ^z8700f2).
/// A model can send `edit` or `change` in place of `edit note`, as the model
/// form of the golden window shows it. The gate gets the declared operation
/// that the tool resolves the call to, or no operation words when the call
/// does not resolve; it never gets the raw words of the call, which a hint can
/// miss. So the hint filter keeps the rule, and the judge denies the call.
///
/// The judge is the flash slot of the stub profile: it says that each rule of
/// each judge call applies. No model loads.
@Suite(.closesHarnesses) struct RuleGateShortFormTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateShortFormTests"

  /// The id of the rule on the `notes` host tool.
  fileprivate static let notesRuleID = "project:no-note-edit"

  /// The id of the rule on the `files` group of `runCode`.
  fileprivate static let filesRuleID = "project:no-file-edit"

  /// The id of the rule on the `push branch` operation of the `remotes`
  /// group of the model tool `graphql`.
  fileprivate static let remotesRuleID = "project:no-branch-push"

  /// The most rules of one judge call: the built-in rules and the three
  /// rules of the suite.
  private static let mostJudgedRules = BuiltInRules.rules.count + 3

  /// The name of the file that the snippet edits.
  fileprivate static let editedFileName = "a.txt"

  /// The text of the file before the snippet edits it.
  fileprivate static let originalText = "before\n"

  /// The steps that answer a judge prompt: the branch of the highest label of
  /// the prompt plays.
  private static let judgeSteps = ScriptedRuleJudge.steps(
    matches: true, mostRules: mostJudgedRules)

  /// The script: a judge prompt plays the judge; the prompt `prompt` plays
  /// `call`.
  ///
  /// - Parameters:
  ///   - prompt: The prompt of the test.
  ///   - call: The call that the model makes for it.
  /// - Returns: The script.
  private static func script(prompt: String, call: ScriptedPassStep) -> [ScriptedPassStep] {
    [
      .onPrompt(containing: ScriptedRuleJudge.marker, play: judgeSteps),
      .onPrompt(containing: prompt, play: [call, .endPass]),
      .textDelta("done"), .endPass,
    ]
  }

  /// Runs one prompt whose model makes `call`, and gives the text of the
  /// outputs of the calls and the fixture.
  ///
  /// - Parameters:
  ///   - call: The call of the model.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The output text and the fixture.
  /// - Throws: Whatever the fixture or the prompt throws.
  private static func run(_ call: ScriptedPassStep, name: String) async throws -> (
    output: String, fixture: ShortFormFixture
  ) {
    let prompt = "Edit the note now (\(name))."
    let fixture = try await ShortFormFixture.make(
      script: script(prompt: prompt, call: call), label: "\(label)-\(name)")
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    await fixture.prompts.close()
    return (output, fixture)
  }

  /// A model call of a host operation tool with the short form `edit`, the
  /// form that the schema of the tool gives, is denied by the rule whose hint
  /// names `notes edit note`, and the operation does not run.
  @Test func theShortFormOfAModelCallIsDeniedByTheLongFormHint() async throws {
    let (output, fixture) = try await Self.run(
      .toolCall(name: NotesTestTool.name, argumentsJSON: #"{"op":"edit","text":"x"}"#),
      name: "direct")

    #expect(output.contains(Self.notesRuleID), "\(output)")
    #expect(!fixture.didEditNote)
  }

  /// The work of a call with a verb synonym or the long form, which the
  /// schema of a constrained model does not give but a snippet or an
  /// unconstrained model can, is denied by the real gate of the session for
  /// the rule whose hint names `notes edit note`.
  @Test(arguments: ["change", "edit note"])
  func anotherFormOfACallIsDeniedByTheGateOfTheSession(op: String) async throws {
    let fixture = try await ShortFormFixture.make(
      script: Self.script(prompt: "unused", call: .endPass),
      label: "\(Self.label)-form-\(op.replacingOccurrences(of: " ", with: "-"))")
    let session = try #require(
      await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    let tools = session.surface.tools
    let gate = try #require(session.surface.ruleGate)
    let lookup = RuleGateWork.operationLookup(of: tools)
    let work = RuleGateWork.work(
      ofToolCall: NotesTestTool.name, argumentsJSON: #"{"op":"\#(op)","text":"x"}"#,
      among: tools, lookup: lookup)

    let verdict = await RuleGateWork.check(work, with: gate, lookup: lookup)
    await fixture.prompts.close()

    #expect(verdict.denial?.message.contains(Self.notesRuleID) == true, "\(verdict)")
  }

  /// A call inside a snippet of the `files` group, whose `op` is the name of
  /// the binding, is denied by the rule whose hint names `files edit file`,
  /// and the file keeps its text.
  @Test func aSnippetCallIsDeniedByTheLongFormHint() async throws {
    let (output, fixture) = try await Self.run(
      try ScriptedPromptFixture.makeRunCodeCall(code: Self.editSnippet), name: "snippet")

    #expect(output.contains(Self.filesRuleID), "\(output)")
    #expect(try fixture.editedFileText() == Self.originalText)
  }

  /// A read of a file inside a snippet runs `read file`, not `edit file`, so
  /// the rule whose hint names `files edit file` is not a candidate of it:
  /// the read is not denied (Multitool e48b0915 gives the operation of a
  /// verb, `InnerCall.operation`).
  @Test func aSnippetReadIsNotDeniedByTheEditHint() async throws {
    let (output, _) = try await Self.run(
      try ScriptedPromptFixture.makeRunCodeCall(code: Self.readSnippet), name: "snippet-read")

    #expect(!output.contains(Self.filesRuleID), "\(output)")
  }

  /// A mutation of a group of the model tool `graphql` with no field mark
  /// reaches the rule check as an unresolved field: no `commands` hint drops
  /// a rule, the judge sees each rule, and the rule denies the field, which
  /// gets no call. It needs `GraphQLFieldCheck.checkUnresolved(_:)` of Extras
  /// and its implementation in the `RuleGateFieldCheck` of Rules.
  @Test func anUnmarkedMutationFieldReachesTheRuleCheck() async throws {
    let fixture = try await ShortFormFixture.make(
      script: Self.script(prompt: "unused", call: .endPass), label: "\(Self.label)-unmarked")
    let tool = try await GraphQLToolCalls.tool(of: fixture.prompts)

    let response = try await ModelRun.run(in: fixture.prompts.sessionId) {
      try await tool.call(
        arguments: GraphQLArguments(query: #"mutation { remotes { forget(name: "origin") { name } } }"#))
    }
    await fixture.prompts.close()

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
    #expect(!fixture.probe.current.ranFields.contains(RemotesTestGroup.forgetField))
  }

  /// The snippet that reads ``editedFileName``.
  private static let readSnippet = """
    return await tools.files.read({ path: "\(editedFileName)" });
    """

  /// The snippet that edits ``editedFileName``.
  private static let editSnippet = """
    return await tools.files.edit({ path: "\(editedFileName)", find: ["before"], \
    replace: ["after"] });
    """

  /// The `push` mutation of the `remotes` group.
  private static let pushMutation =
    #"mutation { remotes { push(remote: "upstream", branch: "topic") } }"#

  /// Under the `tools: [files]` filter of a session agent, the registry of
  /// the session is a filtered copy. It keeps the checks of the gate: a
  /// snippet call that a rule denies is still denied, and a mutation of a
  /// group of `graphql` is still checked and denied.
  @Test func theFilterOfASessionAgentKeepsTheChecksOfTheGate() async throws {
    let prompt = "Edit the file under the filter."
    let fixture = try await ShortFormFixture.make(
      script: Self.script(
        prompt: prompt, call: try ScriptedPromptFixture.makeRunCodeCall(code: Self.editSnippet)),
      label: "\(Self.label)-filter", sessionAgentKeys: ["tools: [files]"])

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.prompts.sessionId)
    let tool = try await GraphQLToolCalls.tool(of: fixture.prompts)
    let response = try await ModelRun.run(in: fixture.prompts.sessionId) {
      try await tool.call(arguments: GraphQLArguments(query: Self.pushMutation))
    }
    await fixture.prompts.close()

    #expect(output.contains(Self.filesRuleID), "\(output)")
    #expect(try fixture.editedFileText() == Self.originalText)
    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
    #expect(!fixture.probe.current.ranFields.contains(RemotesTestGroup.pushField))
  }

  /// The registry of a child agent run is a filtered copy of the registry of
  /// the root session. It keeps the inner call check: a snippet call of the
  /// child that a rule denies is still denied, and the file keeps its text.
  @Test func theRegistryOfAChildRunKeepsTheInnerCallCheck() async throws {
    let childAgent = "file-editor"
    let rootMarker = "ROOT-STARTS-A-FILE-EDITING-CHILD"
    let childMarker = "CHILD-EDITS-THE-FILE"
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: ScriptedRuleJudge.marker, play: Self.judgeSteps),
      .onPrompt(
        containing: childMarker,
        play: [try ScriptedPromptFixture.makeRunCodeCall(code: Self.editSnippet), .endPass]),
      .onPrompt(
        containing: rootMarker,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childMarker), .endPass]),
      .textDelta("done"), .endPass,
    ]
    let fixture = try await ShortFormFixture.make(
      script: script, label: "\(Self.label)-child", childAgent: childAgent)
    let root = fixture.prompts.sessionId
    let prompt = Task {
      try await fixture.prompts.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: rootMarker))
    }

    let updates = try await fixture.prompts.collector.wait(for: "the call of the child ends") {
      ChildRunMarketplaceTests.endedCalls(in: $0, otherThan: root) >= 1
    }
    let child = try #require(updates.first { $0.sessionId != root }?.sessionId)
    let output = try ToolOutputText.of(updates, in: child)
    prompt.cancel()
    await fixture.prompts.close()

    #expect(output.contains(Self.filesRuleID), "\(output)")
    #expect(try fixture.editedFileText() == Self.originalText)
  }

  /// A marked mutation of a group of the model tool `graphql` has no
  /// operation words for the `commands` hint yet, so the hint never drops a
  /// rule for it: the rule whose hint names `remotes push branch` reaches the
  /// judge and denies the field, and the field gets no call.
  @Test func aMutationFieldIsDeniedByTheLongFormHint() async throws {
    let fixture = try await ShortFormFixture.make(
      script: Self.script(prompt: "unused", call: .endPass), label: "\(Self.label)-graphql")
    let tool = try await GraphQLToolCalls.tool(of: fixture.prompts)

    let response = try await ModelRun.run(in: fixture.prompts.sessionId) {
      try await tool.call(
        arguments: GraphQLArguments(
          query: #"mutation { remotes { push(remote: "upstream", branch: "topic") } }"#))
    }
    await fixture.prompts.close()

    #expect(response.contains(Self.remotesRuleID), "\(response)")
    #expect(!fixture.probe.current.ranFields.contains(RemotesTestGroup.pushField))
  }
}

/// One session in a folder with the three rules of ``RuleGateShortFormTests``
/// in its project layer, the file that a snippet edits, the `notes` host
/// tool, and the `remotes` group in its registry.
private struct ShortFormFixture {
  /// The working directory.
  let cwd: URL

  /// The session and its client.
  let prompts: ScriptedPromptFixture

  /// The probe of the `remotes` group of the session.
  let probe: RemotesProbe

  /// The id of the session agent `AGENT.md` of a fixture with one.
  static let sessionAgentID = "gate-probe"

  /// `true` when the `edit note` operation ran.
  var didEditNote: Bool {
    FileManager.default.fileExists(atPath: NotesTestTool.markerFile(in: cwd).path)
  }

  /// The text of the file that the snippet edits.
  ///
  /// - Returns: The text.
  /// - Throws: The error of the read.
  func editedFileText() throws -> String {
    try String(
      contentsOf: cwd.appendingPathComponent(RuleGateShortFormTests.editedFileName),
      encoding: .utf8)
  }

  /// Makes the folder with the rules and the file, the agent with the
  /// `notes` tool, and the session.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - label: The prefix of the names of the folders.
  ///   - sessionAgentKeys: The frontmatter keys of a session agent
  ///     `AGENT.md` in the folder, or `nil` for no session agent.
  ///   - childAgent: The id of a project agent that the session can start,
  ///     or `nil` for none.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  static func make(
    script: [ScriptedPassStep], label: String, sessionAgentKeys: [String]? = nil,
    childAgent: String? = nil
  ) async throws -> ShortFormFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    if let sessionAgentKeys {
      try AgentFolderFixture.writeDocument(
        AgentFolderFixture.document(
          id: sessionAgentID, description: "The session agent of the test.",
          extraKeys: sessionAgentKeys, body: AgentFolderFixture.defaultBody),
        in: cwd)
    }
    if let childAgent {
      try AgentsToolTests.writeAgent(named: childAgent, in: cwd)
    }
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try ShortFormRuleText.notes.write(
      to: rules.appendingPathComponent("no-note-edit.md"), atomically: true, encoding: .utf8)
    try ShortFormRuleText.files.write(
      to: rules.appendingPathComponent("no-file-edit.md"), atomically: true, encoding: .utf8)
    try ShortFormRuleText.remotes.write(
      to: rules.appendingPathComponent("no-branch-push.md"), atomically: true, encoding: .utf8)
    try RuleGateShortFormTests.originalText.write(
      to: cwd.appendingPathComponent(RuleGateShortFormTests.editedFileName), atomically: true,
      encoding: .utf8)
    let probe = RemotesProbe()
    let prompts = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: cwd,
      hostTools: [try NotesTestTool.make(markers: cwd)],
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)],
      ruleJudgeModel: nil)
    return ShortFormFixture(cwd: cwd, prompts: prompts, probe: probe)
  }
}

/// The texts of the rule files of ``RuleGateShortFormTests``: each `commands`
/// hint names the long form of the operation.
private enum ShortFormRuleText {
  /// The rule on the `edit note` operation of the `notes` host tool.
  static let notes = """
    ---
    commands: [notes edit note]
    ---
    Never edit a note.

    """

  /// The rule on the `edit file` operation of the `files` group.
  static let files = """
    ---
    commands: [files edit file]
    ---
    Never edit a file.

    """

  /// The rule on the `push branch` operation of the `remotes` group.
  static let remotes = """
    ---
    commands: [remotes push branch]
    ---
    Never push a branch to a remote.

    """
}

/// The `notes` host tool: an operation tool with one operation, `edit note`,
/// that makes a marker file.
private enum NotesTestTool {
  /// The name of the tool.
  static let name = "notes"

  /// The name of the marker file of a run.
  static let markerName = "note-edited"

  /// The marker file of a run in a folder.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The file.
  static func markerFile(in folder: URL) -> URL {
    folder.appendingPathComponent(markerName, isDirectory: false)
  }

  /// Makes the tool.
  ///
  /// - Parameter markers: The folder of the marker file.
  /// - Returns: The tool.
  /// - Throws: The error of the schema of the operation tool.
  static func make(markers: URL) throws -> OperationTool<NotesTestContext> {
    try OperationTool(
      name: name, description: "Edits the notes.", context: NotesTestContext(markers: markers),
      operations: [AnyOperation(EditTestNote.self)])
  }
}

/// The context of the `notes` host tool.
struct NotesTestContext: Sendable {
  /// The folder of the marker file.
  let markers: URL
}

/// The one operation of the `notes` host tool: it edits a note.
@Generable
@Operation(verb: "edit", noun: "note", description: "Edit a note.", exposure: .tool)
struct EditTestNote {
  @Guide(description: "The new text of the note.")
  var text: String
}

extension EditTestNote {
  /// Makes the marker file of a run.
  func execute(in context: NotesTestContext) async throws -> String {
    try Data().write(to: NotesTestTool.markerFile(in: context.markers))
    return "edited"
  }
}
