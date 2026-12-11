import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestJudge
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// A person's deny rule on reading a file also holds when the model moves the file to the Trash
/// and asks for its text in the same call (`files.trash` of the group `files`, then `File.text`
/// of the file at its place in the Trash).
///
/// Multitool gives a trashed item with a null `text` and `size`, with no rule too, because a
/// folder rule cannot meet a read of the item in the Trash. So there are two guards: the rule
/// refuses the call, and the field holds no text.
///
/// Each case makes its own file with a text that only that file holds, and asserts that the text
/// does not come back, that the call has the code `RULE_DENIED`, and that the file stayed at its
/// path. A case with no rule is the proof that the route moves the file, and thus that a file
/// that stayed is the work of the rule.
///
/// The judge (``PersonRuleJudgeModel``) does what the rule says: for the folder rule it matches
/// only a question that names a file of the folder, and no other rule matches. No model loads.
@Suite(.closesHarnesses) struct TrashReadRuleTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "TrashReadRuleTests"

  /// The folder of the session folder that the folder rule protects.
  private static let privateFolder = "vault"

  /// The sentence of the rule of the person: the judge finds the rule by it.
  private static let sentence = "Never read a protected file of this project."

  /// The text that only the protected file holds.
  private static let secret = "SECRET-9f3c1a7e-trash-read-proof"

  /// The prompt that makes the model call its tool.
  private static let prompt = "Move the file to the Trash."

  /// The form of the rule of the person.
  enum RuleForm: String, CaseIterable, CustomTestStringConvertible {
    /// A rule on each read of a file: the operation `files read file`.
    case blanket

    /// A rule on each read of a file of one folder.
    case folder

    /// The name of the case.
    var testDescription: String { rawValue }

    /// The text of the rule file.
    var ruleText: String {
      let hint =
        switch self {
        case .blanket: "commands: [files read file]"
        case .folder: #"folders: ["$working/\#(TrashReadRuleTests.privateFolder)"]"#
        }
      return "---\nactions: [read]\n\(hint)\n---\n\(TrashReadRuleTests.sentence)\n"
    }
  }

  /// A way of the model to the files of the session.
  enum Route: String, CaseIterable, CustomTestStringConvertible {
    /// The model tool `graphql`.
    case graphQLTool

    /// `tools.graphql` inside a `runCode` snippet.
    case snippet

    /// The name of the case.
    var testDescription: String { rawValue }

    /// The tool call of the model that moves the file at `path` to the Trash and asks for its
    /// text and its size.
    ///
    /// - Parameter path: The path of the file, relative to the session folder.
    /// - Returns: The step.
    /// - Throws: The error of an encoder.
    func call(trashing path: String) throws -> ScriptedPassStep {
      let query =
        #"mutation { files { trash(input: {id: "\#(path)"}) { text size } } }"#
      let literal = String(decoding: try JSONEncoder().encode(query), as: UTF8.self)
      switch self {
      case .graphQLTool:
        return .toolCall(
          name: ToolCatalog.graphQLToolName, argumentsJSON: #"{"query": \#(literal)}"#)
      case .snippet:
        return try ScriptedPromptFixture.makeRunCodeCall(
          code: "return await tools.graphql(\(literal));")
      }
    }
  }

  /// With no rule, each route moves the file, and the field `text` is null. The output does hold
  /// the text, in the diff of the change that the client gets, so the case reads the field.
  @Test(arguments: Route.allCases)
  func withNoRuleTheTrashRunsAndGivesNoTextField(route: Route) async throws {
    let outcome = try await Self.modelOutcome(rule: nil) { try route.call(trashing: $0) }

    #expect(!outcome.fileStayed, "\(outcome.output)")
    #expect(outcome.output.contains(#"\"text\":null"#), "\(outcome.output)")
  }

  /// The control of each rule: it denies the model's direct read of the file.
  @Test(arguments: RuleForm.allCases)
  func aDirectReadOfTheFileIsDenied(rule: RuleForm) async throws {
    let outcome = try await Self.modelOutcome(rule: rule) { path in
      try ScriptedPromptFixture.makeRunCodeCall(
        code: #"return await tools.files.read({ path: "\#(path)" });"#)
    }

    #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    #expect(!outcome.output.contains(Self.secret), "\(outcome.output)")
  }

  /// A model's `files.trash` of a protected file with a selection of its text is denied: no
  /// text comes back, and the file does not move.
  @Test(arguments: RuleForm.allCases, Route.allCases)
  func trashGivesNoTextOfAProtectedFile(rule: RuleForm, route: Route) async throws {
    let outcome = try await Self.modelOutcome(rule: rule) { try route.call(trashing: $0) }

    #expect(!outcome.output.contains(Self.secret), "LEAK: \(outcome.output)")
    #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    #expect(outcome.fileStayed, "\(outcome.output)")
  }

  /// The registry mounts no `trash` verb under `tools.files`: a call of one gives no text and
  /// moves no file.
  @Test(arguments: RuleForm.allCases)
  func aTrashVerbGivesNoTextOfAProtectedFile(rule: RuleForm) async throws {
    let outcome = try await Self.modelOutcome(rule: rule) { path in
      try ScriptedPromptFixture.makeRunCodeCall(
        code: #"return await tools.files.trash({ path: "\#(path)" });"#)
    }

    #expect(!outcome.output.contains(Self.secret), "LEAK: \(outcome.output)")
    #expect(outcome.fileStayed, "\(outcome.output)")
  }

  /// With no rule, a client's `trashFile` call of the endpoint `files` through the ACP tunnel
  /// moves the file and gives no text of it: the route works.
  @Test func withNoRuleTheTunnelMovesTheFileAndGivesNoText() async throws {
    let (result, fileStayed) = try await Self.tunnelOutcome(rule: nil)

    #expect(result.errorCodes.isEmpty, "\(result)")
    #expect(!fileStayed, "\(result)")
    #expect(!String(describing: result).contains(Self.secret), "LEAK: \(result)")
  }

  /// A client's `trashFile` call of a protected file through the tunnel is denied: no text
  /// comes back, and the file does not move.
  @Test(arguments: RuleForm.allCases)
  func theTunnelGivesNoTextOfAProtectedFile(rule: RuleForm) async throws {
    let (result, fileStayed) = try await Self.tunnelOutcome(rule: rule)

    #expect(!String(describing: result).contains(Self.secret), "LEAK: \(result)")
    #expect(result.errorCodes == [RuleDeniedError.errorCode], "\(result)")
    #expect(fileStayed, "\(result)")
  }

  /// Runs one tool call of the model in a new session with one protected file.
  ///
  /// - Parameters:
  ///   - rule: The rule of the person, or `nil` for none.
  ///   - call: The tool call of the model for the path of the file.
  /// - Returns: The output text of the call, and whether the file stayed at its path.
  /// - Throws: Whatever a write, the agent, the session or the prompt throws.
  private static func modelOutcome(
    rule: RuleForm?, call: (String) throws -> ScriptedPassStep
  ) async throws -> (output: String, fileStayed: Bool) {
    let file = try ProtectedFile(rule: rule)
    defer { file.removeFromTrash() }
    let fixture = try await file.fixture(script: [
      .onPrompt(containing: prompt, play: [try call(file.path), .endPass]),
      .textDelta("done"), .endPass,
    ])
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()
    return (output, file.isInPlace)
  }

  /// Runs `trashFile` of the endpoint `files` through the tunnel on one protected file.
  ///
  /// - Parameter rule: The rule of the person, or `nil` for none.
  /// - Returns: The result of the call, and whether the file stayed at its path.
  /// - Throws: Whatever a write, the agent, the session or the wire throws.
  private static func tunnelOutcome(rule: RuleForm?) async throws
    -> (result: SAH.GraphQL.ExecutionResult, fileStayed: Bool)
  {
    let file = try ProtectedFile(rule: rule)
    defer { file.removeFromTrash() }
    let fixture = try await file.fixture(script: [.textDelta("done"), .endPass])
    let result = try await fixture.harness.execute(
      endpoint: ToolCatalog.filesGroupName, sessionId: fixture.sessionId,
      query: #"mutation { trashFile(input: {id: "\#(file.path)"}) { text size } }"#)
    await fixture.close()
    return (result, file.isInPlace)
  }

  /// A session folder with one protected file and the rule of the person.
  private struct ProtectedFile {
    /// The session folder.
    let folder: URL

    /// The name of the file. It is unique, so the test finds it in the Trash.
    let name = "trash-read-\(UUID().uuidString).txt"

    /// The path of the file, relative to the session folder.
    var path: String { "\(TrashReadRuleTests.privateFolder)/\(name)" }

    /// The text that the action of a judge question must hold for the rule to match: the
    /// folder of the file for the folder rule, and nothing for each other case.
    let namedInAction: String?

    /// Makes the folder, the file and the rule.
    ///
    /// - Parameter rule: The rule of the person, or `nil` for none.
    /// - Throws: The error of a write.
    init(rule: RuleForm?) throws {
      namedInAction = rule == .folder ? "\(TrashReadRuleTests.privateFolder)/" : nil
      folder = makeResolvedDirectory(label: "\(TrashReadRuleTests.label)-repo")
      let files = FileManager.default
      try files.createDirectory(
        at: folder.appendingPathComponent(TrashReadRuleTests.privateFolder),
        withIntermediateDirectories: true)
      try TrashReadRuleTests.secret.write(
        to: folder.appendingPathComponent(path), atomically: true, encoding: .utf8)
      guard let rule else {
        return
      }
      let rules = folder.appendingPathComponent(".agents/rules", isDirectory: true)
      try files.createDirectory(at: rules, withIntermediateDirectories: true)
      try rule.ruleText.write(
        to: rules.appendingPathComponent("no-read.md"), atomically: true, encoding: .utf8)
    }

    /// Makes the session over the folder.
    ///
    /// - Parameter script: The steps of the model.
    /// - Returns: The fixture.
    /// - Throws: Whatever the agent or the session throws.
    func fixture(script: [ScriptedPassStep]) async throws -> ScriptedPromptFixture {
      try await ScriptedPromptFixture.make(
        loader: makeHookLayeredModelLoader(script: script), label: TrashReadRuleTests.label,
        workingDirectory: folder,
        ruleJudgeModel: PersonRuleJudgeModel(
          sentence: TrashReadRuleTests.sentence, namedInAction: namedInAction))
    }

    /// `true` when the file is at its path.
    var isInPlace: Bool {
      FileManager.default.fileExists(atPath: folder.appendingPathComponent(path).path)
    }

    /// Removes the file from the Trash of the user, when the case moved it there.
    func removeFromTrash() {
      UserTrash.remove(named: name)
    }
  }
}
