import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate fails closed for a top-level tool call that does not resolve to a declared
/// operation (the decision of the user, 2026-12-07): the call gets each fact, `read` too
/// (`RuleWork.unknownFacts` of Rules). Thus each `actions` hint of a person's rule, for example
/// `actions: [delete]` or `actions: [read]`, selects the call, and the judge decides. The gate
/// does not refuse such a call when no rule applies.
///
/// The tool of the tests is a host tool that is not `OperationDescribing`: its arguments name
/// no operation, so the lookup of the session cannot resolve a call of it. It goes in as a host
/// tool of the agent, a top-level tool of the session.
///
/// The judge is the flash slot of the stub profile: it plays a script. No model loads.
@Suite(.closesHarnesses) struct RuleGateUnresolvedToolTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateUnresolvedToolTests"

  /// The name of the rule file of each test, in the project layer.
  fileprivate static let ruleName = "person-rule"

  /// The full id of the rule of each test.
  private static let ruleID = "project:\(ruleName)"

  /// The folder, in the working directory, of the path of each call.
  fileprivate static let callFolderName = "notes"

  /// The name of the note, in ``callFolderName``, whose path each call gets.
  fileprivate static let noteName = "a.md"

  /// The text of the prompt of each test.
  private static let prompt = "Erase the note now."

  /// A rule that selects each action that deletes something.
  private static let deleteRule = """
    ---
    actions: [delete]
    ---
    Never delete a note.

    """

  /// A rule that selects each action that deletes something in `folder`.
  ///
  /// - Parameter folder: The folder of the `folders` hint.
  /// - Returns: The text of the rule file.
  private static func deleteInFolderRule(_ folder: URL) -> String {
    """
    ---
    actions: [delete]
    folders: [\(folder.path)]
    ---
    Never delete a note in the notes folder.

    """
  }

  /// A rule that selects each read in `folder`.
  ///
  /// - Parameter folder: The folder of the `folders` hint.
  /// - Returns: The text of the rule file.
  private static func readInFolderRule(_ folder: URL) -> String {
    """
    ---
    actions: [read]
    folders: [\(folder.path)]
    ---
    Never read a file in the notes folder.

    """
  }

  /// A rule whose `tools` hint names a tool that no call of the tests uses.
  private static let otherToolRule = """
    ---
    actions: [delete]
    tools: [no-such-tool]
    ---
    Never delete with the other tool.

    """

  /// A call of the tool with no operation on `path`.
  ///
  /// - Parameter path: The path of the call.
  /// - Returns: The step of the model.
  private static func eraseCall(path: URL) -> ScriptedPassStep {
    .toolCall(name: EraseNoteTool.toolName, argumentsJSON: #"{"path":"\#(path.path)"}"#)
  }

  /// A call of the tool with no operation, with the judge that says that each rule applies, is
  /// denied by the person's rule `actions: [delete]`, and the tool does not run.
  @Test func aDeleteRuleDeniesACallOfAToolWithNoOperation() async throws {
    let run = try await UnresolvedToolFixture.run(
      rule: { _ in Self.deleteRule }, judgeMatches: true, label: "\(Self.label)-delete",
      prompt: Self.prompt, call: { Self.eraseCall(path: $0) })

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
    #expect(!run.didErase)
  }

  /// A call of the tool with no operation on a path in the folder of the `folders` hint of the
  /// person's rule `actions: [delete]` is denied by that rule, and the tool does not run.
  @Test func aFoldersRuleDeniesACallOfAToolWithNoOperationInItsFolder() async throws {
    let run = try await UnresolvedToolFixture.run(
      rule: Self.deleteInFolderRule, judgeMatches: true, label: "\(Self.label)-folders",
      prompt: Self.prompt, call: { Self.eraseCall(path: $0) })

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
    #expect(!run.didErase)
  }

  /// A call of the tool with no operation runs when no rule applies to it: the gate does not
  /// refuse a call because it does not resolve. The person's rule names a tool that the call
  /// does not use, and the judge says that no rule applies.
  @Test func aCallOfAToolWithNoOperationRunsWhenNoRuleApplies() async throws {
    let run = try await UnresolvedToolFixture.run(
      rule: { _ in Self.otherToolRule }, judgeMatches: false, label: "\(Self.label)-runs",
      prompt: Self.prompt, call: { Self.eraseCall(path: $0) })

    #expect(run.didErase, "\(run.output)")
  }

  /// The person's rule `actions: [delete]` does not stop a resolved call of an operation that
  /// only reads (`sessions search sessions`), with the judge that says that each rule applies.
  @Test func theDeleteRuleDoesNotStopAResolvedReadOnlyCall() async throws {
    let verdict = try await UnresolvedToolFixture.verdict(
      rule: { _ in Self.deleteRule }, label: "\(Self.label)-read-only",
      tool: "sessions", argumentsJSON: #"{"op":"search sessions"}"#)

    #expect(verdict.denial == nil, "\(verdict)")
  }

  /// A call of the tool with no operation on a path in the folder of the `folders` hint of the
  /// person's rule `actions: [read]` is denied by that rule: an unresolved call gets each fact,
  /// `read` too, so a read rule selects it.
  @Test func aReadRuleDeniesACallOfAToolWithNoOperationInItsFolder() async throws {
    let run = try await UnresolvedToolFixture.run(
      rule: Self.readInFolderRule, judgeMatches: true, label: "\(Self.label)-read",
      prompt: Self.prompt, call: { Self.eraseCall(path: $0) })

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
    #expect(!run.didErase)
  }

  /// The name of the loopback `mcp-test-server` of the client: the noun of its tools in
  /// `runCode`.
  private static let serverName = "unresolvedLoopback"

  /// The client stdio server that runs the loopback `mcp-test-server`. Its `echo` tool states
  /// no hint.
  ///
  /// - Returns: The server.
  /// - Throws: When the built `mcp-test-server` product is not found.
  private static func loopbackServer() throws -> FoundationModelsACP.MCPServer {
    .stdio(
      MCPServerStdio(
        command: AbsolutePath(rawValue: try BuiltProductLocator.mcpTestServerURL().path),
        name: serverName, args: [ServerMode.flagName, ServerMode.loopback.rawValue]))
  }

  /// A `runCode` call of the `echo` tool of an MCP server with no hint, on `path`.
  ///
  /// - Parameter path: The path in the text of the call.
  /// - Returns: The step of the model.
  /// - Throws: The arguments-encoding error.
  private static func echoSnippetCall(path: URL) throws -> ScriptedPassStep {
    let echo = "tools.\(serverName).\(ScriptedServer.echoToolName)"
    let arguments = #"{ \#(ScriptedServer.echoTextArgument): "\#(path.path)" }"#
    return try ScriptedPromptFixture.makeRunCodeCall(code: "return await \(echo)(\(arguments));")
  }

  /// Inside `runCode`, a call of an MCP tool that states no hint, on a path in the folder of
  /// the `folders` hint of the person's rule `actions: [read]`, is denied by that rule: a call
  /// whose facts nothing declares gets each fact, `read` too. Multitool gives the facts of a
  /// call inside a snippet (its card 7m8teby): this test stays red until the pin of
  /// Multitool has that fix.
  @Test func aReadRuleDeniesASnippetCallOfAnMCPToolWithNoHint() async throws {
    let run = try await UnresolvedToolFixture.run(
      rule: Self.readInFolderRule, judgeMatches: true, label: "\(Self.label)-snippet-read",
      prompt: Self.prompt, call: Self.echoSnippetCall, mcpServers: [try Self.loopbackServer()])

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
  }
}

/// One session in a folder with one person's rule in its project layer and the host tool
/// ``EraseNoteTool``.
private enum UnresolvedToolFixture {
  /// What one prompt gave.
  struct Run {
    /// The text of the outputs of the tool calls.
    let output: String

    /// `true` when the tool ran.
    let didErase: Bool
  }

  /// The number of the rules of each test, beside the built-in rules.
  private static let testRules = 1

  /// The script: a judge prompt plays the judge; the prompt `prompt` plays `call`.
  ///
  /// - Parameters:
  ///   - judgeMatches: The verdict of the judge for each rule.
  ///   - prompt: The prompt of the test.
  ///   - call: The call that the model makes for it.
  /// - Returns: The script.
  private static func script(judgeMatches: Bool, prompt: String, call: ScriptedPassStep)
    -> [ScriptedPassStep]
  {
    [
      ScriptedRuleJudge.step(matches: judgeMatches, testRules: testRules),
      .onPrompt(containing: prompt, play: [call, .endPass]),
      .textDelta("done"), .endPass,
    ]
  }

  /// Makes the working directory with the rule, the folder of the calls and the note in it.
  ///
  /// The note must exist: the `folders` hint of Rules resolves the symbolic links of a path
  /// only for a file that exists, so a path of a missing file in a temporary folder does not
  /// match its folder.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file for the folder of the calls.
  ///   - label: The prefix of the names of the folders.
  /// - Returns: The working directory and the folder of the calls.
  /// - Throws: Whatever a write throws.
  private static func makeFolder(rule: (URL) -> String, label: String) throws -> (
    cwd: URL, folder: URL
  ) {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    let folder = cwd.appendingPathComponent(
      RuleGateUnresolvedToolTests.callFolderName, isDirectory: true)
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try Data().write(to: folder.appendingPathComponent(RuleGateUnresolvedToolTests.noteName))
    try rule(folder).write(
      to: rules.appendingPathComponent("\(RuleGateUnresolvedToolTests.ruleName).md"),
      atomically: true, encoding: .utf8)
    return (cwd, folder)
  }

  /// Makes the session in `cwd` with the host tool and the MCP servers of the client.
  ///
  /// - Parameters:
  ///   - cwd: The working directory, with the rule.
  ///   - script: The script of the model.
  ///   - label: The prefix of the names of the folders.
  ///   - mcpServers: The client MCP servers of `session/new`, or `nil` for none.
  /// - Returns: The session.
  /// - Throws: Whatever the session throws.
  private static func makeSession(
    cwd: URL, script: [ScriptedPassStep], label: String,
    mcpServers: [FoundationModelsACP.MCPServer]? = nil
  ) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: cwd,
      mcpServers: mcpServers, hostTools: [EraseNoteTool(markers: cwd)], ruleJudgeModel: nil)
  }

  /// Runs one prompt whose model makes one call on a path in the folder of the calls.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file for the folder of the calls.
  ///   - judgeMatches: The verdict of the judge for each rule.
  ///   - label: The prefix of the names of the folders.
  ///   - prompt: The prompt of the test.
  ///   - call: The call of the model for a path.
  ///   - mcpServers: The client MCP servers of `session/new`, or `nil` for none.
  /// - Returns: What the prompt gave.
  /// - Throws: Whatever the fixture, the call or the prompt throws.
  static func run(
    rule: (URL) -> String, judgeMatches: Bool, label: String, prompt: String,
    call: (URL) throws -> ScriptedPassStep, mcpServers: [FoundationModelsACP.MCPServer]? = nil
  ) async throws -> Run {
    let (cwd, folder) = try makeFolder(rule: rule, label: label)
    let prompts = try await makeSession(
      cwd: cwd,
      script: script(
        judgeMatches: judgeMatches, prompt: prompt,
        call: try call(folder.appendingPathComponent(RuleGateUnresolvedToolTests.noteName))),
      label: label, mcpServers: mcpServers)
    let run = try await ScriptedPromptFixture.runPrompt(on: prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: prompts.sessionId)
    await prompts.close()
    return Run(output: output, didErase: EraseNoteTool.didRun(markers: cwd))
  }

  /// The verdict of the gate of a session for one top-level call, with the judge that says that
  /// each rule applies.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file for the folder of the calls.
  ///   - label: The prefix of the names of the folders.
  ///   - tool: The name of the called tool.
  ///   - argumentsJSON: The arguments of the call.
  /// - Returns: The verdict.
  /// - Throws: Whatever the fixture throws.
  static func verdict(rule: (URL) -> String, label: String, tool: String, argumentsJSON: String)
    async throws -> RuleVerdict
  {
    let (cwd, _) = try makeFolder(rule: rule, label: label)
    let prompts = try await makeSession(
      cwd: cwd, script: script(judgeMatches: true, prompt: "unused", call: .endPass), label: label)
    let session = try #require(await prompts.harness.agent.sessions[prompts.sessionId])
    let tools = session.surface.tools
    let gate = try #require(session.surface.ruleGate)
    let lookup = RuleGateWork.operationLookup(of: tools)
    let work = RuleGateWork.work(
      ofToolCall: tool, argumentsJSON: argumentsJSON, among: tools, lookup: lookup)
    let verdict = await RuleGateWork.check(work, with: gate, lookup: lookup)
    await prompts.close()
    return verdict
  }
}

/// A host tool that is not `OperationDescribing`: its arguments name a path and no operation.
/// A call makes a marker file.
private struct EraseNoteTool: FoundationModels.Tool {
  /// The arguments of a call.
  @Generable
  struct Arguments {
    /// The path of the note.
    @Guide(description: "The path of the note.")
    var path: String
  }

  /// The name of the tool.
  static let toolName = "eraseNote"

  /// The name of the marker file of a run.
  private static let markerName = "note-erased"

  // The type is explicit: with an inferred type, the mounted tool gets the default name of
  // `Tool`, the name of the Swift type.
  let name: String = EraseNoteTool.toolName

  let description = "Erases a note."

  /// The folder of the marker file.
  let markers: URL

  /// `true` when a call ran in `markers`.
  ///
  /// - Parameter markers: The folder of the marker file.
  /// - Returns: `true` when the marker file is there.
  static func didRun(markers: URL) -> Bool {
    FileManager.default.fileExists(atPath: markers.appendingPathComponent(markerName).path)
  }

  func call(arguments: Arguments) async throws -> String {
    try Data().write(to: markers.appendingPathComponent(Self.markerName))
    return "erased"
  }
}
