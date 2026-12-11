import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The `settings` and the `models` endpoints give `GraphQLGate` their built schema
/// (`GraphQLEndpoint.executableSchema`), as the composed endpoint and the tunnel build the gate
/// from the endpoint. The SDL cannot express each default of a schema that is built in Swift, so
/// a gate that is built from the SDL alone refuses a mutation that leaves out such an argument,
/// although the engine runs it.
@Suite(.closesHarnesses) struct GateExecutableSchemaTests {
  /// The gate of the `settings` endpoint lets through a change of a setting with no value.
  @Test func theGateReadsAnUpdateOfASettingWithNoValue() async throws {
    let fixture = try SettingsGraphFixture(label: "GateExecutableSchemaTests-settings")

    let denial = await Self.denial(
      of: #"mutation { updateSetting(input: {id: "tools.codeContext.enabled"}) { keyPath } }"#,
      on: fixture.graph)

    #expect(denial == nil, "\(String(describing: denial))")
  }

  /// The gate of the `models` endpoint lets through an add and a change of a profile that name
  /// only the profile.
  @Test(arguments: ["addProfile", "updateProfile"])
  func theGateReadsAProfileChangeWithFewArguments(field: String) async throws {
    let fixture = try SettingsGraphFixture(label: "GateExecutableSchemaTests-models")

    let denial = await Self.denial(
      of: #"mutation { \#(field)(input: {id: "custom"}) { id } }"#,
      on: ModelsGraphTests.graph(fixture))

    #expect(denial == nil, "\(String(describing: denial))")
  }

  /// The schema-only groups, from which the agent composes the start schema of `sah`, give the
  /// built schema on the endpoint of NO session, which is the endpoint that a composer asks.
  @Test func theSchemaOnlySettingsEndpointGivesTheBuiltSchema() async throws {
    let endpoint = try SettingsGraph.schemaOnlyGroup().endpoint(nil)

    let denial = await Self.denial(
      of: #"mutation { updateSetting(input: {id: "tools.codeContext.enabled"}) { keyPath } }"#,
      on: endpoint)

    #expect(denial == nil, "\(String(describing: denial))")
  }

  /// The endpoint of no session of the `models` group gives the built schema too.
  @Test(arguments: ["addProfile", "updateProfile"])
  func theSchemaOnlyModelsEndpointGivesTheBuiltSchema(field: String) async throws {
    let endpoint = try ModelsGraph.schemaOnlyGroup().endpoint(nil)

    let denial = await Self.denial(
      of: #"mutation { \#(field)(input: {id: "custom"}) { id } }"#, on: endpoint)

    #expect(denial == nil, "\(String(describing: denial))")
  }

  /// The composed endpoint `sah` runs an add and a change of a profile that give only some of its
  /// keys (card ^yw97563). The composer builds the gate of the group `profiles` from the built
  /// schema of its endpoint of no session, so the keys that the document leaves out are no
  /// refusal of the gate.
  @Test func theComposedEndpointRunsAProfileAddAndChangeWithPartialValues() async throws {
    let composed = try await composeStubAgent(
      name: AgentClientHarness.dotfolderName, label: "GateExecutableSchemaTests-sah-profile",
      secretStore: InMemorySecretStore())
    let session = try await DeviceSessionFixture.open(
      on: composed.agent,
      workingDirectory: makeResolvedDirectory(label: "GateExecutableSchemaTests-sah-profile-cwd"))
    let added = try await session.harness.execute(
      sessionId: session.sessionId,
      query: #"mutation { profiles { add(input: {id: "partial", standard: ["owner/name"]}) { id } } }"#)
    let changed = try await session.harness.execute(
      sessionId: session.sessionId,
      query: #"mutation { profiles { update(input: {id: "partial", context: 8192}) { id } } }"#)
    await session.harness.close()

    #expect(added.errorCodes.isEmpty, "\(added)")
    #expect(changed.errorCodes.isEmpty, "\(changed)")
  }

  /// The denial of the gate for one document of a person, with the gate built from the
  /// endpoint and with no rule check.
  ///
  /// - Parameters:
  ///   - document: The GraphQL document.
  ///   - endpoint: The endpoint of the document.
  /// - Returns: The denial, or `nil` when the gate lets the document through.
  private static func denial(of document: String, on endpoint: any GraphQLEndpoint) async
    -> GraphQLFieldDenial?
  {
    await GraphQLGate.check(
      query: document, variables: [:], operationName: nil, endpoint: endpoint,
      schema: GraphQLGateSchema(endpoint: endpoint), viewer: PersonViewer.device, checks: [],
      isChildRun: false, refusesUnknownCaller: true, nameHints: endpoint.nameHints)
  }
}
