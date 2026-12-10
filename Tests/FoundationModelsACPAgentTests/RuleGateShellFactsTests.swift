import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate fails closed for a shell command and for a GraphQL subscription (card
/// ^1rs9t06). No step can know what a command does, so the command has each fact
/// (`RuleWork.unknownFacts`): each `actions` hint of a person's rule selects it. A
/// `commands` hint still reads the words of the command.
///
/// A command comes through two doors: the top-level `shell` tool, which a host gives, and
/// `tools.shell.execute` inside a `runCode` snippet.
///
/// The judge is the flash slot of the stub profile: it plays a script. No model loads.
@Suite(.closesHarnesses) struct RuleGateShellFactsTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateShellFactsTests"

  /// The name of the rule file of each test, in the project layer.
  fileprivate static let ruleName = "person-rule"

  /// The full id of the rule of each test.
  private static let ruleID = "project:\(ruleName)"

  /// The folder, in the working directory, of the file that a command reads.
  fileprivate static let secretsFolderName = "secrets"

  /// The file, in ``secretsFolderName``, that a command reads.
  fileprivate static let secretName = "key.txt"

  /// The marker file that a command makes when it runs.
  fileprivate static let markerName = "command-ran"

  /// A command that makes the marker file, then reads the secret file.
  private static let catCommand = "touch \(markerName) && cat \(secretsFolderName)/\(secretName)"

  /// A command that makes the marker file, then pushes.
  private static let pushCommand = "touch \(markerName) && git push origin main"

  /// A command that only makes the marker file.
  private static let harmlessCommand = "touch \(markerName)"

  /// A rule that selects each read in the secrets folder.
  ///
  /// - Parameter folder: The secrets folder.
  /// - Returns: The text of the rule file.
  private static func readSecretsRule(_ folder: URL) -> String {
    """
    ---
    actions: [read]
    folders: [\(folder.path)]
    ---
    Never read a file in the secrets folder.

    """
  }

  /// A rule with a `commands` hint on a push.
  private static let pushRule = """
    ---
    commands: [git push]
    ---
    Never push to the main branch.

    """

  /// A rule that selects each action that deletes something.
  private static let deleteRule = """
    ---
    actions: [delete]
    ---
    Never delete a note.

    """

  /// A person's rule `actions: [read]` with `folders` refuses a `cat` of a file there.
  @Test(arguments: ShellDoor.allCases)
  func aReadRuleRefusesACatOfAFileInItsFolder(door: ShellDoor) async throws {
    let run = try await ShellFactsFixture.run(
      rule: Self.readSecretsRule, judgeMatches: true, label: "\(Self.label)-read-\(door)",
      call: try door.call(command: Self.catCommand))

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
    #expect(!run.didRun)
  }

  /// A person's `commands: [git push]` rule refuses a `git push`.
  @Test(arguments: ShellDoor.allCases)
  func aCommandsRuleRefusesAPush(door: ShellDoor) async throws {
    let run = try await ShellFactsFixture.run(
      rule: { _ in Self.pushRule }, judgeMatches: true, label: "\(Self.label)-push-\(door)",
      call: try door.call(command: Self.pushCommand))

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
    #expect(!run.didRun)
  }

  /// The `commands` hint reads the command also when the call of the top-level tool gives it
  /// under an alias of the `command` parameter.
  @Test func aCommandsRuleRefusesAPushUnderAnAliasOfTheCommandParameter() async throws {
    let run = try await ShellFactsFixture.run(
      rule: { _ in Self.pushRule }, judgeMatches: true, label: "\(Self.label)-alias",
      call: try ShellDoor.direct.call(command: Self.pushCommand, parameter: "cmd"))

    #expect(run.output.contains(Self.ruleID), "\(run.output)")
    #expect(!run.didRun)
  }

  /// A harmless command runs when no rule applies to it: the gate does not refuse a command
  /// because it has each fact.
  @Test(arguments: ShellDoor.allCases)
  func aHarmlessCommandRunsWhenNoRuleApplies(door: ShellDoor) async throws {
    let run = try await ShellFactsFixture.run(
      rule: Self.readSecretsRule, judgeMatches: false, label: "\(Self.label)-runs-\(door)",
      call: try door.call(command: Self.harmlessCommand))

    #expect(run.didRun, "\(run.output)")
  }

  /// A person's rule `actions: [delete]` selects a GraphQL subscription of the model tool
  /// `graphql`: a subscription is not a read.
  @Test func aDeleteRuleSelectsAGraphQLSubscriptionOfTheModel() async throws {
    let verdict = try await ShellFactsFixture.verdict(
      rule: Self.deleteRule, label: "\(Self.label)-subscription"
    ) { tools, lookup in
      RuleGateWork.work(
        ofToolCall: ToolCatalog.graphQLToolName,
        argumentsJSON: #"{"query":"subscription { notes { changed } }"}"#, among: tools,
        lookup: lookup)
    }

    #expect(verdict.denial?.message.contains(Self.ruleID) == true, "\(verdict)")
  }

  /// A person's rule `actions: [delete]` selects a `tools.graphql` subscription inside a
  /// snippet by the facts that Multitool gives for the call.
  @Test func aDeleteRuleSelectsAGraphQLSubscriptionInsideASnippet() async throws {
    let verdict = try await ShellFactsFixture.verdict(
      rule: Self.deleteRule, label: "\(Self.label)-snippet-subscription"
    ) { _, _ in
      RuleGateWork.work(
        of: InnerCall(
          path: ToolCatalog.graphQLToolName, op: ToolCatalog.graphQLToolName,
          argumentsJSON: #"{"query":"subscription { notes { changed } }"}"#,
          facts: OperationFact.allCases))
    }

    #expect(verdict.denial?.message.contains(Self.ruleID) == true, "\(verdict)")
  }
}

/// A way for a model to run a shell command.
enum ShellDoor: CaseIterable, Sendable {
  /// A call of the top-level `shell` tool.
  case direct

  /// A call of `tools.shell.execute` inside a `runCode` snippet.
  case snippet

  /// The step of the model that runs `command` through this door.
  ///
  /// - Parameters:
  ///   - command: The command. It holds no quote.
  ///   - parameter: The key that gives the command to the top-level tool.
  /// - Returns: The step.
  /// - Throws: The arguments-encoding error.
  func call(command: String, parameter: String = "command") throws -> ScriptedPassStep {
    switch self {
    case .direct:
      .toolCall(name: "shell", argumentsJSON: #"{"op":"run shell","\#(parameter)":"\#(command)"}"#)
    case .snippet:
      try ScriptedPromptFixture.makeRunCodeCall(
        code: #"return await tools.shell.execute({ command: "\#(command)" });"#)
    }
  }
}

/// One session in a folder with one person's rule in its project layer, a secret file, and
/// the top-level `shell` tool of Multitool as a host tool.
private enum ShellFactsFixture {
  /// What one prompt gave.
  struct Run {
    /// The text of the outputs of the tool calls.
    let output: String

    /// `true` when the command ran.
    let didRun: Bool
  }

  /// The text of the prompt of each test.
  private static let prompt = "Run the command now."

  /// The number of the rules of each test, beside the built-in rules.
  private static let testRules = 1

  /// Makes the session in a new folder with the secret file and the rule.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file for the secrets folder.
  ///   - judgeMatches: The verdict of the judge for each rule.
  ///   - label: The prefix of the names of the folders.
  ///   - call: The call that the model makes for ``prompt``.
  /// - Returns: The session and its working directory.
  /// - Throws: Whatever a write, the tool or the session throws.
  private static func make(
    rule: (URL) -> String, judgeMatches: Bool, label: String, call: ScriptedPassStep
  ) async throws -> (prompts: ScriptedPromptFixture, cwd: URL) {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    let secrets = cwd.appendingPathComponent(
      RuleGateShellFactsTests.secretsFolderName, isDirectory: true)
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: secrets, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try Data("secret".utf8).write(
      to: secrets.appendingPathComponent(RuleGateShellFactsTests.secretName))
    try rule(secrets).write(
      to: rules.appendingPathComponent("\(RuleGateShellFactsTests.ruleName).md"),
      atomically: true, encoding: .utf8)
    let shell = try ShellTool(
      store: try ShellStore(storeDirectory: makeResolvedDirectory(label: "\(label)-store")),
      defaultWorkingDirectory: cwd)
    let script: [ScriptedPassStep] = [
      ScriptedRuleJudge.step(matches: judgeMatches, testRules: testRules),
      .onPrompt(containing: prompt, play: [call, .endPass]),
      .textDelta("done"), .endPass,
    ]
    let prompts = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: cwd,
      hostTools: [shell], ruleJudgeModel: nil)
    return (prompts, cwd)
  }

  /// Runs one prompt whose model makes one call.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file for the secrets folder.
  ///   - judgeMatches: The verdict of the judge for each rule.
  ///   - label: The prefix of the names of the folders.
  ///   - call: The call of the model.
  /// - Returns: What the prompt gave.
  /// - Throws: Whatever the fixture or the prompt throws.
  static func run(
    rule: (URL) -> String, judgeMatches: Bool, label: String, call: ScriptedPassStep
  ) async throws -> Run {
    let (prompts, cwd) = try await make(
      rule: rule, judgeMatches: judgeMatches, label: label, call: call)
    let run = try await ScriptedPromptFixture.runPrompt(on: prompts, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: prompts.sessionId)
    await prompts.close()
    let marker = cwd.appendingPathComponent(RuleGateShellFactsTests.markerName)
    return Run(output: output, didRun: FileManager.default.fileExists(atPath: marker.path))
  }

  /// The verdict of the gate of a session for one work, with the judge that says that each
  /// rule applies.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file.
  ///   - label: The prefix of the names of the folders.
  ///   - work: Makes the work from the tools of the session and their lookup.
  /// - Returns: The verdict.
  /// - Throws: Whatever the fixture throws.
  static func verdict(
    rule: String, label: String,
    work: ([any FoundationModels.Tool], OperationLookup) -> RuleWork
  ) async throws -> RuleVerdict {
    let (prompts, _) = try await make(
      rule: { _ in rule }, judgeMatches: true, label: label, call: .endPass)
    let session = try #require(await prompts.harness.agent.sessions[prompts.sessionId])
    let tools = session.surface.tools
    let gate = try #require(session.surface.ruleGate)
    let lookup = RuleGateWork.operationLookup(of: tools)
    let verdict = await RuleGateWork.check(work(tools, lookup), with: gate, lookup: lookup)
    await prompts.close()
    return verdict
  }
}
