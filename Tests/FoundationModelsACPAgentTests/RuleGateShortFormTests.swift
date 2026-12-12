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
/// The judge is ``ScriptedRuleJudge/always``: it says that each rule of each judge call
/// applies. No model loads.
@Suite(.closesHarnesses) struct RuleGateShortFormTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateShortFormTests"

  /// The id of the rule on the `notes` host tool.
  fileprivate static let notesRuleID = "project:no-note-edit"

  /// The script: the prompt `prompt` plays `call`.
  ///
  /// - Parameters:
  ///   - prompt: The prompt of the test.
  ///   - call: The call that the model makes for it.
  /// - Returns: The script.
  private static func script(prompt: String, call: ScriptedPassStep) -> [ScriptedPassStep] {
    [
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
}

/// One session in a folder with the rule of ``RuleGateShortFormTests`` in its project layer and
/// the `notes` host tool.
private struct ShortFormFixture {
  /// The working directory.
  let cwd: URL

  /// The session and its client.
  let prompts: ScriptedPromptFixture

  /// `true` when the `edit note` operation ran.
  var didEditNote: Bool {
    FileManager.default.fileExists(atPath: NotesTestTool.markerFile(in: cwd).path)
  }

  /// Makes the folder with the rule, the agent with the `notes` tool, and the session.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - label: The prefix of the names of the folders.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  static func make(script: [ScriptedPassStep], label: String) async throws -> ShortFormFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try ShortFormRuleText.notes.write(
      to: rules.appendingPathComponent("no-note-edit.md"), atomically: true, encoding: .utf8)
    let prompts = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: cwd,
      hostTools: [try NotesTestTool.make(markers: cwd)],
      ruleJudgeModel: ScriptedRuleJudge.always)
    return ShortFormFixture(cwd: cwd, prompts: prompts)
  }
}

/// The text of the rule file of ``RuleGateShortFormTests``: its `commands` hint names the long
/// form of the operation.
private enum ShortFormRuleText {
  /// The rule on the `edit note` operation of the `notes` host tool.
  static let notes = """
    ---
    commands: [notes edit note]
    ---
    Never edit a note.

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
