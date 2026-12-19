import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// A model's change of an item through `graphql` shows to the person as a notice in the session
/// (card ^59ggexs; D78 (c)): the client gets the notice live, and the history of the session keeps
/// it, so a resume shows it again.
@Suite(.closesHarnesses) struct ModelChangeNoticeTests {
  /// The name of the rule of the session folder.
  private static let ruleName = "notice-rule"

  /// The id of the rule: a rule of the project layer.
  private static let ruleID = "project:\(ruleName)"

  /// The rule file.
  private static let ruleText = """
    ---
    commands: [git push]
    ---
    Never push to the main branch.

    """

  /// The prompt of each change.
  private static let prompt = "Make the change."

  /// The answer of each other pass.
  private static let reply = "done"

  /// One change of an item by the model.
  private struct Change: Sendable {
    /// The document of the `graphql` call.
    let mutation: String

    /// The id of the item that the notice names, or `nil` when the package makes the id (a
    /// marketplace gets its id from Marketplaces).
    let itemID: String?

    /// The change that the notice names (`PersonNotice.Kind`).
    let kind: PersonNotice.Kind

    /// Whether the change of the model waits for the person to approve it. An add of an MCP
    /// server by the model asks the person first (Multitool ^gnyvazp).
    var asksApproval = false
  }

  /// The model turns the rule off.
  private static let ruleChange = Change(
    mutation: #"mutation { rules { update(input: {id: "\#(ruleID)", enabled: false}) { id } } }"#,
    itemID: ruleID, kind: .turnedOff)

  /// The model adds a marketplace that is off, so nothing syncs.
  private static let marketplaceChange = Change(
    mutation:
      #"mutation { marketplaces { add(input: {url: "https://example.com/notice.git", enabled: false}) { id } } }"#,
    itemID: nil, kind: .added)

  /// The model adds an MCP server that is off, so nothing connects.
  private static let mcpServerChange = Change(
    mutation:
      #"mutation { mcpServers { add(input: {id: "notice-server", url: "https://example.com/mcp", enabled: false}) { id } } }"#,
    itemID: "notice-server", kind: .added, asksApproval: true)

  /// The script of the model: the test prompt plays the `graphql` call of `change`; each other
  /// pass plays the reply.
  ///
  /// - Parameter change: The change.
  /// - Returns: The script.
  /// - Throws: When the arguments cannot be encoded.
  private static func script(of change: Change) throws -> [ScriptedPassStep] {
    let arguments = String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": change.mutation]), as: UTF8.self)
    return [
      .onPrompt(
        containing: prompt,
        play: [.toolCall(name: ToolCatalog.graphQLToolName, argumentsJSON: arguments), .endPass]),
      .textDelta(reply), .endPass,
    ]
  }

  /// `true` when `update` is the person notice of `change`.
  ///
  /// - Parameters:
  ///   - update: An update of the session.
  ///   - change: The change.
  /// - Returns: `true` for the notice of the change.
  private static func isNotice(_ update: SessionUpdate, of change: Change) -> Bool {
    guard case .notice(let notice) = update, case .object(let meta)? = notice.meta else {
      return false
    }
    let sameItem = change.itemID.map { meta["itemID"] == .string($0) } ?? true
    return meta["kind"] == .string(SessionPersonNoticeSink.kind) && sameItem
      && meta["change"] == .string(change.kind.rawValue)
  }

  /// Runs the prompt of `change` in a session, and gives the notices of the change that the client
  /// got live and that the history keeps.
  ///
  /// - Parameters:
  ///   - change: The change.
  ///   - label: The label of the folders of the test.
  /// - Returns: The count of the live notices and of the kept notices of the change.
  /// - Throws: Whatever the fixture, the prompt or a wait throws.
  private static func notices(of change: Change, label: String) async throws -> (live: Int, kept: Int) {
    let cwd = makeResolvedDirectory(label: "ModelChangeNoticeTests-\(label)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try ruleText.write(
      to: rules.appendingPathComponent("\(ruleName).md"), atomically: true, encoding: .utf8)
    let fixture = try await ScriptedPromptFixture.make(
      script: try script(of: change), label: "ModelChangeNoticeTests-\(label)", workingDirectory: cwd,
      resolvesRequests: change.asksApproval)
    if change.asksApproval {
      // The person approves the change of the model, so the change is made.
      try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt) {
        let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
        await MainActor.run {
          fixture.session.acceptElicitation(pending.id, content: .object(["answer": .bool(true)]))
        }
      }
    } else {
      try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    }
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the person notice of the change"
    ) { updates in updates.contains { isNotice($0.update, of: change) } }
    let kept = await fixture.harness.agent.sessions[fixture.sessionId]?.history
      .replayedTranscriptUpdates ?? []
    await fixture.close()
    return (
      updates.filter { isNotice($0.update, of: change) }.count,
      kept.filter { isNotice($0, of: change) }.count
    )
  }

  /// A model that turns a rule off makes one live notice, and the history keeps it.
  @Test func aModelThatTurnsARuleOffMakesANotice() async throws {
    let counts = try await Self.notices(of: Self.ruleChange, label: "rule")

    #expect(counts.live == 1)
    #expect(counts.kept == 1)
  }

  /// A model that adds a marketplace makes one live notice, and the history keeps it.
  @Test func aModelThatAddsAMarketplaceMakesANotice() async throws {
    let counts = try await Self.notices(of: Self.marketplaceChange, label: "marketplace")

    #expect(counts.live == 1)
    #expect(counts.kept == 1)
  }

  /// A model that adds an MCP server makes one live notice, and the history keeps it.
  @Test func aModelThatAddsAnMCPServerMakesANotice() async throws {
    let counts = try await Self.notices(of: Self.mcpServerChange, label: "mcpServer")

    #expect(counts.live == 1)
    #expect(counts.kept == 1)
  }
}
