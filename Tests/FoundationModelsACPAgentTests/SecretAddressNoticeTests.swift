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

  /// The notices of a session in a list of updates.
  ///
  /// - Parameters:
  ///   - updates: The updates on the wire.
  ///   - session: The session.
  /// - Returns: The notices of the session.
  private static func notices(in updates: [UpdateSessionNotification], of session: SessionId)
    -> [Notice]
  {
    updates.filter { $0.sessionId == session }.compactMap { notification in
      guard case .notice(let notice) = notification.update else {
        return nil
      }
      return notice
    }
  }

  /// The first new session shows the notice with the line of the web key.
  @Test func theFirstSessionShowsTheRecordedAddresses() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: [], label: "SecretAddressNoticeTests-first", userConfigYAML: Self.userYAML,
      secretStore: InMemorySecretStore([Self.item: "tvly-value-1d"]))
    let session = fixture.sessionId

    let updates = try await fixture.collector.wait(for: "the notice of the first record") {
      updates in !Self.notices(in: updates, of: session).isEmpty
    }
    await fixture.close()

    #expect(
      Self.notices(in: updates, of: session).map(\.description)
        == ["tavily \u{2192} tavily"])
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
