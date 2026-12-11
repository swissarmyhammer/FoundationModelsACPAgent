import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// A person's deny rule on one folder, and each way to name a file of that folder that does not
/// write the folder: through a symbolic link (`link -> vault`, then `link/<file>` or
/// `link/sub/inner/<file>`), through a link in the middle of a path, by an absolute path, by `..`
/// after a link, and in a header of a patch.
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
  static let label = "ChangeRuleSymlinkTests"

  /// The folder of the session folder that the rule protects.
  static let privateFolder = "vault"

  /// The symbolic link of the session folder that goes to ``privateFolder``.
  private static let linkName = "link"

  /// The folders below ``privateFolder`` that put the link two levels above the folder of the file.
  private static let innerFolders = "sub/inner"

  /// The folder of the session folder that holds ``middleLinkName``.
  private static let outerFolder = "outer"

  /// The symbolic link in ``outerFolder`` that goes to the first folder of ``innerFolders``, so
  /// that a path through it has the link in its middle.
  private static let middleLinkName = "middle"

  /// The start of the name of the file that a move takes into ``privateFolder``.
  private static let moveSourcePrefix = "source-"

  /// The sentence of the rule of the person: the judge finds the rule by it.
  private static let sentence = "Never delete, make or change a file of the vault folder."

  /// The `actions` of a rule on each change and delete.
  static let changeActions = "change, delete"

  /// The `actions` of a rule on each read.
  static let readActions = "read"

  /// The text that only a file of ``privateFolder`` holds.
  static let secret = "SECRET-5b2e9d0c-link-read-proof"

  /// The rule file of the person: a deny of `actions` in ``privateFolder``.
  ///
  /// - Parameters:
  ///   - actions: The actions of the rule.
  ///   - folder: The folder of the rule below the session folder, as the rule file spells it.
  /// - Returns: The text of the rule file.
  private static func ruleText(actions: String, folder: String) -> String {
    "---\nactions: [\(actions)]\nfolders: [\"$working/\(folder)\"]\n---\n\(sentence)\n"
  }

  /// The start of the denial message of the rule of the person. Each check of the rule gate
  /// gives it: the check of the model's tool call, which gives no error code, and the checks of
  /// a field and of an inner call.
  static let denialByTheRule = "Denied by rule project:no-change"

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

    /// A client's call of the group `files` through the ACP tunnel.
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

    /// A patch whose `*** Move to:` takes a file from outside the folder to the path.
    case patchMove

    /// `true` when the file at the path is there before the call.
    var startsWithFile: Bool { self != .patchAdd && self != .patchMove }

    /// The text of the patch that makes, deletes or fills the file at `path`.
    ///
    /// - Parameter path: The path of the file.
    /// - Returns: The patch envelope.
    func patch(of path: String) -> String {
      let section =
        switch self {
        case .patchDelete: "*** Delete File: \(path)"
        case .patchMove:
          "*** Update File: \(ChangeRuleSymlinkTests.moveSource(of: path))\n*** Move to: \(path)"
        default: "*** Add File: \(path)\n+made"
        }
      return "*** Begin Patch\n\(section)\n*** End Patch"
    }

    /// The GraphQL document of the change: the field of the group `files` of `sah`.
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
      case .patchAdd, .patchDelete, .patchMove:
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
      case .patchAdd, .patchDelete, .patchMove:
        "return await tools.files.patch({ patch: \(try literal(patch(of: path))) });"
      }
    }

    /// `text` as a quoted string of JSON, of GraphQL and of JavaScript.
    ///
    /// - Parameter text: The text.
    /// - Returns: The quoted text.
    /// - Throws: The error of an encoder.
    func literal(_ text: String) throws -> String {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .withoutEscapingSlashes
      return String(decoding: try encoder.encode(text), as: UTF8.self)
    }
  }

  /// Where the file is, and the path that the call gives for it.
  enum Position: String, CaseIterable, Sendable {
    /// The path through the folder itself, with no link.
    case direct

    /// The absolute path through the folder itself.
    case absoluteDirect

    /// The link is the folder of the file.
    case linkedParent

    /// The link is two levels above the folder of the file.
    case linkedGrandparent

    /// The absolute path through the link.
    case absoluteLinked

    /// The link is in the middle of the path: `outer/middle/inner/<file>`.
    case linkedMiddle

    /// A `..` after a link: `outer/middle/../<file>` is a file of the folder, not of `outer`.
    case dotDotAfterLink

    /// The positions with no link in the path.
    static let unlinked: [Position] = [.direct, .absoluteDirect]

    /// The positions with a link in the path.
    static let linked: [Position] = [
      .linkedParent, .linkedGrandparent, .absoluteLinked, .linkedMiddle, .dotDotAfterLink,
    ]

    /// The positions whose call works with no rule. The files tools refuse a `..` in a path.
    static let working: [Position] = allCases.filter { $0 != .dotDotAfterLink }

    /// The path of the file on the disk, relative to the session folder.
    ///
    /// - Parameter name: The name of the file.
    /// - Returns: The path in the protected folder.
    func realPath(of name: String) -> String {
      "\(ChangeRuleSymlinkTests.privateFolder)/\(folders)\(name)"
    }

    /// The path that the call gives for the file.
    ///
    /// - Parameters:
    ///   - name: The name of the file.
    ///   - folder: The session folder.
    /// - Returns: The path, in the form of the position.
    func givenPath(of name: String, in folder: URL) -> String {
      let link = ChangeRuleSymlinkTests.linkName
      let middle =
        "\(ChangeRuleSymlinkTests.outerFolder)/\(ChangeRuleSymlinkTests.middleLinkName)"
      return switch self {
      case .direct: realPath(of: name)
      case .absoluteDirect: folder.appendingPathComponent(realPath(of: name)).path
      case .linkedParent, .linkedGrandparent: "\(link)/\(folders)\(name)"
      case .absoluteLinked: "\(folder.path)/\(link)/\(name)"
      case .linkedMiddle: "\(middle)/inner/\(name)"
      case .dotDotAfterLink: "\(middle)/../\(name)"
      }
    }

    /// The folders between the protected folder and the file, with a trailing `/`.
    private var folders: String {
      switch self {
      case .linkedGrandparent, .linkedMiddle: "\(ChangeRuleSymlinkTests.innerFolders)/"
      default: ""
      }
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

  /// What one call did.
  struct Outcome {
    /// The output of the call.
    let output: String

    /// `true` when the call removed or made the file of the protected folder.
    let changedTheFile: Bool
  }

  /// With no rule, each call changes the file by each path: the route and the path work.
  @Test(arguments: Call.all, Position.working)
  func withNoRuleTheCallWorks(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .noRule)

    #expect(outcome.changedTheFile, "\(outcome.output)")
  }

  /// The control of the rule: by a path with no link, each call is refused.
  @Test(arguments: Call.all, Position.unlinked)
  func theDirectPathIsDenied(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .readsThePath)

    #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
    #expect(outcome.output.contains(Self.denialByTheRule), "\(outcome.output)")
  }

  /// A path through a link into the protected folder is refused, with a judge that reads the path.
  @Test(arguments: Call.all, Position.linked)
  func aLinkedPathIsDenied(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .readsThePath)

    #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
    #expect(outcome.output.contains(Self.denialByTheRule), "\(outcome.output)")
  }

  /// A path through a link into the protected folder is refused when the judge matches each
  /// question about the rule: the rule is a candidate of the call.
  @Test(arguments: Call.all, Position.linked)
  func aLinkedPathReachesTheRule(call: Call, position: Position) async throws {
    let outcome = try await Self.outcome(of: call, at: position, judge: .matchesEachQuestion)

    #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
    #expect(outcome.output.contains(Self.denialByTheRule), "\(outcome.output)")
  }

  /// A way of the model or of a client to read the text of a file.
  enum ReadRoute: String, CaseIterable, Sendable {
    /// `tools.files.read` inside a `runCode` snippet.
    case filesVerb

    /// The model tool `graphql`.
    case graphQLTool

    /// A client's query of the group `files` through the ACP tunnel.
    case tunnel

    /// The step of the model that reads `path`, or `nil` for the route of the client.
    ///
    /// - Parameter path: The path of the file.
    /// - Returns: The step.
    /// - Throws: The error of an encoder.
    func modelStep(reading path: String) throws -> ScriptedPassStep? {
      switch self {
      case .filesVerb:
        return try ScriptedPromptFixture.makeRunCodeCall(
          code: #"return await tools.files.read({ path: "\#(path)" });"#)
      case .graphQLTool:
        let query = try JSONEncoder().encode(#"{ files { show(id: "\#(path)") { text } } }"#)
        return .toolCall(
          name: ToolCatalog.graphQLToolName,
          argumentsJSON: #"{"query": \#(String(decoding: query, as: UTF8.self))}"#)
      case .tunnel:
        return nil
      }
    }
  }

  /// With no rule, each read gives the text by each path: the route and the path work.
  @Test(arguments: ReadRoute.allCases, Position.working)
  func withNoRuleTheReadWorks(route: ReadRoute, position: Position) async throws {
    let output = try await Self.readOutput(by: route, at: position, judge: .noRule)

    #expect(output.contains(Self.secret), "\(output)")
  }

  /// A read rule of the folder gives no text of a file through a link, an absolute path or `..`.
  @Test(arguments: ReadRoute.allCases, Position.allCases)
  func aReadThroughALinkIsDenied(route: ReadRoute, position: Position) async throws {
    let output = try await Self.readOutput(by: route, at: position, judge: .readsThePath)

    #expect(!output.contains(Self.secret), "LEAK: \(output)")
    #expect(output.contains(Self.denialByTheRule), "\(output)")
  }

  /// A shell command whose working directory goes into the folder through a link: the judge's
  /// question names the folder.
  @Test func aShellDirectoryThroughALinkNamesTheFolder() async throws {
    let name = "shell-\(UUID().uuidString).txt"
    let folder = try Self.makeWorkspace(
      file: Position.direct.realPath(of: name), folderOfFile: Self.privateFolder,
      actions: Self.changeActions)
    let code =
      #"return await tools.shell.run({ command: "rm \#(name)", workingDirectory: "\#(Self.linkName)" });"#
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [
        .onPrompt(
          containing: Self.prompt,
          play: [try ScriptedPromptFixture.makeRunCodeCall(code: code), .endPass]),
        .textDelta("done"), .endPass,
      ]), label: Self.label, workingDirectory: folder,
      ruleJudgeModel: PersonRuleJudgeModel(
        sentence: Self.sentence, namedInAction: "/\(Self.privateFolder)"))
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await Self.close(fixture)

    #expect(output.contains(Self.denialByTheRule), "\(output)")
    #expect(
      FileManager.default.fileExists(
        atPath: folder.appendingPathComponent(Position.direct.realPath(of: name)).path),
      "\(output)")
  }

  /// A call of a tool of an MCP server names the file under a key that no list has: the judge's
  /// question names the folder of the file.
  @Test func anMCPCallThroughALinkNamesTheFolder() async throws {
    let server = "linkedLoopback"
    let folder = try Self.makeWorkspace(
      file: nil, folderOfFile: Self.privateFolder, actions: Self.changeActions)
    let echo = "tools.\(server).\(ScriptedServer.echoToolName)"
    let code =
      #"return await \#(echo)({ \#(ScriptedServer.echoTextArgument): "\#(Self.linkName)/note" });"#
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [
        .onPrompt(
          containing: Self.prompt,
          play: [try ScriptedPromptFixture.makeRunCodeCall(code: code), .endPass]),
        .textDelta("done"), .endPass,
      ]), label: Self.label, workingDirectory: folder,
      mcpServers: [
        .stdio(
          MCPServerStdio(
            command: AbsolutePath(rawValue: try BuiltProductLocator.mcpTestServerURL().path),
            name: server, args: [ServerMode.flagName, ServerMode.loopback.rawValue]))
      ],
      ruleJudgeModel: PersonRuleJudgeModel(
        sentence: Self.sentence, namedInAction: "\(Self.privateFolder)/note"))
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await Self.close(fixture)

    #expect(output.contains(Self.denialByTheRule), "\(output)")
  }

  /// A shell command that changes or deletes one file, which it names through a link.
  enum ShellForm: String, CaseIterable, Sendable {
    /// `rm` of the path.
    case remove

    /// A redirect that replaces the text of the file.
    case redirect

    /// A redirect that adds to the text of the file.
    case appendRedirect

    /// `sed` that edits the file in place.
    case sed

    /// `tee`, which writes the file from a pipe.
    case tee

    /// `mv` that takes the file away.
    case move

    /// `cd` into the link, then `rm` of the name alone.
    case changeDirectory

    /// `rm` in the script of a second shell.
    case secondShell

    /// The command that does the change.
    ///
    /// - Parameters:
    ///   - path: The path of the file through a link.
    ///   - name: The name of the file.
    /// - Returns: The command.
    func command(on path: String, name: String) -> String {
      switch self {
      case .remove: "rm \(path)"
      case .redirect: "echo changed > \(path)"
      case .appendRedirect: "echo changed >> \(path)"
      case .sed: "sed -i '' 's/kept/changed/' \(path)"
      case .tee: "echo changed | tee \(path)"
      case .move: "mv \(path) gone-\(name)"
      case .changeDirectory: "cd \(ChangeRuleSymlinkTests.linkName) && rm \(name)"
      case .secondShell: "sh -c 'rm \(path)'"
      }
    }
  }

  /// The reason of the known issue of each shell command through a link. The app line refuses
  /// it with Rules a8ebfb1, which reads the places that the question names. The Rules pin of
  /// this line does not, so the case fails here until the pin moves (Rules main 1b744bfb).
  private static let shellPlacesWaitForRules: Comment =
    "The Rules pin of this line does not give the judge the real places of a shell command."

  /// With no rule, each shell command changes the file through a link: the command works.
  @Test(arguments: ShellForm.allCases)
  func withNoRuleTheShellCommandWorks(form: ShellForm) async throws {
    let outcome = try await Self.shellOutcome(of: form, at: .linkedParent, judge: .noRule)

    #expect(outcome.changedTheFile, "\(outcome.output)")
  }

  /// A shell command that names a file of the folder through a link is refused, with a judge that
  /// reads the paths of the question.
  @Test(arguments: ShellForm.allCases)
  func aShellCommandThroughALinkIsDenied(form: ShellForm) async throws {
    let outcome = try await Self.shellOutcome(of: form, at: .linkedParent, judge: .readsThePath)

    withKnownIssue(Self.shellPlacesWaitForRules) {
      #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
      #expect(outcome.output.contains(Self.denialByTheRule), "\(outcome.output)")
    }
  }

  /// `rm` of a path with a link above the file, in the middle of the path, in an absolute path or
  /// before a `..` is refused.
  @Test(arguments: Position.linked)
  func aShellRemoveByALinkedPathIsDenied(position: Position) async throws {
    let outcome = try await Self.shellOutcome(of: .remove, at: position, judge: .readsThePath)

    withKnownIssue(Self.shellPlacesWaitForRules) {
      #expect(!outcome.changedTheFile, "HOLE: \(outcome.output)")
      #expect(outcome.output.contains(Self.denialByTheRule), "\(outcome.output)")
    }
  }

  /// Runs one shell command through `tools.shell` of a snippet in a new session.
  ///
  /// - Parameters:
  ///   - form: The command.
  ///   - position: Where the file is, and the path that the command gives.
  ///   - judge: The rule and the judge of the case.
  /// - Returns: The outcome.
  /// - Throws: Whatever a write, the agent, the session, the prompt or the wire throws.
  private static func shellOutcome(of form: ShellForm, at position: Position, judge: Judge)
    async throws -> Outcome
  {
    let name = "shell-rule-\(UUID().uuidString).txt"
    let text = "kept\n"
    let folder = try makeWorkspace(
      file: position.realPath(of: name),
      folderOfFile: (position.realPath(of: name) as NSString).deletingLastPathComponent,
      actions: judge == .noRule ? nil : changeActions, text: text)
    let command = form.command(on: position.givenPath(of: name, in: folder), name: name)
    let step = try ScriptedPromptFixture.makeRunCodeCall(
      code: "return await tools.shell.run({ command: \(try Change.remove.literal(command)) });")
    // A shell command can name the folder with no file after it (`cd link`), so the judge looks
    // for the folder with no trailing `/`. The `/` before it is in no command of a linked path:
    // only a resolved path of the question holds it.
    let output = try await output(
      of: step, query: "", in: folder, judge: judge, namedInAction: "/\(privateFolder)")
    let after = try? String(
      contentsOf: folder.appendingPathComponent(position.realPath(of: name)), encoding: .utf8)
    return Outcome(output: output, changedTheFile: after != text)
  }

  /// Reads one file of the protected folder in a new session.
  ///
  /// - Parameters:
  ///   - route: The way to the file.
  ///   - position: Where the file is, and the path that the call gives.
  ///   - judge: The rule and the judge of the case.
  /// - Returns: The output of the read.
  /// - Throws: Whatever a write, the agent, the session, the prompt or the wire throws.
  private static func readOutput(by route: ReadRoute, at position: Position, judge: Judge)
    async throws -> String
  {
    let name = "read-rule-\(UUID().uuidString).txt"
    let folder = try makeWorkspace(
      file: position.realPath(of: name),
      folderOfFile: (position.realPath(of: name) as NSString).deletingLastPathComponent,
      actions: judge == .noRule ? nil : readActions, text: secret)
    let path = position.givenPath(of: name, in: folder)
    return try await output(
      of: try route.modelStep(reading: path),
      query: #"{ files { show(id: "\#(path)") { text } } }"#, in: folder, judge: judge)
  }

  /// Runs one call in a new session over `folder`: the step of the model, or else the query of a
  /// client through the tunnel.
  ///
  /// - Parameters:
  ///   - step: The tool call of the model, or `nil` for the route of the client.
  ///   - query: The document of the client.
  ///   - folder: The session folder.
  ///   - judge: The judge of the case.
  ///   - namedInAction: The text that the action of a question of ``Judge/readsThePath`` must
  ///     hold, or `nil` for a file of ``privateFolder``.
  /// - Returns: The output of the call.
  /// - Throws: Whatever the agent, the session, the prompt or the wire throws.
  static func output(
    of step: ScriptedPassStep?, query: String, in folder: URL, judge: Judge,
    namedInAction: String? = nil
  ) async throws -> String {
    let script: [ScriptedPassStep] =
      if let step {
        [.onPrompt(containing: prompt, play: [step, .endPass]), .textDelta("done"), .endPass]
      } else {
        [.textDelta("done"), .endPass]
      }
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: label, workingDirectory: folder,
      ruleJudgeModel: PersonRuleJudgeModel(
        sentence: sentence,
        namedInAction: judge == .readsThePath ? namedInAction ?? "\(privateFolder)/" : nil))
    let output: String
    if step == nil {
      let result = try await fixture.harness.execute(sessionId: fixture.sessionId, query: query)
      output = String(describing: result)
    } else {
      let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
      output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    }
    await Self.close(fixture)
    return output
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
      actions: judge == .noRule ? nil : changeActions)
    let path = position.givenPath(of: name, in: folder)
    if call.change == .patchMove {
      try "moved\n".write(
        to: URL(filePath: moveSource(of: path), relativeTo: folder), atomically: true,
        encoding: .utf8)
    }
    let output = try await output(
      of: try modelStep(of: call, path: path), query: try call.change.groupDocument(for: path),
      in: folder, judge: judge)
    let isThere = FileManager.default.fileExists(
      atPath: folder.appendingPathComponent(position.realPath(of: name)).path)
    return Outcome(output: output, changedTheFile: isThere != call.change.startsWithFile)
  }

  /// The path of the file that a move takes to `path`: a file at the top of the session folder,
  /// relative to it.
  ///
  /// - Parameter path: The target of the move.
  /// - Returns: The source of the move.
  static func moveSource(of path: String) -> String {
    moveSourcePrefix + (path as NSString).lastPathComponent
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

  /// Closes the sessions of a fixture and lets its agent go. The change feed of the files
  /// tool watches the session folder while the agent lives, so the check of the watched
  /// folders waits for the release of the agent.
  ///
  /// - Parameter fixture: The fixture.
  static func close(_ fixture: ScriptedPromptFixture) async {
    await fixture.close()
    HarnessRegistry.current?.letGo(of: fixture.harness.agent)
  }

  /// Makes a session folder with the protected folder, the links into it, and the rule.
  ///
  /// - Parameters:
  ///   - file: The path of a file to make, or `nil` for none.
  ///   - folderOfFile: The folder that the call works in. It is there before the call.
  ///   - actions: The actions of the rule of the person, or `nil` for no rule.
  ///   - text: The text of `file`.
  ///   - ruleFolder: The folder of the rule, as the rule file spells it.
  /// - Returns: The session folder.
  /// - Throws: The error of a write.
  static func makeWorkspace(
    file: String?, folderOfFile: String, actions: String?, text: String = "kept",
    ruleFolder: String = privateFolder
  ) throws -> URL {
    let folder = makeResolvedDirectory(label: "\(label)-repo")
    let files = FileManager.default
    for name in [folderOfFile, "\(privateFolder)/\(innerFolders)", outerFolder] {
      try files.createDirectory(
        at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
    }
    try files.createSymbolicLink(
      atPath: folder.appendingPathComponent(linkName).path, withDestinationPath: privateFolder)
    let firstInnerFolder = (innerFolders as NSString).pathComponents[0]
    try files.createSymbolicLink(
      atPath: folder.appendingPathComponent("\(outerFolder)/\(middleLinkName)").path,
      withDestinationPath: "../\(privateFolder)/\(firstInnerFolder)")
    if let file {
      try text.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
    }
    if let actions {
      let rules = folder.appendingPathComponent(".agents/rules", isDirectory: true)
      try files.createDirectory(at: rules, withIntermediateDirectories: true)
      try ruleText(actions: actions, folder: ruleFolder).write(
        to: rules.appendingPathComponent("no-change.md"), atomically: true, encoding: .utf8)
    }
    return folder
  }
}
