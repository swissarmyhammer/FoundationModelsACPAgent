import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The crash door of the `settings` and `models` endpoints (``GraphQLCrashDoor``): a document that
/// ends the process inside the GraphQL library gets the coded refusal of ``GraphQLDocumentDoor``,
/// on a direct call and on a subscription.
@Suite(.closesHarnesses) struct GraphQLCrashDoorTests {
  /// A document that defines a type. The engine would force-cast the definition and end the process.
  private static let typeDefinition = "type Extra { a: Int } { __typename }"

  /// The code of a document that is no executable document.
  private static let refusalCode = "GRAPHQL_VALIDATION_FAILED"

  /// A direct call of the `settings` endpoint with a type definition is refused.
  @Test func theSettingsEndpointRefusesATypeDefinition() async throws {
    let fixture = try SettingsGraphFixture(label: "door-settings")

    let reply = try GraphQLReply(
      try await fixture.graph.execute(
        query: Self.typeDefinition, variables: [:], operationName: nil, viewer: nil))

    #expect(reply.codes == [Self.refusalCode])
  }

  /// A direct call of the `models` endpoint with a type definition is refused.
  @Test func theModelsEndpointRefusesATypeDefinition() async throws {
    let fixture = try SettingsGraphFixture(label: "door-models")
    let graph = ModelsGraphTests.graph(fixture)

    let reply = try await ModelsGraphTests.run(graph, Self.typeDefinition)

    #expect(reply.codes == [Self.refusalCode])
  }

  /// A subscription of the `settings` endpoint with a type definition gives one refusal, then ends.
  @Test func theSettingsEndpointRefusesASubscriptionWithATypeDefinition() async throws {
    let fixture = try SettingsGraphFixture(label: "door-settings-subscription")

    let stream = try await fixture.graph.subscribe(
      query: Self.typeDefinition, variables: [:], operationName: nil, viewer: nil)
    var responses: [String] = []
    try await TestWait.guarding("the stream loop over response in stream") {
      for try await response in stream {
        responses.append(response)
      }
    }

    #expect(responses.count == 1)
    #expect(try GraphQLReply(responses[0]).codes == [Self.refusalCode])
  }
}
