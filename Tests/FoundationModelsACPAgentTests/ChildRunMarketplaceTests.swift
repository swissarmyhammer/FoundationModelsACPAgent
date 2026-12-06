import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The marketplace list is user configuration, as the MCP servers are
/// (D193). The `marketplaces` tool of a root session changes it. A child agent
/// run gets that tool too, but it can only read and check the list: the tool
/// refuses each change with a corrective.
@Suite(.closesHarnesses) struct ChildRunMarketplaceTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ChildRunMarketplaceTests"

  /// The agent that the root session starts.
  private static let childAgent = "configurer"

  /// The marker of the prompt of the root session that starts the child.
  private static let rootMarker = "ROOT-STARTS-A-CONFIGURING-CHILD"

  /// The marker of the prompt of the root session that adds a marketplace.
  private static let rootAddMarker = "ROOT-ADDS-A-MARKETPLACE"

  /// The marker of the prompt of the child.
  private static let childMarker = "CHILD-CHANGES-THE-MARKETPLACES"

  /// The URL of the marketplace that a call adds.
  private static let url = "https://example.com/child-marketplace.git"

  /// The call that adds the marketplace. The marketplace is off, thus no store
  /// fetches it.
  private static let addCall = ScriptedPassStep.toolCall(
    name: MarketplacesTool.toolName,
    argumentsJSON: #"{"op":"add marketplace","url":"\#(url)","enabled":false}"#)

  /// The call that lists the marketplaces.
  private static let listCall = ScriptedPassStep.toolCall(
    name: MarketplacesTool.toolName, argumentsJSON: #"{"op":"list marketplaces"}"#)

  /// The call that checks the marketplaces. The list has only the fixture
  /// folder, thus the call uses no network.
  private static let checkCall = ScriptedPassStep.toolCall(
    name: MarketplacesTool.toolName, argumentsJSON: #"{"op":"check marketplaces"}"#)

  /// The JSON text of the outputs of the tool calls of one session.
  ///
  /// - Parameters:
  ///   - updates: The notifications.
  ///   - sessionId: The session.
  /// - Returns: The texts, joined.
  private static func toolOutputText(
    in updates: [UpdateSessionNotification], of sessionId: SessionId
  ) throws -> String {
    try updates.filter { $0.sessionId == sessionId }.compactMap { notification -> String? in
      guard case .toolCallUpdate(let update) = notification.update else { return nil }
      var text = ""
      if case .value(let output) = update.rawOutput {
        text += String(decoding: try JSONEncoder().encode(output), as: UTF8.self)
      }
      if case .value(let content) = update.content {
        text += String(decoding: try JSONEncoder().encode(content), as: UTF8.self)
      }
      return text
    }.joined()
  }

  /// The number of tool calls of the sessions other than `root` that
  /// ended.
  ///
  /// - Parameters:
  ///   - updates: The notifications.
  ///   - root: The root session.
  /// - Returns: The number of ended calls.
  private static func endedCalls(in updates: [UpdateSessionNotification], otherThan root: SessionId)
    -> Int
  {
    Set(
      updates.filter { $0.sessionId != root }.compactMap { notification -> ToolCallId? in
        guard case .toolCallUpdate(let update) = notification.update,
          case .value(let status) = update.status, status == .completed || status == .failed
        else { return nil }
        return update.toolCallId
      }
    ).count
  }

  /// Runs a child agent run that plays `calls`.
  ///
  /// - Parameters:
  ///   - calls: The calls of the child.
  ///   - label: The label of the folders.
  /// - Returns: The sources of the marketplace list after the calls, and the
  ///   text of the outputs of the calls.
  private static func runChild(playing calls: [ScriptedPassStep], label: String) async throws -> (
    sources: [MarketplaceSource], output: String
  ) {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    try AgentsToolTests.writeAgent(named: childAgent, in: cwd)
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: childMarker, play: calls + [.endPass]),
      .onPrompt(
        containing: rootMarker,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childMarker), .endPass]),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: label, workingDirectory: cwd)
    let root = fixture.sessionId
    let prompt = Task {
      try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: rootMarker))
    }
    let updates = try await fixture.collector.wait(for: "the calls of the child end") {
      endedCalls(in: $0, otherThan: root) >= calls.count
    }
    let entries = try await fixture.harness.agent.marketplaceRegistry.marketplaces()
    let child = try #require(updates.first { $0.sessionId != root }?.sessionId)
    let output = try toolOutputText(in: updates, of: child)
    prompt.cancel()
    await fixture.close()
    return (sources: entries.map(\.source), output: output)
  }

  /// A child run that adds a marketplace gets the refusal `CHILD_RUN`, and the
  /// list does not change. Its list call and its check call give the
  /// marketplace of the list.
  @Test func aChildRunCanOnlyReadAndCheckTheMarketplaces() async throws {
    let (sources, output) = try await Self.runChild(
      playing: [Self.addCall, Self.listCall, Self.checkCall], label: Self.label)

    #expect(sources == [ProfileMarketplaceFixture.source])
    #expect(output.contains("\(ChildAgentRun.refusalCode): "), "\(output)")
    #expect(
      output.components(separatedBy: ProfileMarketplaceFixture.marketplaceDescription).count - 1 >= 2,
      "\(output)")
  }

  /// A child run that writes the list with the `settings` tool gets the same
  /// refusal, and the list does not change.
  @Test func aChildRunCannotChangeTheMarketplacesWithTheSettingsTool() async throws {
    let code = """
      const answer = await tools.settings.querySettings({
          query: "mutation { updateSetting(input: {keyPath: [\\"tools\\", \\"marketplaces\\"], value: [{url: \\"\(Self.url)\\", enabled: false}], level: USER}) { level } }"
      });
      return typeof answer === "string" ? answer : JSON.stringify(answer);
      """

    let (sources, output) = try await Self.runChild(
      playing: [try ScriptedPromptFixture.makeRunCodeCall(code: code)], label: "\(Self.label)-settings")

    #expect(sources == [ProfileMarketplaceFixture.source])
    #expect(output.contains(ChildAgentRun.refusalCode), "\(output)")
  }

  /// A root session adds a marketplace with its `marketplaces` tool.
  @Test func aRootSessionChangesTheMarketplaces() async throws {
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: Self.rootAddMarker, play: [Self.addCall, .endPass]),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: "\(Self.label)-root")
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.rootAddMarker))
    _ = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    let entries = try await fixture.harness.agent.marketplaceRegistry.marketplaces()
    await fixture.close()

    #expect(
      entries.map(\.source) == [ProfileMarketplaceFixture.source, MarketplaceSource(Self.url, enabled: false)])
  }
}
