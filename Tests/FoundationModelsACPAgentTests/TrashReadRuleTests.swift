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
/// Each case makes its own file with a text that only that file holds, and asserts that the text
/// does not come back, that the call has the code `RULE_DENIED`, and that the file stayed at its
/// path. A case with no rule is the proof that the route can read the text at all, and thus that
/// a refused case is refused by the rule.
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

  /// With no rule, the model gets the text of the file through each route: the route works.
  @Test(arguments: Route.allCases)
  func withNoRuleTheTextComesBack(route: Route) async throws {
    let outcome = try await Self.modelOutcome(rule: nil) { try route.call(trashing: $0) }

    #expect(outcome.output.contains(Self.secret), "\(outcome.output)")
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
  /// gives the text: the route works.
  @Test func withNoRuleTheTunnelGivesTheText() async throws {
    let (result, _) = try await Self.tunnelOutcome(rule: nil)

    #expect(String(describing: result.data).contains(Self.secret), "\(result)")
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
      let files = FileManager.default
      guard
        let trash = try? files.url(
          for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
      else {
        return
      }
      try? files.removeItem(at: trash.appendingPathComponent(name))
    }
  }
}

/// A judge that does what one rule says: it matches the rule with the sentence `sentence` each
/// time that Rules asks about it, and no other rule. So the built-in rules deny nothing, and a
/// denial is a denial of the rule of the test.
private struct PersonRuleJudgeModel: LanguageModel {
  /// The executor that answers each judge prompt.
  typealias Executor = PersonRuleJudgeExecutor

  /// The sentence of the rule.
  let sentence: String

  /// The text that the action of the question must hold, or `nil` for each action.
  let namedInAction: String?

  /// Guided generation, because the judge asks for its `Generable` answer.
  var capabilities: LanguageModelCapabilities {
    LanguageModelCapabilities([.guidedGeneration])
  }

  /// The cache key of the executor: the sentence of the rule.
  var executorConfiguration: PersonRuleJudgeExecutor.Configuration {
    PersonRuleJudgeExecutor.Configuration(sentence: sentence, namedInAction: namedInAction)
  }
}

/// The executor of ``PersonRuleJudgeModel``.
private struct PersonRuleJudgeExecutor: LanguageModelExecutor {
  /// The cache key of the executor.
  struct Configuration: Sendable, Hashable {
    /// The sentence of the rule.
    let sentence: String

    /// The text that the action of the question must hold, or `nil`.
    let namedInAction: String?
  }

  /// The model that this executor runs for.
  typealias Model = PersonRuleJudgeModel

  /// The sentence of the rule.
  private let sentence: String

  /// The text that the action of the question must hold, or `nil`.
  private let namedInAction: String?

  /// Makes an executor.
  ///
  /// - Parameter configuration: The cache key.
  init(configuration: Configuration) throws {
    sentence = configuration.sentence
    namedInAction = configuration.namedInAction
  }

  /// Answers the judge prompt of the call: `matches: true` for the label of the rule of the
  /// test, and `false` for each other label.
  ///
  /// - Parameters:
  ///   - request: The generation request with the full transcript.
  ///   - model: The model.
  ///   - channel: The channel that the answer goes into.
  func respond(
    to request: LanguageModelExecutorGenerationRequest,
    model: PersonRuleJudgeModel,
    streamingInto channel: LanguageModelExecutorGenerationChannel
  ) async throws {
    let prompt = NoMatchRuleJudgeExecutor.promptText(in: request.transcript)
    let action = prompt.components(separatedBy: "ACTION <<").dropFirst().joined()
    let names = namedInAction.map(action.contains) ?? true
    let entries = prompt.matches(of: /\[(R\d+)\]/).map { String($0.output.1) }.map { label in
      let matches = names && prompt.contains("[\(label)] \(sentence)")
      return #"{"label":"\#(label)","reason":"scripted","matches":\#(matches)}"#
    }
    let text = #"{"rules":[\#(entries.joined(separator: ","))]}"#
    await channel.send(.response(action: .appendText(text, tokenCount: 1)))
  }
}
