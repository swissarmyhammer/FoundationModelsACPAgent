import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsExtras
import FoundationModelsHooks
import Testing

@testable import FoundationModelsACPAgent

/// The `elicitations` group of the Router session directory, mounted in the one endpoint `sah`
/// (card ^vh8mfsh). Router supplies the group. The agent only mounts it, for the app (the tunnel)
/// and for the model (the registry of each session), and it adds no check of the caller: a
/// coordinator agent may answer a question as well as the user.
@Suite(.closesHarnesses) struct ElicitationsGroupMountTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ElicitationsGroupMountTests"

  /// The name of the group.
  private static let groupName = "elicitations"

  /// The marker of the prompt whose pass asks the question.
  private static let askMarker = "Ask the colour"

  /// The marker of the prompt whose pass answers the question.
  private static let answerMarker = "Answer the question of the other session"

  /// The text that the asking pass plays after the answer.
  private static let afterText = "TEXT-AFTER-THE-QUESTION"

  /// A valid id that no question has.
  private static let unknownId = "01ARZ3NDEKTSV4RRFFQ69G5FAV"

  /// The code of the error of an answer to an id that no item has.
  private static let notFoundCode = "NOT_FOUND"

  /// The query of the first page of the list.
  private static let listQuery = "{ elicitations { list(first: 1) { items { id } } } }"

  /// The viewer of the calls of the tests.
  private static let viewer = GraphQLViewer(clientId: "ElicitationsGroupMountTests-coordinator")

  /// The steps of a pass that asks one question, and of a pass that answers it with the file of
  /// the arguments of a `graphql` call.
  private static func script(answerArguments: URL) -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: askMarker,
        play: [.elicit(message: "Which colour do you want?"), .textDelta(afterText), .endPass]),
      .onPrompt(
        containing: answerMarker,
        play: [
          .toolCallFromFile(name: ToolCatalog.graphQLToolName, path: answerArguments.path), .endPass,
        ]),
      .endPass,
    ]
  }

  /// A fixture with a script that plays no tool call.
  private static func quietFixture(name: String) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(script: [.endPass], label: "\(label)-\(name)")
  }

  /// Runs one document on the start schema of `sah`, with no session.
  private static func run(_ query: String, on fixture: ScriptedPromptFixture) async throws -> String {
    try await fixture.harness.agent.executeOnStartComposition(
      TunnelCall(query: query, variables: [:], operationName: nil, sessionId: nil), viewer: viewer)
  }

  /// The code in `extensions.code` of the first error of a response, or `nil` for none.
  private static func firstErrorCode(of response: String) throws -> String? {
    let object = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
    let errors = object?["errors"] as? [[String: Any]]
    return (errors?.first?["extensions"] as? [String: Any])?["code"] as? String
  }

  /// The id of the one open item of the list, read through the start schema.
  private static func openItemId(on fixture: ScriptedPromptFixture) async throws -> String {
    let response = try await run(
      #"{ elicitations { list(filter: "is:open", first: 1) { items { id } } } }"#, on: fixture)
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
    let items =
      (((object["data"] as? [String: Any])?[groupName] as? [String: Any])?["list"]
        as? [String: Any])?["items"] as? [[String: Any]]
    return try #require(items?.first?["id"] as? String, "\(response)")
  }

  /// The arguments of a `graphql` call with `query`, as JSON text.
  private static func graphQLArguments(query: String) throws -> String {
    String(decoding: try JSONEncoder().encode(["query": query]), as: UTF8.self)
  }

  // MARK: - The start schema

  /// The start schema answers the list of the group, with no session and no item.
  @Test func theStartSchemaAnswersTheListOfTheGroup() async throws {
    let fixture = try await Self.quietFixture(name: "list")

    let response = try await Self.run(Self.listQuery, on: fixture)
    await fixture.close()

    #expect(try Self.firstErrorCode(of: response) == nil, "\(response)")
    #expect(response.contains("items"), "\(response)")
  }

  /// An answer to an id that no item has gives the error of the group, and no refusal of the
  /// caller.
  @Test func anAnswerToAnUnknownIdGivesTheNotFoundOfTheGroup() async throws {
    let fixture = try await Self.quietFixture(name: "unknown-id")
    let mutation = """
      mutation { elicitations { answer(input: {id: "\(Self.unknownId)", action: DECLINE}) { id } } }
      """

    let response = try await Self.run(mutation, on: fixture)
    await fixture.close()

    #expect(try Self.firstErrorCode(of: response) == Self.notFoundCode, "\(response)")
  }

  // MARK: - The registry of a session

  /// The registry of a session has the group, so the groups that a call of the model can select
  /// (the groups of its session) include `elicitations`.
  @Test func theRegistryOfASessionHasTheGroup() async throws {
    let fixture = try await Self.quietFixture(name: "registry")

    let surface = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.surface)
    let names = surface.registryGraphQLGroups.map(\.name)
    await fixture.close()

    #expect(names.contains(Self.groupName), "\(names)")
  }

  /// The group of the registry and the group of the agent give one endpoint, so the app and the
  /// model share one change log and one cursor.
  @Test func theRegistryAndTheAgentShareOneEndpoint() async throws {
    let fixture = try await Self.quietFixture(name: "one-endpoint")

    let surface = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.surface)
    let registryGroup = surface.registryGraphQLGroups.first { $0.name == Self.groupName }
    let agentGroup = try fixture.harness.agent.agentGraphQLGroups.first { $0.name == Self.groupName }
    await fixture.close()

    #expect(
      try #require(registryGroup).endpoint(nil) as AnyObject
        === (try #require(agentGroup)).endpoint(nil) as AnyObject)
  }

  // MARK: - The answer of a model

  /// The number of idle updates of `session` in `updates`.
  private static func idleCount(of session: SessionId, in updates: [UpdateSessionNotification]) -> Int {
    updates.count { notification in
      guard notification.sessionId == session, case .stateUpdate(.idle) = notification.update else {
        return false
      }
      return true
    }
  }

  /// A model answers the pending question of another session through the `graphql` tool. The
  /// answer is an ordinary mutation: the call is not refused by a caller check or a person
  /// check, the item of the other session ends, and the rule hook sees the call one time, at
  /// `PreToolUse`.
  @Test func aModelAnswersThePendingQuestionOfAnotherSession() async throws {
    let recorder = RecordingHookVisitor()
    let arguments = makeResolvedDirectory(label: "\(Self.label)-answer-arguments")
      .appendingPathComponent("arguments.json", isDirectory: false)
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: Self.script(answerArguments: arguments)),
      label: "\(Self.label)-answer", hookVisitors: [recorder], resolvesRequests: true)
    let otherSession = try await fixture.harness.client.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: fixture.cwd.path)))
    let otherId = await MainActor.run { otherSession.sessionId }
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.askMarker))
    _ = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
    let itemId = try await Self.openItemId(on: fixture)
    try Self.graphQLArguments(
      query: """
        mutation { elicitations { answer(input: {id: "\(itemId)", action: DECLINE}) { id state } } }
        """
    ).write(to: arguments, atomically: true, encoding: .utf8)
    let idlesBefore = Self.idleCount(of: otherId, in: await fixture.collector.updates)

    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: otherId, text: Self.answerMarker))
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the idle of the answering session"
    ) { Self.idleCount(of: otherId, in: $0) > idlesBefore }
    let shown = try await Self.run(
      #"{ elicitations { show(id: "\#(itemId)") { state } } }"#, on: fixture)
    let answerText = SkillsLibraryTests.toolCallText(
      in: updates.filter { $0.sessionId == otherId })
    await fixture.harness.agent.hooks.dispatcher.drain()
    let calls = recorder.events.value.filter {
      $0.kind == .preToolUse && $0.session.sessionID == otherId.rawValue
    }
    await fixture.close()

    #expect(answerText.contains("DECLINED"), "\(answerText)")
    #expect(shown.contains("DECLINED"), "\(shown)")
    #expect(calls.count == 1, "\(calls.count)")
  }
}
