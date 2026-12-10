import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The notice of the first record of the addresses of the secrets (card
/// ^m9df7c5): the first new session of a home with no record file shows the
/// person each entry and its recorded address in one notice.
@Suite(.closesHarnesses) struct SecretAddressNoticeTests {
  /// The free item of the web API key of the user.
  private static let item = "tavily-api-key"

  /// The `config.yaml` of the user level: one web API key with a reference.
  private static let userYAML = "tools:\n  web:\n    apiKeys:\n      tavily: keychain:\(item)\n"

  /// The first new session keeps the notice with the line of the web key in
  /// its history. The agent keeps it before the response of `session/new`,
  /// so the read after the response has no wait.
  @Test func theFirstSessionShowsTheRecordedAddresses() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [], label: "SecretAddressNoticeTests-first", userConfigYAML: Self.userYAML,
      secretStore: InMemorySecretStore([Self.item: "tvly-value-1d"]))

    let updates = await fixture.harness.agent.sessions[fixture.sessionId]?.history
      .replayedTranscriptUpdates ?? []
    await fixture.close()

    #expect(
      updates.compactMap { update -> String? in
        switch update {
        case .notice(let notice): notice.description
        default: nil
        }
      } == ["tavily \u{2192} tavily"])
  }

  /// A new session of an external client gets no notice: the list stays
  /// for the next session of a device of the user.
  @Test func anExternalSessionGetsNoNotice() async throws {
    let userDirectory = makeResolvedDirectory(label: "SecretAddressNoticeTests-external-user")
    try ConfigFileFixture.write(Self.userYAML, in: userDirectory)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "SecretAddressNoticeTests-external-cache"),
      userDirectory: userDirectory,
      secretStore: InMemorySecretStore([Self.item: "tvly-value-1d"]),
      userDeviceTokens: Set([TestBearerToken.userDevice]))
    let harness = await AgentClientHarness.makeRecording(
      agent: agent, connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let cwd = makeResolvedDirectory(label: "SecretAddressNoticeTests-external-repo")

    _ = try await harness.connection.newSession(NewSessionRequest(cwd: AbsolutePath(rawValue: cwd.path)))
    await harness.close()

    #expect(!agent.settingsStore.secretAddressBook.takePendingNotice().isEmpty)
  }
}
