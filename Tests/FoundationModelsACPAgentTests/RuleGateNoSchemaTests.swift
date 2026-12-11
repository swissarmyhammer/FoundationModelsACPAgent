import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsHooks
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// A call of the `graphql` tool whose schema the rules do not have does not
/// run: without the schema the agent cannot make each check of the document.
///
/// The hook has the schema for a live session, and for a sub-agent run of a
/// live session: the run mounts the groups of the session that started it.
/// The root session of the family is not enough: a run that a fork started has
/// the source of the fork as its root. No model loads.
@Suite(.closesHarnesses) struct RuleGateNoSchemaTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateNoSchemaTests"

  /// The id of a session that the agent does not have.
  private static let unknownID = "01UNKNOWNSESSION0000000000"

  /// The id of a sub-agent run that is not in the session table.
  private static let childID = "01CHILDSESSION000000000000"

  /// The arguments of a call that reads the schema only.
  private static let argumentsJSON = #"{"query":"{ __typename }"}"#

  /// A session of the event, as the test names it.
  enum Caller: CaseIterable, Sendable {
    /// No session of the agent.
    case unknown

    /// A run whose parent the agent does not have, in the family of a live
    /// session.
    case grandchild
  }

  /// The hook blocks the call of a session whose schema it does not have.
  @Test(arguments: Caller.allCases)
  func aCallWithNoSchemaIsBlocked(caller: Caller) async throws {
    let fixture = try await Self.session(name: "blocked-\(caller)")
    let root = fixture.session.sessionId.rawValue
    let session =
      switch caller {
      case .unknown: Self.hookSession(Self.unknownID, parent: nil, root: Self.unknownID)
      case .grandchild: Self.hookSession(Self.childID, parent: Self.unknownID, root: root)
      }

    let decision = await Self.decision(of: fixture.agent, in: session)
    await fixture.session.harness.close()

    guard case .block(let reason) = decision else {
      Issue.record("the call runs: \(decision)")
      return
    }
    #expect(reason.hasPrefix(OverlappingFields.noSchemaCode), "\(reason)")
  }

  /// A run that a live session started has the schema of that session, so its
  /// call is not blocked.
  @Test func aCallOfARunOfALiveSessionIsNotBlocked() async throws {
    let fixture = try await Self.session(name: "child")
    let root = fixture.session.sessionId.rawValue

    let decision = await Self.decision(
      of: fixture.agent, in: Self.hookSession(Self.childID, parent: root, root: root))
    await fixture.session.harness.close()

    #expect(decision == .proceed)
  }

  /// A `tools.graphql` call inside a snippet with no schema is denied.
  @Test func aSnippetCallWithNoSchemaIsDenied() async throws {
    let fixture = try await Self.session(name: "snippet")
    let gate = try #require(
      await fixture.agent.sessions[fixture.session.sessionId]?.surface.ruleGate)

    let verdict = await RuleGateWork.innerCallCheck(
      gate: gate, lookup: RuleGateWork.operationLookup(of: []), runShell: nil)(
        InnerCall(
          path: ToolCatalog.graphQLToolName, op: ToolCatalog.graphQLToolName,
          argumentsJSON: Self.argumentsJSON, facts: [.read]))
    await fixture.session.harness.close()

    guard case .deny(let code, _) = verdict else {
      Issue.record("the call was allowed")
      return
    }
    #expect(code == OverlappingFields.noSchemaCode)
  }

  /// The answer of the hook for a `graphql` call.
  ///
  /// - Parameters:
  ///   - agent: The agent.
  ///   - session: The session of the event.
  /// - Returns: The answer.
  private static func decision(of agent: RoutedACPAgent, in session: HookSession) async
    -> PreDecision<PreToolUse>
  {
    await RuleGateHook(agent: agent).pre(
      HookContext(
        session: session,
        event: PreToolUse(
          toolCallID: "call", toolName: ToolCatalog.graphQLToolName,
          argumentsJSON: argumentsJSON)))
  }

  /// A hook session.
  ///
  /// - Parameters:
  ///   - id: The id of the session.
  ///   - parent: The id of its parent, or `nil`.
  ///   - root: The id of the root of its family.
  /// - Returns: The session.
  private static func hookSession(_ id: String, parent: String?, root: String) -> HookSession {
    let directory = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
    return HookSession(
      sessionID: id, sessionKey: root, parentSessionID: parent, rootSessionID: root,
      workingDirectory: directory, dataDirectory: directory)
  }

  /// Composes the stub agent with a judge that matches no rule, and opens one
  /// session.
  ///
  /// - Parameter name: The name of the test, for the folders.
  /// - Returns: The agent and its session.
  /// - Throws: Whatever the composition or the wire throws.
  private static func session(name: String) async throws
    -> (agent: RoutedACPAgent, session: DeviceSessionFixture)
  {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "\(label)-\(name)",
      ruleJudgeModel: NoMatchRuleJudgeModel())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent, workingDirectory: makeResolvedDirectory(label: "\(label)-\(name)-cwd"))
    return (composed.agent, session)
  }
}
