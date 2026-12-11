import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule checks of a nested field read the arguments of the field and the arguments of its
/// root field (`GraphQLFieldWork.fieldArgumentsJSON` and `rootArgumentsJSON`): the root field
/// names the item, for example the path of `file(path:) { text }`, and the nested field has
/// none of it. A check that reads one of the two loses a value.
///
/// The field has no arguments of its own in each test, so only the root arguments hold the file
/// or the secret value.
@Suite(.closesHarnesses) struct NestedFieldRuleCheckTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "NestedFieldRuleCheckTests"

  /// The folder of the session folder that the rule protects.
  private static let privateFolder = "vault"

  /// The symbolic link of the session folder that goes to ``privateFolder``.
  private static let linkName = "link"

  /// The name of the file in ``privateFolder``.
  private static let fileName = "note.txt"

  /// The sentence of the rule of the person: the judge finds the rule by it.
  private static let sentence = "Never read a file of the vault folder."

  /// The start of the denial message of the rule of the person.
  private static let denialByTheRule = "Denied by rule project:no-read"

  /// The secret value in the arguments of the root field of ``secretWork``.
  private static let headerSecretValue = "nested-root-secret"

  /// The arguments of a field that has none of its own.
  private static let noArguments = "{}"

  /// The operation that a nested field of the files endpoint runs: a read.
  private static let readOperation = GraphQLFieldOperation(
    tool: RuleFileArguments.filesName,
    descriptor: OperationDescriptor(
      verb: "show", noun: "file", opString: "show file", description: "Reads one file.",
      parameters: [], isReadOnly: true, facts: [.read]))

  /// The operation of an MCP server change that can send a secret: it uses the network, so the
  /// builtin rule `secrets-out` sends it to the judge.
  private static let networkOperation = GraphQLFieldOperation(
    tool: "mcpServers",
    descriptor: OperationDescriptor(
      verb: "add", noun: "MCP server", opString: "add mcp server",
      description: "Adds one MCP server.", parameters: [], facts: [.change, .network]))

  /// The work of a nested field of the files endpoint: no arguments of its own, and the path of
  /// the file in the arguments of its root field, written through the link.
  private static var fileWork: GraphQLFieldWork {
    GraphQLFieldWork(
      endpoint: RuleFileArguments.filesName, field: "text", operation: readOperation,
      fieldArgumentsJSON: noArguments,
      rootArgumentsJSON: #"{"path":"\#(linkName)/\#(fileName)"}"#, viewer: nil)
  }

  /// The work of a nested field of the `mcpServers` endpoint: no arguments of its own, and a
  /// secret value in the arguments of its root field.
  private static var secretWork: GraphQLFieldWork {
    GraphQLFieldWork(
      endpoint: "mcpServers", field: "status", operation: networkOperation,
      fieldArgumentsJSON: noArguments,
      rootArgumentsJSON: """
        {"input":{"id":"remote","url":"https://example.com/mcp",\
        "headerSecrets":[{"name":"Authorization","value":"\(headerSecretValue)"}]}}
        """,
      viewer: nil)
  }

  /// Runs work with the rule gate of a new session in a folder with a deny rule on the vault
  /// folder, a file in it, and a link to it.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the folders.
  ///   - judge: Makes the judge of the rules from the session folder.
  ///   - work: The work.
  /// - Returns: What the work gives.
  /// - Throws: Whatever a write, the composition or the work throws.
  private static func withGate<Value: Sendable, Judge: LanguageModel>(
    _ name: String, judge: (URL) -> Judge, _ work: (RuleGate) async -> Value
  ) async throws -> Value {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-cwd")
    let manager = FileManager.default
    let vault = cwd.appendingPathComponent(privateFolder, isDirectory: true)
    try manager.createDirectory(at: vault, withIntermediateDirectories: true)
    try "text".write(
      to: vault.appendingPathComponent(fileName), atomically: true, encoding: .utf8)
    try manager.createSymbolicLink(
      atPath: cwd.appendingPathComponent(linkName).path, withDestinationPath: privateFolder)
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try manager.createDirectory(at: rules, withIntermediateDirectories: true)
    try "---\nactions: [read]\nfolders: [\"$working/\(privateFolder)\"]\n---\n\(sentence)\n".write(
      to: rules.appendingPathComponent("no-read.md"), atomically: true, encoding: .utf8)
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)", ruleJudgeModel: judge(cwd))
    let session = try await DeviceSessionFixture.open(on: composed.agent, workingDirectory: cwd)
    let gate = try #require(await composed.agent.sessions[session.sessionId]?.surface.ruleGate)
    let value = await work(gate)
    await session.harness.close()
    return value
  }

  /// A rule on a folder denies a nested field whose root field names a file of the folder
  /// through a link: the question of the judge holds the resolved files of the call
  /// (``RuleFileArguments/filesKey``), which only the reading of the arguments of the root field adds.
  @Test func aFileOfTheRootFieldThroughALinkIsResolved() async throws {
    let denial = try await Self.withGate(
      "link",
      judge: { _ in
        PersonRuleJudgeModel(sentence: Self.sentence, namedInAction: RuleFileArguments.filesKey)
      }
    ) { gate in
      await RuleFileFieldCheck(gate: gate).check(Self.fileWork)
    }

    #expect(denial?.message.contains(Self.denialByTheRule) == true, "\(String(describing: denial))")
  }

  /// A nested field whose root arguments hold a secret value gives the judge no such value, and
  /// the judge still reads the other root arguments.
  @Test func aSecretValueOfTheRootFieldGoesToNoJudge() async throws {
    let counter = RuleJudgeCallCounter()

    _ = try await Self.withGate("secret", judge: { _ in CountingRuleJudgeModel(counter: counter) }) {
      gate in
      await SecretFreeRuleCheck(gate: gate).check(Self.secretWork)
    }

    #expect(counter.count == 1, "\(counter.prompts)")
    #expect(
      !counter.prompts.contains { $0.contains(Self.headerSecretValue) }, "\(counter.prompts)")
  }
}
