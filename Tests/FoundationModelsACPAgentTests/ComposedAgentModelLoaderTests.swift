import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// `ComposedAgent.compose(...modelLoader:)`: a host composes the whole agent over a model loader
/// of its own, for example the scripted model with a template check, and gets the real
/// composition (configuration, profile, tools) over that model.
@Suite(.closesHarnesses) struct ComposedAgentModelLoaderTests {
  /// The text that only the scripted model answers. The echo model of the stub path answers
  /// with the prompt, so this text proves which model answered.
  private static let scriptedReply = "SCRIPTED-MODEL-LOADER-REPLY"

  /// The prompt.
  private static let promptText = "Which model answers?"

  /// Composes a stub agent over `loader`, opens one session, and runs one prompt.
  ///
  /// - Parameters:
  ///   - label: The directory label.
  ///   - loader: The model loader, or `nil` for the default loader.
  /// - Returns: The agent text of the prompt.
  /// - Throws: Whatever the composition, the wire or the wait throws.
  private static func answer(label: String, loader: (any ModelLoader)?) async throws -> String {
    let workspace = makeResolvedDirectory(label: "\(label)-repo")
    let composed = try await composeStubAgent(
      name: "test-agent", label: label, workspace: workspace, modelLoader: loader)
    let harness = await AgentClientHarness.makeRecording(agent: composed.agent)
    _ = try await harness.client.initialize(AgentClientHarness.makeInitializeRequest())
    let session = try await harness.client.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: workspace.path)))
    let sessionId = await MainActor.run { session.sessionId }
    _ = try await harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: sessionId, text: promptText))
    let collector = try #require(harness.collector)
    let updates = try await ScriptedPromptFixture.waitForIdle(collector)
    await harness.close()
    return ScriptedPromptFixture.agentText(in: updates)
  }

  /// A loader given to `compose` answers the prompts of the composed agent.
  @Test func aGivenLoaderAnswersThePromptsOfTheComposedAgent() async throws {
    let loader = makeScriptedModelLoader(
      script: [.textDelta(Self.scriptedReply), .endPass], templateCheck: try .allFamilies())

    let text = try await Self.answer(label: "ComposedAgentModelLoaderTests-given", loader: loader)

    #expect(text.contains(Self.scriptedReply))
  }

  /// With no loader, the stub path keeps its echo model.
  @Test func noLoaderKeepsTheModelOfTheModelSource() async throws {
    let text = try await Self.answer(label: "ComposedAgentModelLoaderTests-default", loader: nil)

    #expect(!text.contains(Self.scriptedReply))
    #expect(text.contains(Self.promptText))
  }
}
