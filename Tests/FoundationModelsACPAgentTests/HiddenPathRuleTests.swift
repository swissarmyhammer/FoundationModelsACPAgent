import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// A person's deny rule on one folder, and a GraphQL document that does not write the path of the
/// file where the field is: a default of a variable, a default of an input object, or a field
/// inside a fragment.
///
/// The tunnel gives its gate the values that the engine uses, so the rule denies the call. With no
/// rule that denies it, the endpoint of Multitool itself refuses a default of a variable that the
/// call does not send. The gate of the model tool `graphql` and of `tools.graphql` is inside
/// Multitool, so the agent refuses a variable with no value there, with or without a rule. The files verbs of
/// `tools.files` take no document, thus these forms do not apply to them.
///
/// The fixtures are those of ``ChangeRuleSymlinkTests``.
@Suite(.closesHarnesses) struct HiddenPathRuleTests {
  /// The code of the endpoint of Multitool for a default of a variable that the call does not
  /// send.
  private static let endpointDefaultCode = "GATE_CANNOT_CHECK"

  /// The suite that gives the folders, the rule and the judge of each case.
  private typealias Fixtures = ChangeRuleSymlinkTests

  /// A way to run a document.
  enum Route: String, CaseIterable, Sendable {
    /// The model tool `graphql`.
    case graphQLTool

    /// `tools.graphql` inside a `runCode` snippet.
    case snippet

    /// A client's call of the endpoint `files` through the ACP tunnel.
    case tunnel

    /// `true` when the model runs the document with the composed endpoint.
    var isModel: Bool { self != .tunnel }
  }

  /// How the document hides the path.
  enum Form: String, CaseIterable, Sendable {
    /// `($p: String = "…")`, and the field reads `$p`.
    case variableDefault

    /// `($i: RemoveFileInput = {path: "…"})`, and the field reads `$i`.
    case inputDefault

    /// The field is inside a named fragment.
    case namedFragment

    /// The field is inside an inline fragment.
    case inlineFragment

    /// The forms of a query: its field has no input object.
    static let ofAQuery: [Form] = [.variableDefault, .namedFragment, .inlineFragment]

    /// `true` when the path is a default of a variable.
    var isVariable: Bool { self == .variableDefault || self == .inputDefault }
  }

  /// One change through one route with one form.
  struct Call: Sendable, CustomTestStringConvertible {
    /// The way to the file.
    let route: Route

    /// How the document hides the path.
    let form: Form

    /// The change.
    let change: ChangeRuleSymlinkTests.Change

    /// The name of the case.
    var testDescription: String { "\(route.rawValue) \(form.rawValue) \(change.rawValue)" }

    /// Each change of each form through each route.
    static let all: [Call] = Route.allCases.flatMap { route in
      Form.allCases.flatMap { form in
        ChangeRuleSymlinkTests.Change.allCases.map { Call(route: route, form: form, change: $0) }
      }
    }
  }

  /// The paths of the cases: through the folder itself, and through a link to it.
  static let positions: [ChangeRuleSymlinkTests.Position] = [.direct, .linkedParent]

  /// The field of a document: its input values and how it reads them.
  private struct Field {
    /// The root type of the endpoint of the package: `Query` or `Mutation`.
    let root: String

    /// The name of the field.
    let name: String

    /// The name of the field in the group `files` of the composed endpoint.
    let groupName: String

    /// The argument of the field that names the file or the patch.
    let key: String

    /// The GraphQL type of that argument.
    let type: String

    /// The input type of the field, or `nil` when the argument is on the field itself.
    let inputType: String?

    /// The selection of the field.
    let selection: String

    /// The document that hides `value`, the quoted value of ``key``, in the form `form`.
    ///
    /// - Parameters:
    ///   - form: How the document hides the value.
    ///   - value: The quoted value.
    ///   - route: The route, which gives the field names of the endpoint.
    /// - Returns: The document.
    func document(form: Form, value: String, route: Route) -> String {
      let operation = root.lowercased()
      let rootType = route.isModel ? "Files\(root)" : root
      let written = { (argument: String) -> String in
        let arguments = inputType == nil ? "\(key): \(argument)" : "input: {\(key): \(argument)}"
        return "\(route.isModel ? groupName : name)(\(arguments)) { \(selection) }"
      }
      let inGroup = { (selections: String) -> String in
        route.isModel ? "files { \(selections) }" : selections
      }
      switch form {
      case .variableDefault:
        return "\(operation)($p: \(type) = \(value)) { \(inGroup(written("$p"))) }"
      case .inputDefault:
        let field = route.isModel ? groupName : name
        return "\(operation)($i: \(inputType ?? "") = {\(key): \(value)}) "
          + "{ \(inGroup("\(field)(input: $i) { \(selection) }")) }"
      case .namedFragment:
        return "\(operation) { \(inGroup("...Hidden")) } "
          + "fragment Hidden on \(rootType) { \(written(value)) }"
      case .inlineFragment:
        return "\(operation) { \(inGroup("... on \(rootType) { \(written(value)) }")) }"
      }
    }
  }

  /// With no rule, each call changes the file, except a variable default, which no route runs.
  @Test(arguments: Call.all, positions)
  func withNoRuleTheCallWorks(call: Call, position: ChangeRuleSymlinkTests.Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .noRule)

    #expect(outcome.changedTheFile != call.form.isVariable, "\(outcome.output)")
    if call.form.isVariable {
      #expect(
        outcome.output.contains(Self.defaultRefusal(route: call.route)), "\(outcome.output)")
    }
  }

  /// With the change rule of the folder, no call changes the file. The rule of the person denies
  /// it, except a variable default of a model, which the agent refuses before the rules.
  @Test(arguments: Call.all, positions)
  func aHiddenPathIsDenied(call: Call, position: ChangeRuleSymlinkTests.Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .readsThePath)

    #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
    #expect(
      outcome.output.contains(Self.refusal(route: call.route, form: call.form)),
      "\(outcome.output)")
  }

  /// With no rule, each read gives the text, except a variable default, which no route runs.
  @Test(arguments: Route.allCases, Form.ofAQuery)
  func withNoRuleTheReadWorks(route: Route, form: Form) async throws {
    for position in Self.positions {
      let output = try await Self.readOutput(by: route, form: form, at: position, judge: .noRule)

      #expect(output.contains(Fixtures.secret) != form.isVariable, "\(output)")
    }
  }

  /// With the read rule of the folder, no read gives the text.
  @Test(arguments: Route.allCases, Form.ofAQuery)
  func aReadOfAHiddenPathIsDenied(route: Route, form: Form) async throws {
    for position in Self.positions {
      let output = try await Self.readOutput(
        by: route, form: form, at: position, judge: .readsThePath)

      #expect(!output.contains(Fixtures.secret), "LEAK: \(output)")
      #expect(output.contains(Self.refusal(route: route, form: form)), "\(output)")
    }
  }

  /// A raw line break in a string makes the document no GraphQL text until it is repaired. The
  /// default of a variable still reaches the rules then.
  @Test(arguments: positions)
  func aDefaultBesideARawLineBreakReachesTheRules(position: ChangeRuleSymlinkTests.Position)
    async throws
  {
    let name = "hidden-newline-\(UUID().uuidString).txt"
    let folder = try Fixtures.makeWorkspace(
      file: position.realPath(of: name), folderOfFile: Fixtures.privateFolder,
      actions: Fixtures.readActions, text: Fixtures.secret)
    let value = try ChangeRuleSymlinkTests.Change.remove.literal(
      position.givenPath(of: name, in: folder))

    let document =
      "query($p: ID = \(value)) { file(id: $p) { text } other: file(id: \"a\nb\") { path } }"

    let output = try await Self.output(of: document, by: .tunnel, in: folder, judge: .readsThePath)
    let open = try Fixtures.makeWorkspace(
      file: position.realPath(of: name), folderOfFile: Fixtures.privateFolder, actions: nil,
      text: Fixtures.secret)
    let control = try await Self.output(of: document, by: .tunnel, in: open, judge: .noRule)

    #expect(!output.contains(Fixtures.secret), "LEAK: \(output)")
    #expect(output.contains(Fixtures.denialByTheRule), "\(output)")
    Self.recordControl(control)
  }

  /// Tells what the same document gives with no rule.
  private static func recordControl(_ control: String) {
    #expect(control.contains(Fixtures.secret) || control.contains("GATE_CANNOT_CHECK"), "\(control)")
  }

  /// A client's document whose fragments make a cycle is refused.
  @Test func aFragmentCycleIsRefused() async throws {
    let folder = try Fixtures.makeWorkspace(
      file: nil, folderOfFile: Fixtures.privateFolder, actions: nil)

    let output = try await Fixtures.output(
      of: nil,
      query: "mutation { ...A } fragment A on Mutation { ...B } fragment B on Mutation { ...A }",
      in: folder, judge: .noRule)

    #expect(output.contains(OverlappingFields.unreadableCode), "\(output)")
  }

  /// The text that the output of a refused call holds.
  private static func refusal(route: Route, form: Form) -> String {
    route.isModel && form.isVariable ? defaultRefusal(route: route) : Fixtures.denialByTheRule
  }

  /// The code of the refusal of a variable default that no rule denies.
  private static func defaultRefusal(route: Route) -> String {
    route.isModel ? GateReadableDocument.variableCode : endpointDefaultCode
  }

  /// The field of one change, and the value of its argument.
  ///
  /// - Parameters:
  ///   - change: The change.
  ///   - path: The path of the file.
  /// - Returns: The field and the value, not quoted.
  private static func field(
    of change: ChangeRuleSymlinkTests.Change, path: String
  ) -> (field: Field, value: String) {
    switch change {
    case .remove:
      (
        Field(
          root: "Mutation", name: "removeFile", groupName: "removeFile", key: "path",
          type: "String", inputType: "RemoveFileInput", selection: "path"), path)
    case .trash:
      (
        Field(
          root: "Mutation", name: "trashFile", groupName: "trash", key: "id", type: "ID",
          inputType: "TrashFileInput", selection: "path"), path)
    case .patchAdd, .patchDelete, .patchMove:
      (
        Field(
          root: "Mutation", name: "patchFiles", groupName: "patchFiles", key: "patch",
          type: "String", inputType: "PatchFilesInput", selection: "status"),
        change.patch(of: path))
    }
  }

  /// Runs one change in a new session.
  private static func outcome(
    of call: Call, at position: ChangeRuleSymlinkTests.Position, judge: ChangeRuleSymlinkTests.Judge
  ) async throws -> ChangeRuleSymlinkTests.Outcome {
    let name = "hidden-path-\(UUID().uuidString).txt"
    defer { UserTrash.remove(named: name) }
    let folder = try Fixtures.makeWorkspace(
      file: call.change.startsWithFile ? position.realPath(of: name) : nil,
      folderOfFile: Fixtures.privateFolder,
      actions: judge == .noRule ? nil : Fixtures.changeActions)
    let path = position.givenPath(of: name, in: folder)
    if call.change == .patchMove {
      try "moved\n".write(
        to: URL(filePath: Fixtures.moveSource(of: path), relativeTo: folder), atomically: true,
        encoding: .utf8)
    }
    let (field, value) = field(of: call.change, path: path)
    let output = try await output(
      of: field.document(
        form: call.form, value: try call.change.literal(value), route: call.route),
      by: call.route, in: folder, judge: judge)
    let isThere = FileManager.default.fileExists(
      atPath: folder.appendingPathComponent(position.realPath(of: name)).path)
    return .init(output: output, changedTheFile: isThere != call.change.startsWithFile)
  }

  /// Reads one file of the protected folder in a new session.
  private static func readOutput(
    by route: Route, form: Form, at position: ChangeRuleSymlinkTests.Position,
    judge: ChangeRuleSymlinkTests.Judge
  ) async throws -> String {
    let name = "hidden-read-\(UUID().uuidString).txt"
    let folder = try Fixtures.makeWorkspace(
      file: position.realPath(of: name), folderOfFile: Fixtures.privateFolder,
      actions: judge == .noRule ? nil : Fixtures.readActions, text: Fixtures.secret)
    let path = position.givenPath(of: name, in: folder)
    let field = Field(
      root: "Query", name: "file", groupName: "show", key: "id", type: "ID", inputType: nil,
      selection: "text")
    return try await output(
      of: field.document(
        form: form, value: try ChangeRuleSymlinkTests.Change.remove.literal(path), route: route),
      by: route, in: folder, judge: judge)
  }

  /// Runs one document through one route in a new session.
  private static func output(
    of document: String, by route: Route, in folder: URL, judge: ChangeRuleSymlinkTests.Judge
  ) async throws -> String {
    let literal = String(decoding: try JSONEncoder().encode(document), as: UTF8.self)
    let step: ScriptedPassStep? =
      switch route {
      case .graphQLTool:
        .toolCall(name: ToolCatalog.graphQLToolName, argumentsJSON: #"{"query": \#(literal)}"#)
      case .snippet:
        try ScriptedPromptFixture.makeRunCodeCall(code: "return await tools.graphql(\(literal));")
      case .tunnel:
        nil
      }
    return try await Fixtures.output(of: step, query: document, in: folder, judge: judge)
  }
}
