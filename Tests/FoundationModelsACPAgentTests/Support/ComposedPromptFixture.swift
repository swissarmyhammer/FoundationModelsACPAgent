import Foundation
import FoundationModelsACP
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestSupport
import Testing

@testable import acp_agent

/// One prompt against an agent the shared `AgentComposition` built
/// (cli-plan.md §5.10): compose over an environment and a working
/// directory, drive one prompt through the in-process harness, and give
/// back the text the prompt streamed.
///
/// The composition suite and the `acp` suite both drive a prompt this way,
/// and the `acp` suite drives one over each wire of cli-plan.md §4, so the
/// composition and the drive stand in one place and cannot drift.
enum ComposedPromptFixture {
  /// What one composed prompt gave: the session it ran in, and the agent
  /// text it streamed.
  struct Outcome {
    /// The session the prompt opened and ran in.
    let sessionId: SessionId

    /// The streamed agent text, chunks joined in arrival order.
    let text: String
  }

  /// The environment variable that roots the user configuration layer,
  /// injected so no composition touches the real home directory.
  private static let configHomeVariable = "XDG_CONFIG_HOME"

  /// The environment variable that roots the local root of the home,
  /// injected so no composition writes into the real home directory.
  private static let dataHomeVariable = "XDG_DATA_HOME"

  /// The folder in `configHome` that the environment of a suite gives as
  /// ``dataHomeVariable``.
  private static let dataHomeFolderName = "xdg-data"

  /// The environment a suite composes the CLI agent over: the stub model,
  /// the user layer rooted at `configHome`, the local root of the home in a
  /// folder of `configHome` (so the record of the addresses of the secrets,
  /// card ^m9df7c5, never goes into the real home), and the defaults layer
  /// of `StubAgentDefaultsLayer`, which turns the code context and the
  /// skills marketplaces off for each session.
  ///
  /// - Parameter configHome: The directory the user layer roots under.
  /// - Returns: The environment.
  /// - Throws: The write error of the defaults layer.
  static func makeStubEnvironment(configHome: URL) throws -> [String: String] {
    try StubAgentDefaultsLayer.makeEnvironment(
      name: AgentComposition.dotfolderName,
      base: [
        configHomeVariable: configHome.path,
        dataHomeVariable: configHome.appendingPathComponent(
          dataHomeFolderName, isDirectory: true
        ).path,
      ])
  }

  /// Composes the agent over `environment`, runs `prompt` as one prompt
  /// in `workspace`, and returns the agent text the prompt streamed.
  ///
  /// - Parameters:
  ///   - environment: The environment the composition reads.
  ///   - workspace: The session working directory.
  ///   - prompt: The text of the one prompt.
  ///   - wire: The transport pair the prompt runs over. The in-process
  ///     pair by default.
  /// - Returns: The streamed agent text, chunks joined in arrival order.
  /// - Throws: Whatever the composition, the handshake or the prompt
  ///   throws.
  static func answerText(
    environment: [String: String],
    workspace: URL,
    prompt: String,
    wire: HarnessWire = .makeInMemory()
  ) async throws -> String {
    try await run(
      environment: environment, workspace: workspace, prompt: prompt, wire: wire
    ).text
  }

  /// Composes the agent of the CLI (`AgentComposition.compose`), and gives it
  /// to the trait of the test, which shuts it down after the test. Thus each
  /// folder watch of the agent stops on the close path of the product, also
  /// for an agent that has no harness (card ^6bxzhhx). Each test that
  /// composes the agent of the CLI calls this function.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the process.
  ///   - environment: The environment the composition reads.
  ///   - homeDirectory: The home folder of the composition.
  /// - Returns: The composition.
  /// - Throws: Whatever the composition throws.
  static func compose(
    workingDirectory: URL, environment: [String: String], homeDirectory: URL
  ) async throws -> ComposedAgent {
    let composed = try await AgentComposition.compose(
      workingDirectory: workingDirectory, environment: environment, homeDirectory: homeDirectory)
    HarnessRegistry.endAfterTheCurrentTest(composed.agent)
    return composed
  }

  /// Composes the agent over `environment` and runs `prompt` as one prompt
  /// in `workspace`.
  ///
  /// `environment` must select the stub model: the fixture asserts the
  /// composition took that path, so no weights load and no network is
  /// touched.
  ///
  /// - Parameters:
  ///   - environment: The environment the composition reads.
  ///   - workspace: The session working directory.
  ///   - prompt: The text of the one prompt.
  ///   - wire: The transport pair the prompt runs over. The in-process
  ///     pair by default.
  /// - Returns: The session the prompt ran in, and the text it streamed.
  /// - Throws: Whatever the composition, the handshake or the prompt
  ///   throws.
  static func run(
    environment: [String: String],
    workspace: URL,
    prompt: String,
    wire: HarnessWire = .makeInMemory()
  ) async throws -> Outcome {
    let composed = try await compose(
      workingDirectory: workspace, environment: environment,
      homeDirectory: makeResolvedDirectory(label: "ComposedPromptFixture-home"))
    #expect(composed.modelSource == .stub)
    let harness = await AgentClientHarness.makeRecording(agent: composed.agent, wire: wire)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let session = try await harness.connection.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: workspace.path)))
    let collector = try #require(harness.collector)
    _ = try await harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: session.sessionId, text: prompt))
    let updates = try await ScriptedPromptFixture.waitForIdle(collector)
    await harness.close()
    return Outcome(sessionId: session.sessionId, text: ScriptedPromptFixture.agentText(in: updates))
  }
}
