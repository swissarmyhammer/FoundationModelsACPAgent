import FoundationModelsACP
import FoundationModelsACPAgent
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Testing

/// What releases the models of an agent: the end of its last session is not
/// enough, because the agent keeps its watches and stores for the next
/// session. `shutdown()` ends them, and when no reference to the agent stays,
/// the model pool evicts the models (``ProcessModelPool``).
///
/// The model is small and is in the cache of a development Mac, so this proof
/// runs where the large models of the live suites do not fit:
///
/// ```sh
/// swift test --package-path IntegrationTests --filter AgentShutdownReleasesModelsTests
/// ```
@Suite(.serialized, .closesHarnesses)
struct AgentShutdownReleasesModelsTests {
  /// The profile of the proof: a 0.6B model at 4 bits, with the default
  /// embedding and decision models of Router.
  private static let profileFile = """
    description: A tiny model for the release proof.
    standard:
      - repo: mlx-community/Qwen3-0.6B-4bit
    requires: "0.1.0"
    """

  private static let profileName = "tiny"

  private static let userConfigYAML = """
    profile: \(profileName)
    tools:
      codeContext: false
    """

  /// One prompt of a live agent, then the end of the run (``LiveAgent/end(_:)``):
  /// the pool holds no model within its limit.
  @Test
  func theModelsLeaveThePoolAfterTheEndOfTheRun() async throws {
    let before = await ProcessModelPool.residentModelsAfterRelease()
    try #require(
      before.isEmpty,
      "an earlier suite keeps models resident: \(ProcessModelPool.describe(before))")

    try await Self.runOnePrompt()

    let after = await ProcessModelPool.residentModelsAfterRelease()
    #expect(
      after.isEmpty,
      "the pool holds models after the end of the run: \(ProcessModelPool.describe(after))")
  }

  /// Runs one prompt of a live agent over the tiny profile, and ends the run.
  ///
  /// - Throws: Whatever the composition, the session or the prompt throws.
  private static func runOnePrompt() async throws {
    let harness = try await LiveAgent.makeHarness(
      label: "AgentShutdownReleasesModels", userConfigYAML: userConfigYAML,
      profileFiles: [profileName: profileFile])
    do {
      _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
      let collector = try #require(harness.collector)
      let workspace = makeResolvedDirectory(label: "AgentShutdownReleasesModels-workspace")
      let session = try await harness.connection.newSession(
        NewSessionRequest(cwd: AbsolutePath(rawValue: workspace.path)))
      _ = try await harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: session.sessionId, text: "Say hello."))
      _ = try await collector.wait(for: "the idle of the prompt") { updates in
        updates.contains { notification in
          if notification.sessionId == session.sessionId,
            case .stateUpdate(.idle) = notification.update
          { true } else { false }
        }
      }
      try await SessionDrain.drainAndClose(session.sessionId, in: harness)
    } catch {
      await LiveAgent.end(harness)
      throw error
    }
    await LiveAgent.end(harness)
  }
}
