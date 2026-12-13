import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The host of the reasoning effort of the `sessions` tool and endpoint (card ^cy1n4v1): a call
/// of `updateSession` (the same operation as `edit session`) with a `reasoningEffort` changes the
/// level of the session and tells its owner with one `config_option_update`; the field
/// `reasoningEffort` of a session shows the live level; a refused level changes nothing.
@Suite(.closesHarnesses) struct ReasoningEffortHostTests {
  /// The levels of the fake model. The default is `medium`.
  private static let levels = ReasoningEffortLevels(
    levels: ["low", "medium", "high"], defaultLevel: "medium", hasOff: false)

  /// The level that the tests set.
  private static let lowLevel = "low"

  /// A fixture over a model with three levels.
  ///
  /// - Parameter label: The directory label of the calling test.
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction or the handshake throws.
  private static func makeFixture(label: String) async throws -> ScriptedPromptFixture {
    var loader = StubModelLoader()
    loader.makeLLMContainer = { _ in
      ScriptedLLMContainer(
        script: [.textDelta("answer"), .endPass], reasoningEffortLevels: levels)
    }
    return try await ScriptedPromptFixture.make(
      loader: loader, configuration: ScriptedPromptFixture.distinctFlashConfiguration,
      label: label, resolvesRequests: true)
  }

  /// Runs one document on the `sessions` endpoint of the agent and gives its `data` object.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - fixture: The fixture.
  /// - Returns: The `data` object, and the whole reply for the failure text.
  /// - Throws: The error of the call or of the decode.
  private static func run(_ query: String, on fixture: ScriptedPromptFixture) async throws
    -> (data: [String: Any]?, reply: String)
  {
    let reply = try await SessionsGraph.endpoint(of: fixture.harness.agent.sessionDirectory)
      .execute(query: query, variables: [:], operationName: nil, viewer: nil)
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
    return (object["data"] as? [String: Any], reply)
  }

  /// The mutation that gives a level to the session of `fixture`.
  private static func setDocument(_ level: String, on fixture: ScriptedPromptFixture) -> String {
    "mutation { updateSession(input: {id: \"\(fixture.sessionId.rawValue)\", "
      + "reasoningEffort: \"\(level)\"}) { id reasoningEffort } }"
  }

  /// The query of the level of the session of `fixture`.
  private static func readDocument(on fixture: ScriptedPromptFixture) -> String {
    "query { session(id: \"\(fixture.sessionId.rawValue)\") { reasoningEffort } }"
  }

  /// The level of the Router session of `fixture`.
  private static func routerLevel(of fixture: ScriptedPromptFixture) async throws -> String? {
    let agent = fixture.harness.agent
    let session = try #require(await agent.sessions[fixture.sessionId]?.session)
    return try await agent.sessionDirectory.reasoningEffort(of: session.id)
  }

  /// A set changes the level of the Router session, answers the stored level, and sends the owner
  /// of the session one `config_option_update` with the new level.
  @Test func aSetChangesTheLevelAndTellsTheOwner() async throws {
    let fixture = try await Self.makeFixture(label: "EffortHost-set")

    let reply = try await Self.run(Self.setDocument(Self.lowLevel, on: fixture), on: fixture)
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "one config_option_update"
    ) { $0.contains { $0.update.kind == .configOptionUpdate } }
    let level = try await Self.routerLevel(of: fixture)
    await fixture.close()

    let session = try #require(reply.data?["updateSession"] as? [String: Any], "\(reply.reply)")
    #expect(session["reasoningEffort"] as? String == Self.lowLevel)
    #expect(level == Self.lowLevel)
    let pushed = updates.compactMap { notification -> [SessionConfigOption]? in
      guard case .configOptionUpdate(let payload) = notification.update else { return nil }
      return payload.configOptions
    }
    let select = try ConfigOptionSelect.select(
      in: try #require(pushed.first), configId: ConfigOptions.effortOptionId)
    #expect(select.currentValue.rawValue == Self.lowLevel)
  }

  /// The field `reasoningEffort` of a session shows the live level: the default level before a
  /// set, and the new level after it.
  @Test func theSessionShowsTheLiveLevel() async throws {
    let fixture = try await Self.makeFixture(label: "EffortHost-show")

    let before = try await Self.run(Self.readDocument(on: fixture), on: fixture)
    _ = try await Self.run(Self.setDocument(Self.lowLevel, on: fixture), on: fixture)
    let after = try await Self.run(Self.readDocument(on: fixture), on: fixture)
    await fixture.close()

    let beforeLevel = (before.data?["session"] as? [String: Any])?["reasoningEffort"] as? String
    let afterLevel = (after.data?["session"] as? [String: Any])?["reasoningEffort"] as? String
    #expect(beforeLevel == Self.levels.defaultLevel, "\(before.reply)")
    #expect(afterLevel == Self.lowLevel, "\(after.reply)")
  }

  /// A level that the model does not have is refused with `REASONING_EFFORT_FAILED`; the level
  /// stays and the owner gets no update.
  @Test func aRefusedLevelChangesNothing() async throws {
    let fixture = try await Self.makeFixture(label: "EffortHost-refused")

    let reply = try await Self.run(Self.setDocument("xhigh", on: fixture), on: fixture)
    let shown = try await Self.run(Self.readDocument(on: fixture), on: fixture)
    let level = try await Self.routerLevel(of: fixture)
    let pushed = await fixture.collector.updates(ofKind: .configOptionUpdate).count
    await fixture.close()

    #expect(reply.reply.contains("REASONING_EFFORT_FAILED"), "\(reply.reply)")
    let shownLevel = (shown.data?["session"] as? [String: Any])?["reasoningEffort"] as? String
    #expect(shownLevel == Self.levels.defaultLevel)
    #expect(level != "xhigh")
    #expect(pushed == 0)
  }

  /// The host reads and sets by the id of the session, the call that the tool and the endpoint
  /// make.
  @Test func theHostReadsAndSetsThroughTheSeam() async throws {
    let fixture = try await Self.makeFixture(label: "EffortHost-seam")
    let host = AgentReasoningEffortHost(agent: fixture.harness.agent)
    let id = try #require(ULID(ulidString: fixture.sessionId.rawValue))

    let stored = try await host.setReasoningEffort(Self.lowLevel, of: id)
    let read = try await host.reasoningEffort(of: id)
    await fixture.close()

    #expect(stored == Self.lowLevel)
    #expect(read == Self.lowLevel)
  }
}
