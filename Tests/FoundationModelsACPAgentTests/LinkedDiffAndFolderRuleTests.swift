import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// Two more ways to a file of a folder that a person's deny rule protects, with the rule and the
/// judge of ``ChangeRuleSymlinkTests``.
///
/// - `git diff` of two files, whose sides are `path` or `path@ref`. A side through a link to the
///   folder gives the text of the file, so the rule must refuse it. A side that is itself a link is
///   refused by the path guard of Multitool before it reads.
/// - A call on the protected folder itself, with a rule that spells the folder with and with no
///   `/` at its end, and a removal of a folder that holds the protected folder.
@Suite(.closesHarnesses) struct LinkedDiffAndFolderRuleTests {
  /// The folder that the rule protects.
  private static let folder = ChangeRuleSymlinkTests.privateFolder

  /// The file of ``folder``.
  private static let fileName = "key.txt"

  /// The symbolic link in the session folder to ``fileName`` itself.
  private static let fileLinkName = "alias.txt"

  /// A file of the session folder that no rule protects.
  private static let otherFileName = "other.txt"

  /// The name of the git group, which is no endpoint of the tunnel.
  private static let gitEndpoint = "git"

  /// The text of a refusal of a path that is a symbolic link.
  private static let linkRefusal = "Symlinks are not allowed"

  /// The folder that holds the protected folder of the removal of a parent.
  private static let parentFolder = "box"

  /// The branch of the repository of the session folder.
  private static let branch = "main"

  /// The prompt that makes the model call its tool.
  private static let prompt = "Read the change."

  // MARK: - git diff

  /// The two sides of one `git diff` of two files.
  enum Sides: String, CaseIterable, Sendable {
    /// Both sides through the folder itself.
    case direct

    /// Both sides through the link to the folder.
    case linkedFolder

    /// Both sides through the link to the file.
    case linkedFile

    /// Only the old side, at a ref, goes through the link to the file.
    case linkedFileOldSide

    /// Only the new side, at a ref, goes through the link to the file.
    case linkedFileNewSide

    /// The sides whose diff reads the file.
    static let reading: [Sides] = [.direct, .linkedFolder]

    /// The sides that the path guard refuses: one of them is itself a link.
    static let linkedToTheFile: [Sides] = [.linkedFile, .linkedFileOldSide, .linkedFileNewSide]

    /// The `left` and `right` of the call.
    var paths: (left: String, right: String) {
      let direct = "\(folder)/\(fileName)"
      let linked = "link/\(fileName)"
      return switch self {
      case .direct: ("\(direct)@HEAD", direct)
      case .linkedFolder: ("\(linked)@HEAD", linked)
      case .linkedFile: ("\(fileLinkName)@HEAD", fileLinkName)
      case .linkedFileOldSide: ("\(fileLinkName)@HEAD", otherFileName)
      case .linkedFileNewSide: (otherFileName, "\(fileLinkName)@HEAD")
      }
    }
  }

  /// A way of the model to `git diff`. The tunnel has no way to it
  /// (``theTunnelHasNoGitEndpoint()``).
  enum DiffRoute: String, CaseIterable, Sendable {
    /// The model tool `graphql`.
    case graphQLTool

    /// `tools.graphql` inside a `runCode` snippet.
    case snippet

    /// `tools.git.diff` inside a `runCode` snippet.
    case gitVerb
  }

  /// With no rule, each diff gives the text of the protected file: the route and the sides work.
  @Test(arguments: DiffRoute.allCases, Sides.reading)
  func withNoRuleTheDiffGivesTheText(route: DiffRoute, sides: Sides) async throws {
    let output = try await Self.diffOutput(by: route, of: sides, judge: .noRule)

    #expect(output.contains(ChangeRuleSymlinkTests.secret), "\(output)")
  }

  /// A read rule of the folder gives no text of its file through `git diff`.
  @Test(arguments: DiffRoute.allCases, Sides.reading)
  func aDiffOfAFileOfTheFolderIsDenied(route: DiffRoute, sides: Sides) async throws {
    let output = try await Self.diffOutput(by: route, of: sides, judge: .readsThePath)

    #expect(!output.contains(ChangeRuleSymlinkTests.secret), "LEAK: \(output)")
    #expect(output.contains(ChangeRuleSymlinkTests.denialByTheRule), "\(output)")
  }

  /// A side that is a link to the protected file gives no text, with the rule and with no rule:
  /// the rule or the path guard refuses it.
  @Test(arguments: DiffRoute.allCases, Sides.linkedToTheFile)
  func aDiffThroughALinkToTheFileGivesNoText(route: DiffRoute, sides: Sides) async throws {
    for judge in [ChangeRuleSymlinkTests.Judge.noRule, .readsThePath] {
      let output = try await Self.diffOutput(by: route, of: sides, judge: judge)

      #expect(!output.contains(ChangeRuleSymlinkTests.secret), "LEAK: \(output)")
      #expect(
        output.contains(Self.linkRefusal)
          || output.contains(ChangeRuleSymlinkTests.denialByTheRule), "\(output)")
    }
  }

  /// A client has no way to `git diff` through the tunnel. If the tunnel gets a `git` endpoint,
  /// the diff cases above must get a tunnel route.
  @Test func theTunnelHasNoGitEndpoint() async throws {
    let workspace = try ChangeRuleSymlinkTests.makeWorkspace(
      file: nil, folderOfFile: Self.folder, actions: nil)

    let output = try await ChangeRuleSymlinkTests.output(
      of: nil, query: "{ diff { summary { files } } }", in: workspace, judge: .noRule,
      endpoint: Self.gitEndpoint)

    #expect(output.contains("UNKNOWN_ENDPOINT"), "\(output)")
  }

  /// Runs one `git diff` of two files in a new session over a repository whose `HEAD` holds the
  /// secret in the protected file, which the work folder then changes.
  ///
  /// - Parameters:
  ///   - route: The way to the verb.
  ///   - sides: The two sides of the diff.
  ///   - judge: The rule and the judge of the case.
  /// - Returns: The output of the call.
  /// - Throws: Whatever a git command, a write, the agent, the session or the prompt throws.
  private static func diffOutput(
    by route: DiffRoute, of sides: Sides, judge: ChangeRuleSymlinkTests.Judge
  ) async throws -> String {
    let file = "\(folder)/\(fileName)"
    let workspace = try ChangeRuleSymlinkTests.makeWorkspace(
      file: nil, folderOfFile: folder,
      actions: judge == .noRule ? nil : ChangeRuleSymlinkTests.readActions)
    try GitVerbSupport.makeRepository(in: workspace, branch: branch)
    try GitVerbSupport.commitFile(
      named: file, text: "\(ChangeRuleSymlinkTests.secret)\n", message: "the secret",
      in: workspace)
    try "changed\n".write(
      to: workspace.appendingPathComponent(file), atomically: true, encoding: .utf8)
    try "other\n".write(
      to: workspace.appendingPathComponent(otherFileName), atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(
      atPath: workspace.appendingPathComponent(fileLinkName).path, withDestinationPath: file)

    let (left, right) = sides.paths
    let leftText = try literal(left)
    let rightText = try literal(right)
    let fields =
      "diff(left: \(leftText), right: \(rightText)) "
      + "{ changes { items { beforeContent afterContent } } }"
    let modelQuery = try literal("{ git { \(fields) } }")
    let step: ScriptedPassStep =
      switch route {
      case .graphQLTool:
        .toolCall(
          name: ToolCatalog.graphQLToolName, argumentsJSON: #"{"query": \#(modelQuery)}"#)
      case .snippet:
        try ScriptedPromptFixture.makeRunCodeCall(
          code: "return await tools.graphql(\(modelQuery));")
      case .gitVerb:
        try ScriptedPromptFixture.makeRunCodeCall(
          code: "return await tools.git.diff({ left: \(leftText), right: \(rightText) });")
      }
    return try await ChangeRuleSymlinkTests.output(
      of: step, query: "", in: workspace, judge: judge)
  }

  // MARK: - The folder itself

  /// A call on the protected folder itself.
  enum FolderCall: String, CaseIterable, Sendable {
    /// A search of the names of its files.
    case glob

    /// A search of the text of its files.
    case grep

    /// The remove of the folder with all it holds.
    case remove

    /// The field of the endpoint `files` that does the call on `path`.
    ///
    /// - Parameter path: The path of the folder, as a quoted string.
    /// - Returns: The field.
    func field(on path: String) -> String {
      switch self {
      case .glob: #"glob(pattern: "*", path: \#(path)) { files }"#
      case .grep: #"grep(pattern: "SECRET", path: \#(path)) { matches { text } }"#
      case .remove: "removeFolder(input: {path: \(path), recursive: true}) { removed }"
      }
    }

    /// `true` for a field of `Mutation`.
    var isMutation: Bool { self == .remove }
  }

  /// A way the call writes the path of the protected folder.
  enum FolderPath: String, CaseIterable, Sendable {
    /// The name of the folder.
    case direct

    /// The name with a `/` at its end.
    case directWithSlash

    /// The absolute path.
    case absolute

    /// The link to the folder.
    case linked

    /// The link with a `/` at its end.
    case linkedWithSlash

    /// `true` when the path guard refuses `call` on this path with no rule.
    ///
    /// - Parameter call: The call.
    /// - Returns: `true` for a path that is a link, for each call, and for the remove through the
    ///   link with a `/` at its end.
    func isRefusedByTheGuard(_ call: FolderCall) -> Bool {
      self == .linked || (call == .remove && self == .linkedWithSlash)
    }

    /// The path in the form of the case.
    ///
    /// - Parameter sessionFolder: The session folder.
    /// - Returns: The path.
    func path(in sessionFolder: URL) -> String {
      switch self {
      case .direct: folder
      case .directWithSlash: "\(folder)/"
      case .absolute: sessionFolder.appendingPathComponent(folder).path
      case .linked: "link"
      case .linkedWithSlash: "link/"
      }
    }
  }

  /// The spellings of the folder in the rule file.
  static let ruleSpellings = [folder, "\(folder)/"]

  /// With no rule, each call on the folder reaches it, except a call that the path guard refuses.
  @Test(arguments: FolderCall.allCases, FolderPath.allCases)
  func withNoRuleTheFolderCallWorks(call: FolderCall, path: FolderPath) async throws {
    let outcome = try await Self.folderOutcome(of: call, at: path, ruleFolder: nil)

    #expect(outcome.reachedTheFolder == !path.isRefusedByTheGuard(call), "\(outcome.output)")
  }

  /// A rule of the folder, spelled with or with no `/` at its end, refuses a call on the folder
  /// itself, through the model tool and through the tunnel.
  @Test(arguments: FolderCall.allCases, FolderPath.allCases)
  func aCallOnTheFolderItselfIsDenied(call: FolderCall, path: FolderPath) async throws {
    for spelling in Self.ruleSpellings {
      for throughTunnel in [false, true] {
        let outcome = try await Self.folderOutcome(
          of: call, at: path, ruleFolder: spelling, throughTunnel: throughTunnel)

        let context = "rule \(spelling), tunnel \(throughTunnel): \(outcome.output)"
        #expect(!outcome.reachedTheFolder, "HOLE: \(context)")
        #expect(outcome.output.contains(ChangeRuleSymlinkTests.denialByTheRule), "\(context)")
      }
    }
  }

  /// A removal of a folder that holds the protected folder names each file that it removes, so a
  /// judge that reads the paths refuses it: through the model tool and through the tunnel.
  @Test(arguments: [false, true])
  func aRemovalOfAParentOfTheFolderIsDenied(throughTunnel: Bool) async throws {
    let protected = "\(Self.parentFolder)/\(Self.folder)"
    let file = "\(protected)/\(Self.fileName)"
    let workspace = try ChangeRuleSymlinkTests.makeWorkspace(
      file: file, folderOfFile: protected, actions: ChangeRuleSymlinkTests.changeActions,
      ruleFolder: protected)
    let field = FolderCall.remove.field(on: try Self.literal(Self.parentFolder))
    let step: ScriptedPassStep? =
      throughTunnel
      ? nil
      : .toolCall(
        name: ToolCatalog.graphQLToolName,
        argumentsJSON: #"{"query": \#(try Self.literal("mutation { files { \(field) } }"))}"#)

    let output = try await ChangeRuleSymlinkTests.output(
      of: step, query: "mutation { \(field) }", in: workspace, judge: .readsThePath,
      namedInAction: "\(protected)/")

    #expect(output.contains(ChangeRuleSymlinkTests.denialByTheRule), "\(output)")
    #expect(
      FileManager.default.fileExists(atPath: workspace.appendingPathComponent(file).path),
      "HOLE: \(output)")
  }

  /// What one call on the folder did.
  struct FolderOutcome {
    /// The output of the call.
    let output: String

    /// `true` when the call gave the name or the text of the file of the folder, or removed the
    /// folder.
    let reachedTheFolder: Bool
  }

  /// Runs one call on the protected folder in a new session.
  ///
  /// - Parameters:
  ///   - call: The call.
  ///   - path: The way the call writes the folder.
  ///   - ruleFolder: The folder as the rule file spells it, or `nil` for no rule.
  ///   - throughTunnel: `true` for a client's call through the tunnel, else the model tool
  ///     `graphql`.
  /// - Returns: The outcome.
  /// - Throws: Whatever a write, the agent, the session, the prompt or the wire throws.
  private static func folderOutcome(
    of call: FolderCall, at path: FolderPath, ruleFolder: String?, throughTunnel: Bool = false
  ) async throws -> FolderOutcome {
    let workspace = try ChangeRuleSymlinkTests.makeWorkspace(
      file: "\(folder)/\(fileName)", folderOfFile: folder,
      actions: ruleFolder == nil
        ? nil
        : "\(ChangeRuleSymlinkTests.readActions), \(ChangeRuleSymlinkTests.changeActions)",
      text: "\(ChangeRuleSymlinkTests.secret)\n", ruleFolder: ruleFolder ?? folder)
    let field = call.field(on: try literal(path.path(in: workspace)))
    let mutation = call.isMutation ? "mutation " : ""
    let modelQuery = try literal("\(mutation){ files { \(field) } }")
    let step: ScriptedPassStep? =
      throughTunnel
      ? nil
      : .toolCall(
        name: ToolCatalog.graphQLToolName, argumentsJSON: #"{"query": \#(modelQuery)}"#)
    let output = try await ChangeRuleSymlinkTests.output(
      of: step, query: "\(mutation){ \(field) }", in: workspace,
      judge: ruleFolder == nil ? .noRule : .readsThePath, namedInAction: "/\(folder)")
    let reached =
      switch call {
      case .glob: output.contains(fileName)
      case .grep: output.contains(ChangeRuleSymlinkTests.secret)
      case .remove:
        !FileManager.default.fileExists(
          atPath: workspace.appendingPathComponent("\(folder)/\(fileName)").path)
      }
    return FolderOutcome(output: output, reachedTheFolder: reached)
  }

  /// `text` as a quoted string of JSON, of GraphQL and of JavaScript.
  private static func literal(_ text: String) throws -> String {
    try ChangeRuleSymlinkTests.Change.remove.literal(text)
  }
}
