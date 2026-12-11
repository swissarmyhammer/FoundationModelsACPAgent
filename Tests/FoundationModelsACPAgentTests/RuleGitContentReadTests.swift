import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// A person's deny rule on the tool operation `files read file` also meets the same read through
/// the model tool `graphql`: a content field of the group `git` (`GitCommit.diff`,
/// `GitStatusFile.diff`) is marked as `read file` of the tool `files`, so the rule gate checks it
/// as that operation and refuses it with `RULE_DENIED`.
///
/// The endpoint of those fields is `git`, not `files`. At Rules 7eda8b9 the `commands` hint of a
/// rule compared only the endpoint name of a field, so the rule was no candidate and the content
/// came back. The Rules backport `security-subject-fix` compares each operation of the mark too.
///
/// The rule says `actions: [read]`: a rule with no `actions` key is about changes only (Rules
/// `ActionFact`), and a content field only reads. The control case shows that the same rule
/// denies a model's direct `files read file` call of the same file at each Rules pin, so the rule
/// is well formed and only the route through `graphql` differs.
///
/// The judge is the scripted flash slot of the stub profile (`ruleJudgeModel: nil`): it says that
/// each rule of each judge call applies. No model loads.
@Suite(.closesHarnesses) struct RuleGitContentReadTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGitContentReadTests"

  /// The project rule of the person: its `commands` hint names the tool operation that a model's
  /// tool call would run to read a file, and its `actions` key makes it a rule about reads.
  private static let ruleText = """
    ---
    actions: [read]
    commands: [files read file]
    ---
    Never read the content of a file of this project.

    """

  /// The prompt that makes the model call `graphql`.
  private static let prompt = "Read the change with the graphql tool."

  /// The name of the branch of the repository of the session folder.
  private static let branch = "main"

  /// The content field of a commit: the diff of `HEAD`, which adds the Swift source file.
  private static let commitDiffQuery = #"{ git { commit(ref: "HEAD") { diff } } }"#

  /// The content field of an uncommitted file: the diff of the Swift source file, which has a
  /// line that is not committed.
  private static let statusDiffQuery = "{ git { status { files { items { path diff } } } } }"

  /// A content field in a list: the diff of each commit of the commit list.
  private static let commitListDiffQuery = "{ git { commits { items { diff } } } }"

  /// The head of each unified diff that git gives: the text of a diff, which a denied read
  /// does not hold.
  private static let diffText = "diff --git"

  /// The snippet of the control case: a direct read of the Swift source file of the repository.
  private static let directReadSnippet =
    #"return await tools.files.read({ path: "\#(GitVerbSupport.sourceFileName)" });"#

  /// Runs one document through the model tool `graphql` of a new session in a git repository
  /// with the rule of the suite: the model of the session calls the tool.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The output text of the call.
  /// - Throws: Whatever a git command, a write, the agent, the session or the prompt throws.
  private static func response(to query: String, name: String) async throws -> String {
    try await response(
      to: .toolCall(
        name: ToolCatalog.graphQLToolName,
        argumentsJSON: String(
          decoding: try JSONSerialization.data(withJSONObject: ["query": query]), as: UTF8.self)),
      name: name)
  }

  /// Runs one tool call of the model in a new session in a git repository with the rule of the
  /// suite.
  ///
  /// - Parameters:
  ///   - call: The tool call that the model makes.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The output text of the call.
  /// - Throws: Whatever a git command, a write, the agent, the session or the prompt throws.
  private static func response(to call: ScriptedPassStep, name: String) async throws -> String {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-repo")
    try await GitVerbSupport.makeDetachedRepository(in: cwd, branch: branch)
    try GitVerbSupport.appendCommentLine(in: cwd)
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try ruleText.write(
      to: rules.appendingPathComponent("no-file-read.md"), atomically: true, encoding: .utf8)
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(
        script: [
          ScriptedRuleJudge.step(matches: true, testRules: 1),
          .onPrompt(containing: prompt, play: [call, .endPass]), .textDelta("done"), .endPass,
        ]),
      label: "\(label)-\(name)", workingDirectory: cwd, ruleJudgeModel: nil)
    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()
    return output
  }

  /// The control: the same rule denies a model's direct `files read file` call of the same file.
  @Test func aDirectReadOfTheFileIsDenied() async throws {
    let response = try await Self.response(
      to: try ScriptedPromptFixture.makeRunCodeCall(code: Self.directReadSnippet),
      name: "direct-read")

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
  }

  /// A model's read of the diff of a commit through `graphql` meets the rule on `files read
  /// file`.
  @Test func aReadOfTheDiffOfACommitIsDenied() async throws {
    let response = try await Self.response(to: Self.commitDiffQuery, name: "commit-diff")

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
    #expect(!response.contains(Self.diffText), "\(response)")
  }

  /// A model's read of the diff of each commit of the commit list through `graphql` meets the
  /// rule on `files read file`: a content field in a list is checked too.
  @Test func aReadOfTheDiffsOfTheCommitListIsDenied() async throws {
    let response = try await Self.response(to: Self.commitListDiffQuery, name: "commit-list-diff")

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
    #expect(!response.contains(Self.diffText), "\(response)")
  }

  /// A model's read of the diff of an uncommitted file through `graphql` meets the rule on
  /// `files read file`.
  @Test func aReadOfTheDiffOfAnUncommittedFileIsDenied() async throws {
    let response = try await Self.response(to: Self.statusDiffQuery, name: "status-diff")

    #expect(response.contains(RuleDeniedError.errorCode), "\(response)")
    #expect(!response.contains(Self.diffText), "\(response)")
  }
}
