import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The id of the row of a connection comes from its transport.
@Suite(.closesHarnesses) struct ConnectionRowIdTests {
  /// The id of the row of a connection whose transport gives an
  /// `Acp-Connection-Id` is that id.
  @Test
  func theRowIdIsTheConnectionIdOfTheTransport() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let info = ACPConnectionInfo.makeHTTP(bearerToken: TestBearerToken.client)

    let harness = await AgentClientHarness.makeRecording(agent: agent, connectionInfo: info)

    #expect(harness.routedConnection.id.rawValue == info.id.rawValue)
  }
}
