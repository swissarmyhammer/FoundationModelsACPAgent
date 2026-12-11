import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
import Testing

@testable import FoundationModelsACPAgent

/// A document with a raw line break inside a quoted string does not get past
/// the depth limit.
///
/// On the app line the name rewrite of Extras repaired such a string, so a scan
/// that ended the string at the line break would not count the brackets after
/// it. This line has no name rewrite: a raw line break in a quoted string is a
/// syntax error. These tests hold that no path runs such a deep document. No
/// model loads.
@Suite(.closesHarnesses) struct GateRawLineBreakTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "GateRawLineBreakTests"

  /// A depth far over ``GraphQLDocumentLimits/mostDepth``.
  private static let deepLevels = 60

  /// Each raw line break.
  private static let lineBreaks = ["\n", "\r", "\r\n"]

  /// A document with a raw line break inside a string, and then
  /// ``deepLevels`` nested selection sets.
  ///
  /// - Parameter lineBreak: The line break.
  /// - Returns: The document.
  private static func deepDocument(_ lineBreak: String) -> String {
    "{ __type(name: \"a\(lineBreak)b\") "
      + String(repeating: "{ a ", count: deepLevels)
      + String(repeating: "}", count: deepLevels) + " }"
  }

  /// The tunnel refuses the deep document for its depth.
  @Test(arguments: lineBreaks)
  func theTunnelRefusesTheDepthAfterARawLineBreak(lineBreak: String) async throws {
    let fixture = try await Self.session(name: "tunnel-deep")

    let result = try await fixture.harness.execute(
      sessionId: fixture.sessionId,
      query: Self.deepDocument(lineBreak))
    await fixture.harness.close()

    #expect(result.errorCodes == [OverlappingFields.limitCode], "\(result.errorCodes)")
  }

  /// A model call of the `graphql` tool does not run the deep document: the
  /// hook blocks it. The redaction of the secret values does not read a
  /// document over a limit, so its refusal can come first.
  @Test(arguments: lineBreaks)
  func theGraphQLToolRefusesTheDepthAfterARawLineBreak(lineBreak: String) async throws {
    let fixture = try await Self.session(name: "model-deep")

    let decision = try await Self.decision(of: Self.deepDocument(lineBreak), in: fixture)
    await fixture.harness.close()

    guard case .block = decision else {
      Issue.record("the call runs: \(decision)")
      return
    }
  }

  /// The answer of the hook for a model call of `graphql` with `query`.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - fixture: The session of the call.
  /// - Returns: The answer.
  /// - Throws: The error of the encoder.
  private static func decision(of query: String, in fixture: DeviceSessionFixture) async throws
    -> PreDecision<PreToolUse>
  {
    let argumentsJSON = String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": query]), as: UTF8.self)
    let directory = fixture.workingDirectory
    return await RuleGateHook(agent: fixture.agent).pre(
      HookContext(
        session: HookSession(
          sessionID: fixture.sessionId.rawValue, sessionKey: fixture.sessionId.rawValue,
          parentSessionID: nil, workingDirectory: directory, dataDirectory: directory),
        event: PreToolUse(
          toolCallID: "call", toolName: ToolCatalog.graphQLToolName,
          argumentsJSON: argumentsJSON)))
  }

  /// Composes the stub agent with a judge that matches no rule, and opens one
  /// session.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The session.
  /// - Throws: Whatever the composition or the wire throws.
  private static func session(name: String) async throws -> DeviceSessionFixture {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      ruleJudgeModel: NoMatchRuleJudgeModel())
    return try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
  }
}
