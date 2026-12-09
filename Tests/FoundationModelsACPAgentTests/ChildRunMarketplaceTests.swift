import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsMarketplaces
import FoundationModelsSkills
import Testing

@testable import FoundationModelsACPAgent

/// The marketplace list is user configuration, as the MCP servers are
/// (D193). A model changes it through the `marketplaces` group of the
/// `graphql` tool, because each marketplace operation is in GraphQL only
/// (Extras step 4). A root session changes the list. A child agent run gets
/// the group too, but it can only read the list: each change is refused with
/// `CHILD_RUN`.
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

  /// The model call of the `graphql` tool that adds the marketplace. The
  /// marketplace is off, thus no store fetches it.
  private static var addCall: ScriptedPassStep {
    get throws {
      try GraphQLToolTests.graphQLCall(
        #"mutation { marketplaces { add(input: {url: "\#(url)", enabled: false}) { id } } }"#)
    }
  }

  /// The model call of the `graphql` tool that lists the marketplaces.
  private static var listCall: ScriptedPassStep {
    get throws {
      try GraphQLToolTests.graphQLCall("{ marketplaces { list { items { id description } } } }")
    }
  }

  /// The model call of the `graphql` tool that shows the marketplace of the
  /// fixture.
  private static var showCall: ScriptedPassStep {
    get throws {
      try GraphQLToolTests.graphQLCall(
        #"{ marketplaces { show(id: "\#(ProfileMarketplaceFixture.marketplaceId)") { id description } } }"#
      )
    }
  }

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
  static func endedCalls(in updates: [UpdateSessionNotification], otherThan root: SessionId)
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
  /// - Returns: The sources of the marketplace list after the calls, the
  ///   sources that a load of the full stack of the working folder gives, and
  ///   the text of the outputs of the calls.
  private static func runChild(playing calls: [ScriptedPassStep], label: String) async throws -> (
    sources: [MarketplaceSource], loaded: [MarketplaceSource], output: String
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
    let loaded = try fixture.harness.agent.settingsStore
      .makeConfigurationLoader(workingDirectory: cwd).load()
    let child = try #require(updates.first { $0.sessionId != root }?.sessionId)
    let output = try toolOutputText(in: updates, of: child)
    prompt.cancel()
    await fixture.close()
    return (
      sources: entries.map(\.source), loaded: loaded.configuration.tools.marketplaces,
      output: output
    )
  }

  /// A child run that adds a marketplace through the `graphql` tool gets the
  /// refusal `CHILD_RUN`, and the list does not change. Its list call and its
  /// show call give the marketplace of the list.
  @Test func aChildRunCanOnlyReadTheMarketplaces() async throws {
    let (sources, _, output) = try await Self.runChild(
      playing: [try Self.addCall, try Self.listCall, try Self.showCall], label: Self.label)

    #expect(sources == [ProfileMarketplaceFixture.source])
    #expect(output.contains(ChildAgentRun.refusalCode), "\(output)")
    #expect(
      output.components(separatedBy: ProfileMarketplaceFixture.marketplaceDescription).count - 1 >= 2,
      "\(output)")
  }

  /// A child run that adds a marketplace with `tools.graphql` in a `runCode`
  /// snippet gets the same refusal, and the list does not change.
  @Test func aChildRunCannotAddAMarketplaceWithGraphQLInRunCode() async throws {
    let code = """
      const answer = await tools.graphql(
          'mutation { marketplaces { add(input: {url: "\(Self.url)", enabled: false}) { id } } }');
      return typeof answer === "string" ? answer : JSON.stringify(answer);
      """

    let (sources, _, output) = try await Self.runChild(
      playing: [try ScriptedPromptFixture.makeRunCodeCall(code: code)],
      label: "\(Self.label)-run-code")

    #expect(sources == [ProfileMarketplaceFixture.source])
    #expect(output.contains(ChildAgentRun.refusalCode), "\(output)")
  }

  /// A child run that writes the list with the `settings` tool gets the same
  /// refusal, and the list does not change.
  @Test func aChildRunCannotChangeTheMarketplacesWithTheSettingsTool() async throws {
    let code = """
      const answer = await tools.settings.query({
          query: "mutation { updateSetting(input: {keyPath: [\\"tools\\", \\"marketplaces\\"], value: [{url: \\"\(Self.url)\\", enabled: false}], level: USER}) { level } }"
      });
      return typeof answer === "string" ? answer : JSON.stringify(answer);
      """

    let (sources, _, output) = try await Self.runChild(
      playing: [try ScriptedPromptFixture.makeRunCodeCall(code: code)], label: "\(Self.label)-settings")

    #expect(sources == [ProfileMarketplaceFixture.source])
    #expect(output.contains(ChildAgentRun.refusalCode), "\(output)")
  }

  /// A child run that hides a list in a template condition in the text of a key
  /// gets the refusal (^m9778hf). The fixture list is in the defaults layer, thus
  /// the user file stores no list. The condition is false in the render of the
  /// user level in the store, and true in a load of the full stack, which has the
  /// project layer. The load after the call gives the list from before the call.
  @Test func aChildRunCannotAddAListThatALaterLoadApplies() async throws {
    let tools: [String: Any] = [
      ChildRunTemplateSettingTests.attackKey(condition: "dotfolder_name"): true
    ]
    let value = String(decoding: try JSONSerialization.data(withJSONObject: tools), as: UTF8.self)
    let code = """
      const answer = await tools.settings.query({
          query: "mutation($value: JSON!) { updateSetting(input: {keyPath: [\\"tools\\"], value: $value, level: USER}) { level } }",
          variables: JSON.stringify({value: \(value)})
      });
      return typeof answer === "string" ? answer : JSON.stringify(answer);
      """

    let (_, loaded, output) = try await Self.runChild(
      playing: [try ScriptedPromptFixture.makeRunCodeCall(code: code)],
      label: "\(Self.label)-template")

    #expect(loaded == [ProfileMarketplaceFixture.source])
    #expect(output.contains(ChildAgentRun.refusalCode), "\(output)")
  }

  /// A root session adds a marketplace through the `graphql` tool.
  @Test func aRootSessionChangesTheMarketplaces() async throws {
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: Self.rootAddMarker, play: [try Self.addCall, .endPass]),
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
