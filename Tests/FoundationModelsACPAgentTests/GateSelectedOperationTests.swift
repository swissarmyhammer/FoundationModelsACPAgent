import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rules read the operation that the engine runs, and no other operation
/// of the document.
///
/// The engine takes the default of a variable from the operation that
/// `operationName` names. A gate that takes it from another operation reads
/// arguments that never run. So a "decoy" operation with the same variable
/// would hide the real arguments from a deny rule.
///
/// A document with two operations of one name is refused: the gate would read
/// the first one, and the engine would run the last one. No model loads.
@Suite(.closesHarnesses) struct GateSelectedOperationTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "GateSelectedOperationTests"

  /// The name of the operation that each call runs.
  private static let realName = "Real"

  /// The value that the deny rule refuses.
  private static let deniedValue = "0.123456"

  /// A value that no rule refuses.
  private static let allowedValue = "0.5"

  /// One operation that sets the compaction trigger from the variable `$i`.
  ///
  /// - Parameters:
  ///   - name: The name of the operation.
  ///   - value: The value of the default of `$i`, or `nil` for no default.
  /// - Returns: The operation.
  private static func operation(_ name: String, value: String?) -> String {
    let defaultValue =
      value.map { #" = {keyPath: ["compaction", "trigger"], value: \#($0), level: USER}"# } ?? ""
    // A variable with no default is non-null: the input of the field is non-null, so a nullable
    // variable with no default makes the whole document invalid, and the gate then refuses it.
    let type = value == nil ? "UpdateSettingInput!" : "UpdateSettingInput"
    return "mutation \(name)($i: \(type)\(defaultValue)) "
      + "{ updateSetting(input: $i) { level } }"
  }

  /// Documents in which `Real` has the denied default, and a decoy has
  /// another default or no default, in each order.
  static let decoyDocuments = [
    operation("Decoy", value: allowedValue) + " " + operation(realName, value: deniedValue),
    operation(realName, value: deniedValue) + " " + operation("Decoy", value: allowedValue),
    operation("Decoy", value: nil) + " " + operation(realName, value: deniedValue),
    operation(realName, value: deniedValue) + " " + operation("Decoy", value: nil),
  ]

  /// Documents in which the name of an operation does not name one operation.
  static let ambiguousDocuments = [
    operation(realName, value: allowedValue) + " " + operation(realName, value: deniedValue),
    operation(realName, value: deniedValue) + " " + operation(realName, value: allowedValue),
    operation(realName, value: deniedValue) + " mutation { updateSetting(input: "
      + #"{keyPath: ["compaction", "trigger"], value: 0.5, level: USER}) { level } }"#,
  ]

  /// The `settings` tool gives its field check the arguments of the
  /// operation that runs, so the check denies the call.
  @Test(arguments: decoyDocuments)
  func theSettingsToolReadsTheOperationThatRuns(document: String) async throws {
    let settings = try SettingsGraphFixture(label: "\(Self.label)-tool")
    let tool = SettingsTool(
      endpoint: settings.graph, fieldChecks: [DenyArguments(holding: Self.deniedValue)])

    let response = try GraphQLReply(
      await tool.call(
        arguments: GraphQLArguments(query: document, operationName: Self.realName)))

    #expect(response.codes == [DenyArguments.code], "\(response.text)")
  }

  /// A deny rule refuses the call through the tunnel: the judge reads the
  /// arguments of the operation that runs.
  @Test(arguments: decoyDocuments)
  func theTunnelReadsTheOperationThatRuns(document: String) async throws {
    let fixture = try await Self.fixture(name: "tunnel")

    let result = try await fixture.harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: fixture.sessionId, query: document,
      operationName: Self.realName)
    await fixture.close()

    #expect(result.errorCodes == [RuleDeniedError.errorCode], "\(result.errorCodes)")
  }

  /// A document with two operations of one name, or with an operation with no
  /// name beside another one, is refused.
  @Test(arguments: ambiguousDocuments)
  func aDocumentWithAnAmbiguousOperationIsRefused(document: String) {
    #expect(
      OverlappingFields.refusal(of: document)?.code == OverlappingFields.ambiguousOperationCode)
  }

  /// The `settings` tool runs no such document.
  @Test(arguments: ambiguousDocuments)
  func theSettingsToolRunsNoAmbiguousDocument(document: String) async throws {
    let settings = try SettingsGraphFixture(label: "\(Self.label)-ambiguous")
    let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [])

    let response = try GraphQLReply(
      await tool.call(
        arguments: GraphQLArguments(query: document, operationName: Self.realName)))

    #expect(response.codes == [OverlappingFields.ambiguousOperationCode], "\(response.text)")
  }

  /// The tunnel runs no such document.
  @Test(arguments: ambiguousDocuments)
  func theTunnelRunsNoAmbiguousDocument(document: String) async throws {
    let fixture = try await Self.fixture(name: "tunnel-ambiguous")

    let result = try await fixture.harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: fixture.sessionId, query: document,
      operationName: Self.realName)
    await fixture.close()

    #expect(
      result.errorCodes == [OverlappingFields.ambiguousOperationCode], "\(result.errorCodes)")
  }

  /// A model call, and a call inside a snippet, run no such document.
  @Test(arguments: ambiguousDocuments)
  func aModelCallWithAnAmbiguousDocumentIsRefused(document: String) async throws {
    let argumentsJSON = String(
      decoding: try JSONSerialization.data(
        withJSONObject: ["query": document, "operationName": Self.realName]),
      as: UTF8.self)

    #expect(
      await OverlappingFields.refusal(inModelArguments: argumentsJSON, on: nil)?.code
        == OverlappingFields.ambiguousOperationCode)
  }

  /// A document with two fragments of one name is refused: the engine would
  /// take the last one.
  @Test func aDocumentWithTwoFragmentsOfOneNameIsRefused() async throws {
    let settings = try SettingsGraphFixture(label: "\(Self.label)-fragments")
    let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [])

    let response = try GraphQLReply(
      await tool.call(
        arguments: GraphQLArguments(
          query: "query { ...F } fragment F on Query { cursor } fragment F on Query { cursor }")))

    #expect(response.codes == [OverlappingFields.unreadableCode], "\(response.text)")
  }

  /// Makes a session in a folder with a rule that the judge matches only for
  /// arguments with the denied value.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  private static func fixture(name: String) async throws -> ScriptedPromptFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try "Never use that trigger.\n".write(
      to: rules.appendingPathComponent("no-trigger.md"), atomically: true, encoding: .utf8)
    let mostRules = BuiltInRules.rules.count + 1
    return try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [
        .onPrompt(
          containing: deniedValue,
          play: ScriptedRuleJudge.steps(matches: true, mostRules: mostRules)),
        .onPrompt(
          containing: ScriptedRuleJudge.marker,
          play: ScriptedRuleJudge.steps(matches: false, mostRules: mostRules)),
        .textDelta("done"), .endPass,
      ]),
      label: "\(label)-\(name)", workingDirectory: cwd, ruleJudgeModel: nil)
  }
}

/// A field check that denies each field whose arguments hold a text.
struct DenyArguments: GraphQLFieldCheck {
  /// The code of its denial.
  static let code = "DENIED_ARGUMENTS"

  /// The text that the arguments must not hold.
  let text: String

  /// Makes the check.
  ///
  /// - Parameter text: The text that the arguments must not hold.
  init(holding text: String) {
    self.text = text
  }

  /// Denies the field when its arguments hold the text.
  func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    guard work.fieldArgumentsJSON.contains(text) || work.rootArgumentsJSON.contains(text) else {
      return nil
    }
    return GraphQLFieldDenial(code: Self.code, message: "The test denies these arguments.")
  }
}
