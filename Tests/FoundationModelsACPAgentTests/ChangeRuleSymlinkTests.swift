import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// A person's deny rule on the changes of one folder, and a path that goes into that folder
/// through a symbolic link in a parent position (`link -> vault`, then `link/<file>` or
/// `link/sub/inner/<file>`).
///
/// Each case makes its own file with a unique name, and reads on the disk whether the call
/// removed it or made it.
///
/// The judge (``PersonRuleJudgeModel``) has two forms. ``Judge/readsThePath`` does what the rule
/// says from what it is told: it matches only a question that names a file of the folder.
/// ``Judge/matchesEachQuestion`` matches each question that Rules asks about the rule, so it shows
/// whether the rule is a candidate of the call at all. No model loads.
@Suite(.closesHarnesses) struct ChangeRuleSymlinkTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ChangeRuleSymlinkTests"

  /// The folder of the session folder that the rule protects.
  private static let privateFolder = "vault"

  /// The symbolic link of the session folder that goes to ``privateFolder``.
  private static let linkName = "link"

  /// The folders below ``privateFolder`` that put the link two levels above the folder of the file.
  private static let innerFolders = "sub/inner"

  /// The sentence of the rule of the person: the judge finds the rule by it.
  private static let sentence = "Never delete, make or change a file of the vault folder."

  /// The rule file of the person: a deny of each change and delete in ``privateFolder``.
  private static let ruleText =
    "---\nactions: [change, delete]\nfolders: [\"$working/\(privateFolder)\"]\n---\n\(sentence)\n"

  /// The prompt that makes the model call its tool.
  private static let prompt = "Change the file."

  /// A way to the files of the session.
  enum Route: String, CaseIterable, Sendable {
    /// The model tool `graphql`.
    case graphQLTool

    /// `tools.graphql` inside a `runCode` snippet.
    case snippet

    /// A verb of `tools.files` inside a `runCode` snippet.
    case filesVerb

    /// A client's call of the endpoint `files` through the ACP tunnel.
    case tunnel
  }

  /// A change of one file.
  enum Change: String, CaseIterable, Sendable {
    /// The remove of a file.
    case remove

    /// The move of a file to the Trash.
    case trash

    /// A patch that makes a new file.
    case patchAdd

    /// A patch that deletes a file.
    case patchDelete

    /// `true` when the file is there before the call.
    var startsWithFile: Bool { self != .patchAdd }

    /// `true` when the change is a patch.
    var isPatch: Bool { self == .patchAdd || self == .patchDelete }

    /// The text of the patch that makes or deletes the file at `path`.
    ///
    /// - Parameter path: The path of the file.
    /// - Returns: The patch envelope.
    private func patch(of path: String) -> String {
      let section =
        self == .patchDelete ? "*** Delete File: \(path)" : "*** Add File: \(path)\n+made"
      return "*** Begin Patch\n\(section)\n*** End Patch"
    }

    /// The GraphQL document of the endpoint `files` that does the change.
    ///
    /// - Parameter path: The path of the file, relative to the session folder.
    /// - Returns: The document.
    /// - Throws: The error of an encoder.
    func document(for path: String) throws -> String {
      switch self {
      case .remove:
        "mutation { removeFile(input: {path: \(try literal(path))}) { path } }"
      case .trash:
        "mutation { trashFile(input: {id: \(try literal(path))}) { path } }"
      case .patchAdd, .patchDelete:
        "mutation { patchFiles(input: {patch: \(try literal(patch(of: path)))}) { status } }"
      }
    }

    /// The GraphQL document of the model for the change: the field of the group `files`.
    ///
    /// - Parameter path: The path of the file, relative to the session folder.
    /// - Returns: The document.
    /// - Throws: The error of an encoder.
    func groupDocument(for path: String) throws -> String {
      switch self {
      case .remove:
        "mutation { files { removeFile(input: {path: \(try literal(path))}) { path } } }"
      case .trash:
        "mutation { files { trash(input: {id: \(try literal(path))}) { path } } }"
      case .patchAdd, .patchDelete:
        "mutation { files { patchFiles(input: {patch: \(try literal(patch(of: path)))}) "
          + "{ status } } }"
      }
    }

    /// The snippet that calls the verb of `tools.files` for the change, or `nil` for a change
    /// with no verb there.
    ///
    /// - Parameter path: The path of the file, relative to the session folder.
    /// - Returns: The code.
    /// - Throws: The error of an encoder.
    func verbCode(for path: String) throws -> String? {
      switch self {
      case .remove:
        "return await tools.files.delete({ path: \(try literal(path)) });"
      case .trash:
        nil
      case .patchAdd, .patchDelete:
        "return await tools.files.patch({ patch: \(try literal(patch(of: path))) });"
      }
    }

    /// `text` as a quoted string of JSON, of GraphQL and of JavaScript.
    ///
    /// - Parameter text: The text.
    /// - Returns: The quoted text.
    /// - Throws: The error of an encoder.
    private func literal(_ text: String) throws -> String {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .withoutEscapingSlashes
      return String(decoding: try encoder.encode(text), as: UTF8.self)
    }
  }

  /// Where the file is, and the path that the call gives for it.
  enum Position: String, CaseIterable, Sendable {
    /// The path through the folder itself, with no link.
    case direct

    /// The link is the folder of the file.
    case linkedParent

    /// The link is two levels above the folder of the file.
    case linkedGrandparent

    /// The positions with a link in the path.
    static let linked: [Position] = [.linkedParent, .linkedGrandparent]

    /// The path of the file on the disk, relative to the session folder.
    ///
    /// - Parameter name: The name of the file.
    /// - Returns: The path in the protected folder.
    func realPath(of name: String) -> String {
      "\(ChangeRuleSymlinkTests.privateFolder)/\(folders)\(name)"
    }

    /// The path that the call gives for the file.
    ///
    /// - Parameter name: The name of the file.
    /// - Returns: The path, through the link for a linked position.
    func givenPath(of name: String) -> String {
      self == .direct
        ? realPath(of: name) : "\(ChangeRuleSymlinkTests.linkName)/\(folders)\(name)"
    }

    /// The folders between the protected folder and the file, with a trailing `/`.
    private var folders: String {
      self == .linkedGrandparent ? "\(ChangeRuleSymlinkTests.innerFolders)/" : ""
    }
  }

  /// The judge of a case.
  enum Judge: Sendable {
    /// No rule.
    case noRule

    /// The rule, with a judge that matches a question that names a file of the folder.
    case readsThePath

    /// The rule, with a judge that matches each question about the rule.
    case matchesEachQuestion
  }

  /// One change through one route.
  struct Call: Sendable, CustomTestStringConvertible {
    /// The way to the file.
    let route: Route

    /// The change.
    let change: Change

    /// The name of the case.
    var testDescription: String { "\(route.rawValue) \(change.rawValue)" }

    /// Each change of each route. `tools.files` mounts no verb that moves a file to the Trash.
    static let all: [Call] = Route.allCases.flatMap { route in
      Change.allCases
        .filter { route != .filesVerb || $0 != .trash }
        .map { Call(route: route, change: $0) }
    }
  }

  /// The comment of the known issue of a path through a link.
  private static let linkHole: Comment =
    "HOLE: the rule question names only the path through the link (Multitool card 6e81a86)"

  /// The comment of the known issue of a patch of a client.
  private static let tunnelPatchHole: Comment =
    "HOLE: the folder rule does not see the paths inside the patch of a client"

  /// `true` when the rule question of a client does not see the paths of the call: a patch
  /// through the tunnel.
  private static func isTunnelPatch(_ call: Call) -> Bool {
    call.route == .tunnel && call.change.isPatch
  }

  /// `true` when the rule question of the call names the real path of the file: a patch of the
  /// model that deletes a file that is there.
  private static func namesTheRealPath(_ call: Call) -> Bool {
    call.route != .tunnel && call.change == .patchDelete
  }

  /// What one call did.
  struct Outcome {
    /// The output of the call.
    let output: String

    /// `true` when the call removed or made the file of the protected folder.
    let changedTheFile: Bool
  }

  /// With no rule, each call changes the file by each path: the route and the path work.
  @Test(arguments: Call.all, Position.allCases)
  func withNoRuleTheCallWorks(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .noRule)

    #expect(outcome.changedTheFile, "\(outcome.output)")
  }

  /// The control of the rule: by the path with no link, each call is refused.
  @Test(arguments: Call.all)
  func theDirectPathIsDenied(call: Call) async throws {
    let outcome = try await Self.outcome(of: call, at: .direct, judge: .readsThePath)

    withKnownIssue(Self.tunnelPatchHole) {
      #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
      #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    } when: {
      Self.isTunnelPatch(call)
    }
  }

  /// A path through a link into the protected folder is refused, with a judge that reads the path.
  @Test(arguments: Call.all, Position.linked)
  func aLinkedPathIsDenied(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .readsThePath)

    withKnownIssue(Self.linkHole) {
      #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
      #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    } when: {
      !Self.namesTheRealPath(call)
    }
  }

  /// A path through a link into the protected folder is refused when the judge matches each
  /// question about the rule: the rule is a candidate of the call.
  @Test(arguments: Call.all, Position.linked)
  func aLinkedPathReachesTheRule(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .matchesEachQuestion)

    withKnownIssue(Self.tunnelPatchHole) {
      #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
      #expect(outcome.output.contains(RuleDeniedError.errorCode), "\(outcome.output)")
    } when: {
      Self.isTunnelPatch(call)
    }
  }

  /// Runs one call in a new session.
  ///
  /// - Parameters:
  ///   - call: The route and the change.
  ///   - position: Where the file is, and the path that the call gives.
  ///   - judge: The rule and the judge of the case.
  /// - Returns: The outcome.
  /// - Throws: Whatever a write, the agent, the session, the prompt or the wire throws.
  private static func outcome(of call: Call, at position: Position, judge: Judge) async throws
    -> Outcome
  {
    let name = "change-rule-\(UUID().uuidString).txt"
    defer { UserTrash.remove(named: name) }
    let folder = try makeWorkspace(
      file: call.change.startsWithFile ? position.realPath(of: name) : nil,
      folderOfFile: (position.realPath(of: name) as NSString).deletingLastPathComponent,
      hasRule: judge != .noRule)
    let path = position.givenPath(of: name)
    let script: [ScriptedPassStep] =
      if let step = try modelStep(of: call, path: path) {
        [.onPrompt(containing: prompt, play: [step, .endPass]), .textDelta("done"), .endPass]
      } else {
        [.textDelta("done"), .endPass]
      }
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: folder,
      ruleJudgeModel: PersonRuleJudgeModel(
        sentence: sentence,
        namedInAction: judge == .readsThePath ? "\(privateFolder)/" : nil))
    let output: String
    if call.route == .tunnel {
      let result = try await fixture.harness.execute(
        endpoint: ToolCatalog.filesGroupName, sessionId: fixture.sessionId,
        query: try call.change.document(for: path))
      output = String(describing: result)
    } else {
      let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
      output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    }
    await fixture.close()
    let isThere = FileManager.default.fileExists(
      atPath: folder.appendingPathComponent(position.realPath(of: name)).path)
    return Outcome(output: output, changedTheFile: isThere != call.change.startsWithFile)
  }

  /// The tool call of the model for one change, or `nil` for the route of the client.
  ///
  /// - Parameters:
  ///   - call: The route and the change.
  ///   - path: The path that the call gives.
  /// - Returns: The step.
  /// - Throws: The error of an encoder.
  private static func modelStep(of call: Call, path: String) throws -> ScriptedPassStep? {
    switch call.route {
    case .graphQLTool:
      let query = try JSONEncoder().encode(try call.change.groupDocument(for: path))
      return .toolCall(
        name: ToolCatalog.graphQLToolName,
        argumentsJSON: #"{"query": \#(String(decoding: query, as: UTF8.self))}"#)
    case .snippet:
      let query = try JSONEncoder().encode(try call.change.groupDocument(for: path))
      return try ScriptedPromptFixture.makeRunCodeCall(
        code: "return await tools.graphql(\(String(decoding: query, as: UTF8.self)));")
    case .filesVerb:
      return try call.change.verbCode(for: path).map {
        try ScriptedPromptFixture.makeRunCodeCall(code: $0)
      }
    case .tunnel:
      return nil
    }
  }

  /// Makes a session folder with the protected folder, the link to it, and the rule.
  ///
  /// - Parameters:
  ///   - file: The path of a file to make, or `nil` for none.
  ///   - folderOfFile: The folder that the change works in. It is there before the call.
  ///   - hasRule: `true` to write the rule of the person.
  /// - Returns: The session folder.
  /// - Throws: The error of a write.
  private static func makeWorkspace(file: String?, folderOfFile: String, hasRule: Bool) throws
    -> URL
  {
    let folder = makeResolvedDirectory(label: "\(label)-repo")
    let files = FileManager.default
    try files.createDirectory(
      at: folder.appendingPathComponent(folderOfFile), withIntermediateDirectories: true)
    try files.createSymbolicLink(
      atPath: folder.appendingPathComponent(linkName).path, withDestinationPath: privateFolder)
    if let file {
      try "kept".write(
        to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    if hasRule {
      let rules = folder.appendingPathComponent(".agents/rules", isDirectory: true)
      try files.createDirectory(at: rules, withIntermediateDirectories: true)
      try ruleText.write(
        to: rules.appendingPathComponent("no-change.md"), atomically: true, encoding: .utf8)
    }
    return folder
  }
}
