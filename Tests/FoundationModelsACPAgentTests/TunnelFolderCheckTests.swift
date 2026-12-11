import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import Testing

@testable import FoundationModelsACPAgent

/// The folder check of each call on `sah` that names a session (EXTRAS-9 rule 4; card ^4gj3a0j).
/// The composer asks it for every group that the call selects or searches, with the server scope
/// too, and one time for the endpoint `sah` when the call selects no group. So a viewer that
/// cannot see the folder of the session gets `NOT_FOUND`, and reads no rule of that session. A
/// viewer that can see the folder gets no denial for any group.
///
/// The fixture has two connections on one agent: a `userDevice` one whose session has a deny rule
/// for each change, and an `external` one with a session in an other folder. The judge is the
/// flash slot of the stub profile, which plays a script: it says that each rule of a call applies,
/// so a change of the first session is denied, and the denial names the rule.
@Suite(.closesHarnesses) struct TunnelFolderCheckTests {
  /// The prefix of the folders of the fixture.
  private static let label = "TunnelFolderCheckTests"

  /// The name of the deny rule of the session of the `userDevice` connection.
  private static let ruleName = "no-change-of-a-setting"

  /// The rule: no hint, so each change is a candidate of the judge.
  private static let rule = """
    ---
    actions: [change]
    ---
    Never change a setting.

    """

  /// An update of a setting through the group `settings`, which has the server scope.
  private static let settingUpdate =
    #"mutation { settings { update(input: {id: "compaction.trigger", value: 0.8, level: USER}) { level } } }"#

  /// A document that selects no group.
  private static let typenameQuery = "{ __typename }"

  /// One agent with the two connections and their sessions.
  private struct Fixture {
    /// The `userDevice` connection, whose session has the rule.
    let device: ScriptedPromptFixture

    /// The `external` connection.
    let external: AgentClientHarness

    /// The session that ``external`` started.
    let externalSession: SessionId

    /// Closes the two connections.
    func close() async {
      await external.close()
      await device.close()
    }
  }

  /// Makes the fixture.
  ///
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the composition or the wire throws.
  private static func makeFixture() async throws -> Fixture {
    let cwd = makeResolvedDirectory(label: "\(label)-device-cwd")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try rule.write(
      to: rules.appendingPathComponent("\(ruleName).md"), atomically: true, encoding: .utf8)
    let judge = ScriptedRuleJudge.step(matches: true, testRules: 1)
    let device = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [judge, .endPass]), label: label,
      workingDirectory: cwd, ruleJudgeModel: nil)
    let external = await AgentClientHarness.makeRecording(
      agent: device.harness.agent,
      connectionInfo: .makeHTTP(bearerToken: TestBearerToken.other))
    _ = try await external.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let session = try await external.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "\(label)-external-cwd")))
    return Fixture(device: device, external: external, externalSession: session.sessionId)
  }

  /// The JSON text of a result, to look for the rule in it.
  ///
  /// - Parameter result: The result.
  /// - Returns: The text.
  /// - Throws: An error of the encoder.
  private static func text(of result: SAH.GraphQL.ExecutionResult) throws -> String {
    String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
  }

  /// A call of a server-scope group that names a session that the viewer cannot see gets
  /// `NOT_FOUND`, and the response does not name a rule of that session. The same call of the
  /// owner of the session meets the rule, so the rule applies to the call.
  @Test func aSettingsCallWithAHiddenSessionGetsNotFoundAndNoRuleId() async throws {
    let fixture = try await Self.makeFixture()

    let hidden = try await fixture.external.execute(
      sessionId: fixture.device.sessionId, query: Self.settingUpdate)
    let owner = try await fixture.device.harness.execute(
      sessionId: fixture.device.sessionId, query: Self.settingUpdate)
    await fixture.close()

    #expect(hidden.errorCodes == ["NOT_FOUND"])
    #expect(!(try Self.text(of: hidden)).contains(Self.ruleName))
    let ownerText = try Self.text(of: owner)
    #expect(ownerText.contains(Self.ruleName), "\(ownerText)")
  }

  /// A call that selects no group, with a session that the viewer cannot see, gets `NOT_FOUND`.
  @Test func aTypenameCallWithAHiddenSessionGetsNotFound() async throws {
    let fixture = try await Self.makeFixture()

    let result = try await fixture.external.execute(
      sessionId: fixture.device.sessionId, query: Self.typenameQuery)
    await fixture.close()

    #expect(result.errorCodes == ["NOT_FOUND"])
    #expect(result.data == nil)
  }

  /// A call that selects no group, with the session of the viewer, gets its answer.
  @Test func aTypenameCallWithAVisibleSessionIsAnswered() async throws {
    let fixture = try await Self.makeFixture()

    let result = try await fixture.external.execute(
      sessionId: fixture.externalSession, query: Self.typenameQuery)
    await fixture.close()

    #expect(result == SAH.GraphQL.ExecutionResult(data: .object(["__typename": .string("Query")])))
  }

  /// The folder check gives one answer for each name that the composer can ask: each group of
  /// the schema, and the endpoint `sah`. It denies nothing for the session of the viewer, and
  /// each one gives `NOT_FOUND` for a session that the viewer cannot see.
  @Test func theFolderCheckGivesTheSameAnswerForEveryGroupAndForTheEndpoint() async throws {
    let fixture = try await Self.makeFixture()
    let agent = fixture.device.harness.agent
    let viewer = try #require(
      agent.connections.viewer(of: fixture.external.routedConnection.id))
    let groups = await agent.startComposition.endpoint.wireGroups
    let names = groups.map(\.name) + [SAH.GraphQL.oneEndpointName]
    let check = AgentFolderCheck(agent: agent)

    var visible: [String] = []
    var hidden: [String] = []
    for name in names {
      let allowed = await check.checkFolder(
        group: name, session: fixture.externalSession.rawValue, viewer: viewer)
      let refused = await check.checkFolder(
        group: name, session: fixture.device.sessionId.rawValue, viewer: viewer)
      visible += allowed.map { ["\(name): \($0.code)"] } ?? []
      hidden += refused?.code == "NOT_FOUND" ? [] : [name]
    }
    await fixture.close()

    #expect(names.contains(SettingsGraph.endpointName))
    #expect(visible.isEmpty, "\(visible)")
    #expect(hidden.isEmpty, "\(hidden)")
  }
}
