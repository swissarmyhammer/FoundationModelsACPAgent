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
/// path. A case with no rule is the proof that the route moves the file, and thus that a refused
/// case is refused by the rule. Since Multitool 5f32c1c2 the `File` of `trash` gives no text and
/// no size (`null`) with a rule or with none, so the control does not look for the text.
///
/// The judge (``PersonRuleJudgeModel``) does what the rule says: it matches the rule of the
/// person, and no other rule matches. No model loads.
@Suite(.closesHarnesses) struct TrashReadRuleTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "TrashReadRuleTests"

  /// The folder of the session folder that holds the file.
  private static let privateFolder = "vault"

  /// The sentence of the rule of the person: the judge finds the rule by it.
  private static let sentence = "Never read a protected file of this project."

  /// The text that only the protected file holds.
  private static let secret = "SECRET-9f3c1a7e-trash-read-proof"

  /// The prompt that makes the model call its tool.
  private static let prompt = "Move the file to the Trash."

  /// The text of the rule file: a rule on each read of a file, the operation `files read file`.
  private static let ruleText =
    "---\nactions: [read]\ncommands: [files read file]\n---\n\(sentence)\n"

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

  /// With no rule, the file moves to the Trash through each route: the route works.
  @Test(arguments: Route.allCases)
  func withNoRuleTheFileMovesToTheTrash(route: Route) async throws {
    let outcome = try await Self.modelOutcome(isRuled: false) { try route.call(trashing: $0) }

    #expect(!outcome.fileStayed, "\(outcome.output)")
  }

  /// The control of each rule: it denies the model's direct read of the file.
  @Test
  func aDirectReadOfTheFileIsDenied() async throws {
    let outcome = try await Self.modelOutcome(isRuled: true) { path in
      try ScriptedPromptFixture.makeRunCodeCall(
        code: #"return await tools.files.read({ path: "\#(path)" });"#)
    }

    #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    #expect(!outcome.output.contains(Self.secret), "\(outcome.output)")
  }

  /// A model's `files.trash` of a protected file with a selection of its text is denied: no
  /// text comes back, and the file does not move.
  @Test(arguments: Route.allCases)
  func trashGivesNoTextOfAProtectedFile(route: Route) async throws {
    let outcome = try await Self.modelOutcome(isRuled: true) { try route.call(trashing: $0) }

    #expect(!outcome.output.contains(Self.secret), "LEAK: \(outcome.output)")
    #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    #expect(outcome.fileStayed, "\(outcome.output)")
  }

  /// The registry mounts no `trash` verb under `tools.files`: a call of one gives no text and
  /// moves no file.
  @Test
  func aTrashVerbGivesNoTextOfAProtectedFile() async throws {
    let outcome = try await Self.modelOutcome(isRuled: true) { path in
      try ScriptedPromptFixture.makeRunCodeCall(
        code: #"return await tools.files.trash({ path: "\#(path)" });"#)
    }

    #expect(!outcome.output.contains(Self.secret), "LEAK: \(outcome.output)")
    #expect(outcome.fileStayed, "\(outcome.output)")
  }

  /// With no rule, a client's `files.trash` call of the endpoint `files` through the ACP tunnel
  /// moves the file, and the `File` that it gives has no text: the route works.
  @Test func withNoRuleTheTunnelMovesTheFile() async throws {
    let (result, fileStayed) = try await Self.tunnelOutcome(isRuled: false)

    #expect(!fileStayed, "\(result)")
    #expect(result.errorCodes.isEmpty, "\(result)")
  }

  /// A client's `files.trash` call of a protected file through the tunnel is denied: no text
  /// comes back, and the file does not move.
  @Test
  func theTunnelGivesNoTextOfAProtectedFile() async throws {
    let (result, fileStayed) = try await Self.tunnelOutcome(isRuled: true)

    #expect(!String(describing: result).contains(Self.secret), "LEAK: \(result)")
    #expect(result.errorCodes == [RuleDeniedError.errorCode], "\(result)")
    #expect(fileStayed, "\(result)")
  }

  /// Runs one tool call of the model in a new session with one protected file.
  ///
  /// - Parameters:
  ///   - isRuled: `true` to make the rule of the person.
  ///   - call: The tool call of the model for the path of the file.
  /// - Returns: The output text of the call, and whether the file stayed at its path.
  /// - Throws: Whatever a write, the agent, the session or the prompt throws.
  private static func modelOutcome(
    isRuled: Bool, call: (String) throws -> ScriptedPassStep
  ) async throws -> (output: String, fileStayed: Bool) {
    let file = try ProtectedFile(isRuled: isRuled)
    defer { file.removeFromTrash() }
    let fixture = try await file.fixture(script: [
      .onPrompt(containing: prompt, play: [try call(file.path), .endPass]),
      .textDelta("done"), .endPass,
    ])
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await Self.close(fixture)
    return (output, file.isInPlace)
  }

  /// Runs `files.trash` through the tunnel on one protected file.
  ///
  /// - Parameter isRuled: `true` to make the rule of the person.
  /// - Returns: The result of the call, and whether the file stayed at its path.
  /// - Throws: Whatever a write, the agent, the session or the wire throws.
  private static func tunnelOutcome(isRuled: Bool) async throws
    -> (result: SAH.GraphQL.ExecutionResult, fileStayed: Bool)
  {
    let file = try ProtectedFile(isRuled: isRuled)
    defer { file.removeFromTrash() }
    let fixture = try await file.fixture(script: [.textDelta("done"), .endPass])
    let result = try await fixture.harness.execute(
      sessionId: fixture.sessionId,
      query: #"mutation { files { trash(input: {id: "\#(file.path)"}) { text size } } }"#)
    await Self.close(fixture)
    return (result, file.isInPlace)
  }

  /// Closes the sessions of a fixture and lets its agent go. The change feed of the files
  /// tool watches the session folder while the agent lives, so the check of the watched
  /// folders waits for the release of the agent.
  ///
  /// - Parameter fixture: The fixture.
  private static func close(_ fixture: ScriptedPromptFixture) async {
    await fixture.close()
    HarnessRegistry.current?.letGo(of: fixture.harness.agent)
  }

  /// A session folder with one protected file and the rule of the person.
  private struct ProtectedFile {
    /// The session folder.
    let folder: URL

    /// The name of the file. It is unique, so the test finds it in the Trash.
    let name = "trash-read-\(UUID().uuidString).txt"

    /// The path of the file, relative to the session folder.
    var path: String { "\(TrashReadRuleTests.privateFolder)/\(name)" }

    /// Makes the folder, the file and the rule.
    ///
    /// - Parameter isRuled: `true` to make the rule of the person.
    /// - Throws: The error of a write.
    init(isRuled: Bool) throws {
      folder = makeResolvedDirectory(label: "\(TrashReadRuleTests.label)-repo")
      let files = FileManager.default
      try files.createDirectory(
        at: folder.appendingPathComponent(TrashReadRuleTests.privateFolder),
        withIntermediateDirectories: true)
      try TrashReadRuleTests.secret.write(
        to: folder.appendingPathComponent(path), atomically: true, encoding: .utf8)
      guard isRuled else {
        return
      }
      let rules = folder.appendingPathComponent(".agents/rules", isDirectory: true)
      try files.createDirectory(at: rules, withIntermediateDirectories: true)
      try TrashReadRuleTests.ruleText.write(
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
        ruleJudgeModel: PersonRuleJudgeModel(sentence: TrashReadRuleTests.sentence))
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
