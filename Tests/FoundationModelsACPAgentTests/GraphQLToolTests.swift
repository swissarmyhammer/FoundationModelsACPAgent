import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The model tool `graphql` of Multitool in each session (card ^z8700f2): it
/// runs one document on the groups of the registry of the session, with the
/// session of the tool call and with no viewer.
///
/// Each test mounts the test package `remotes` (``RemotesTestGroup``) in the
/// registry of the session, because no package of the agent gives a group to
/// the registry yet. No model loads.
@Suite(.closesHarnesses) struct GraphQLToolTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "GraphQLToolTests"

  /// The query of the session of the endpoint resolver.
  private static let sessionQuery = "{ remotes { session } }"

  /// The prompt that makes the model read the session.
  private static let sessionPrompt = "Read the session with the graphql tool."

  /// Makes a session with the `remotes` package in its registry.
  ///
  /// - Parameters:
  ///   - script: The script of the model.
  ///   - probe: The probe of the package.
  ///   - name: The name of the test, for the folders.
  ///   - workingDirectory: The working directory, or `nil` for a new one.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent or the session throws.
  private static func fixture(
    script: [ScriptedPassStep], probe: RemotesProbe, name: String, workingDirectory: URL? = nil
  ) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(
      script: script, label: "\(label)-\(name)", workingDirectory: workingDirectory,
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)])
  }

  /// A model call of a query of one group runs with the session of the tool
  /// call: the endpoint resolver of the group gets the id of the session.
  @Test func aQueryOfAGroupRunsWithTheSessionOfTheCall() async throws {
    let probe = RemotesProbe()
    let fixture = try await Self.fixture(
      script: [
        .onPrompt(
          containing: Self.sessionPrompt,
          play: [try GraphQLCall.step(Self.sessionQuery), .endPass]),
        .endPass,
      ],
      probe: probe, name: "session")

    _ = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.sessionPrompt)
    await fixture.close()

    #expect(probe.current.sessions.last == fixture.sessionId.rawValue)
  }
}
