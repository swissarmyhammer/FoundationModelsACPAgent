import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import Logging
import MCPTestServer
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsExtras
@testable import FoundationModelsRouter

/// The elicitation relay: the wire mapping, the capability
/// gate, and the round trip from `ToolContext.elicit` to the client and
/// back through `RoutedSession.respond`.
@Suite(.closesHarnesses) struct ElicitationRelayTests {
  // MARK: - Constants

  /// The message of the mapped test requests.
  private static let requestMessage = "What is the answer?"

  /// The one form field of the mapped test requests.
  private static let answerField = "answer"

  /// The link of the mapped URL-mode test requests.
  private static let requestLink = "https://example.com/sign-in"

  /// The tool call id the mapped test requests are scoped to.
  private static let scopedToolCallId = "scoped-call-1"

  /// A well-formed session id for the mapping tests.
  private static let mappedSessionId = SessionId(rawValue: syntheticSessionIdValue)

  /// The tool of the run that posts the requests of the mapping tests.
  private static let askingTool = "runCode"

  // MARK: - Mapping builders

  // MARK: - The request mapping

  /// A form-mode request maps to a form-mode create: the message, the
  /// schema fields, and the session scope with the run's tool call id.
  @Test func aFormRequestMapsToAFormModeCreateScopedToTheSessionAndToolCall() throws {
    let request = OpenQuestion.makeFormRequest(
      message: Self.requestMessage, field: Self.answerField)

    let wire = try #require(
      ElicitationRelay.wireRequest(
        for: request, sessionId: Self.mappedSessionId, toolCallId: Self.scopedToolCallId,
        tool: Self.askingTool))

    #expect(wire.message == Self.requestMessage)
    if case .form(let form) = wire.mode {
      #expect(form.requestedSchema.required == [Self.answerField])
      if case .object(let properties) = form.requestedSchema.properties {
        #expect(properties.keys.contains(Self.answerField))
      } else {
        Issue.record("expected an object of properties, got \(form.requestedSchema.properties)")
      }
      if case .session(let scope) = form.scope {
        #expect(scope.sessionId == Self.mappedSessionId)
        #expect(scope.toolCallId == ToolCallId(rawValue: Self.scopedToolCallId))
      } else {
        Issue.record("expected a session scope, got \(form.scope)")
      }
    } else {
      Issue.record("expected a form mode, got \(wire.mode)")
    }
  }

  /// A URL-mode request maps to a URL-mode create that carries the
  /// request's own elicitation id and the link.
  @Test func aURLRequestMapsToAURLModeCreateCarryingTheElicitationId() throws {
    let elicitationId = ULID()
    let request = try OpenQuestion.makeURLRequest(
      elicitationId: elicitationId, message: Self.requestMessage, link: Self.requestLink)

    let wire = try #require(
      ElicitationRelay.wireRequest(
        for: request, sessionId: Self.mappedSessionId, toolCallId: Self.scopedToolCallId,
        tool: Self.askingTool))

    #expect(wire.message == Self.requestMessage)
    if case .url(let urlMode) = wire.mode {
      #expect(urlMode.elicitationId == ElicitationId(rawValue: elicitationId.ulidString))
      #expect(urlMode.url == Self.requestLink)
      if case .session(let scope) = urlMode.scope {
        #expect(scope.sessionId == Self.mappedSessionId)
        #expect(scope.toolCallId == ToolCallId(rawValue: Self.scopedToolCallId))
      } else {
        Issue.record("expected a session scope, got \(urlMode.scope)")
      }
    } else {
      Issue.record("expected a url mode, got \(wire.mode)")
    }
  }

  // MARK: - The answer decoding

  /// The three wire actions decode to the three Extras actions, and a
  /// form-mode accept keeps its content.
  @Test func theClientAnswerDecodesAcceptDeclineAndCancel() {
    let accept = ElicitationRelay.answer(
      from: .object([
        "action": .string("accept"),
        "content": .object([Self.answerField: .string("blue")]),
      ]),
      mode: .form)
    #expect(accept == .accept(content: [Self.answerField: .string("blue")]))

    let decline = ElicitationRelay.answer(
      from: .object(["action": .string("decline")]), mode: .form)
    #expect(decline == .decline)

    let cancel = ElicitationRelay.answer(from: .object(["action": .string("cancel")]), mode: .form)
    #expect(cancel == .cancel)
  }

  /// An accept with no content decodes to an accept with `nil` content.
  @Test func anAcceptWithoutContentDecodesToAnEmptyAccept() {
    let accept = ElicitationRelay.answer(from: .object(["action": .string("accept")]), mode: .form)
    #expect(accept == .accept(content: nil))
  }

  /// A URL-mode accept never carries content back over ACP: the flow
  /// returns its data out of band. This is a security duty of the agent:
  /// URL-mode credentials must not come back over ACP.
  @Test func aURLModeAcceptNeverCarriesContentBack() {
    let accept = ElicitationRelay.answer(
      from: .object([
        "action": .string("accept"),
        "content": .object([Self.answerField: .string("secret")]),
      ]),
      mode: .url)
    #expect(accept == .accept(content: nil))
  }

  /// An answer this relay cannot read delivers `cancel`, never a guess:
  /// a missing answer, an unknown action, and undecodable content. Each
  /// such cancel carries the reason of the relay (rule R4): a failed
  /// request, or an answer that is not valid.
  @Test func anUnreadableAnswerBecomesCancelWithAReason() {
    let requestFailed = ElicitationResponse.cancel(reason: "the elicitation/create request failed")
    let notValid = ElicitationResponse.cancel(reason: "the answer of the client is not valid")

    #expect(ElicitationRelay.answer(from: nil, mode: .form) == requestFailed)
    #expect(
      ElicitationRelay.answer(from: .object(["action": .string("later")]), mode: .form)
        == notValid)
    #expect(
      ElicitationRelay.answer(
        from: .object([
          "action": .string("accept"),
          "content": .object([Self.answerField: .object([:])]),
        ]),
        mode: .form) == notValid)
  }

  /// The `_meta.reason` of a client decline or cancel goes to Router in
  /// the reason of the response (rule R4). An accept carries no reason,
  /// and a reason that is not a string is ignored.
  @Test func theReasonOfAClientDeclineOrCancelGoesToRouter() {
    let meta = FoundationModelsACP.JSONValue.object([
      CancelRequestNotification.reasonMetaKey: .string("not now")
    ])

    #expect(
      ElicitationRelay.answer(
        from: .object(["action": .string("decline"), "_meta": meta]), mode: .form)
        == .decline(reason: "not now"))
    #expect(
      ElicitationRelay.answer(
        from: .object(["action": .string("cancel"), "_meta": meta]), mode: .url)
        == .cancel(reason: "not now"))
    #expect(
      ElicitationRelay.answer(
        from: .object(["action": .string("accept"), "_meta": meta]), mode: .form)
        == .accept(content: nil))
    #expect(
      ElicitationRelay.answer(
        from: .object([
          "action": .string("decline"),
          "_meta": .object([CancelRequestNotification.reasonMetaKey: .number(1)]),
        ]),
        mode: .form) == .decline)
  }

  // MARK: - The harness wiring

  /// The name the eliciting MCP test server mounts under.
  private static let serverName = ScriptedPromptFixture.loopbackServerName

  /// The prompt text of every scripted elicitation case.
  private static let promptText = "Run the eliciting tool pass"

  /// The form value the accepting tests send.
  private static let acceptedAnswer = "blue"

  /// The text the eliciting loopback tools reflect for an accept.
  private static let acceptedResultText = "elicitation accept"

  /// The text the eliciting loopback tools reflect for a decline.
  private static let declinedResultText = "elicitation decline"

  /// The text the eliciting loopback tools reflect for a cancel.
  private static let cancelledResultText = "elicitation cancel"

  /// The snippet that runs the form-mode eliciting loopback tool.
  private static let formSnippet = ScriptedPromptFixture.loopbackFormSnippet

  /// The snippet that runs the URL-mode eliciting loopback tool.
  private static let urlSnippet =
    "return await tools.\(serverName).\(ScriptedServer.elicitURLToolName)({});"

  /// Client capabilities that advertise form-mode elicitation only.
  private static let formOnlyCapabilities = ClientCapabilities(
    elicitation: ElicitationCapabilities(form: ElicitationFormCapabilities()))

  /// The state markers of the collected sequence, in arrival order. A marker that repeats stays one marker: a call that answers pending makes the run continue with the result mail.
  ///
  /// - Parameter updates: The collected notifications.
  /// - Returns: The markers of the running, requires-action, and idle
  ///   state updates.
  private static func stateMarkers(in updates: [UpdateSessionNotification]) -> [String] {
    var markers: [String] = []
    for marker in stateNames(of: updates.map(\.update)) where marker != markers.last {
      markers.append(marker)
    }
    return markers
  }

  /// Waits until the prompt is idle and the updates carry `text`, the result of the call.
  ///
  /// A snippet that opens a question answers with the pending envelope at once, so the
  /// first `idle` can come before the result of the call. The result comes later as mail. The
  /// wait ends when the sequence has both.
  ///
  /// - Parameters:
  ///   - collector: The collector to watch.
  ///   - text: The text of the result of the call.
  /// - Returns: The collected sequence.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  private static func waitForIdle(
    _ collector: UpdateCollector, afterTheResult text: String
  ) async throws -> [UpdateSessionNotification] {
    try await ScriptedPromptFixture.waitForUpdates(
      of: collector, toReach: "an idle update and the result \"\(text)\""
    ) { updates in
      // Two idle updates end the wait too: the call settled (first) and the turn of the result
      // mail ended (second). A result that is not in the updates then fails the caller's check
      // of the text at once, and the wait does not go on for ever.
      let idles = ScriptedPromptFixture.idleCount(in: updates)
      return idles >= 2 || (idles >= 1 && ((try? encodedWireText(of: updates))?.contains(text) == true))
    }
  }

  /// Wires a fixture whose session mounts the loopback `mcp-test-server`
  /// and whose scripted model runs `code` in one tool pass.
  ///
  /// - Parameters:
  ///   - code: The snippet the pass runs.
  ///   - capabilities: The client capabilities `initialize` announces.
  ///   - label: The directory label of the calling test.
  ///   - hasToolLayers: Whether the tools have the layers of the live loader. A test of
  ///     `session/cancel` needs them.
  /// - Returns: The fixture.
  /// - Throws: Whatever the wiring throws.
  private static func makeLoopbackFixture(
    code: String,
    capabilities: ClientCapabilities = ACPClient.advertisedCapabilities,
    label: String,
    hasToolLayers: Bool = false
  ) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.makeLoopback(
      code: code, capabilities: capabilities, label: label, onPromptContaining: promptText,
      hasToolLayers: hasToolLayers)
  }

  /// Prompts the fixture's one session with the shared prompt text.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Throws: Whatever the prompt request throws.
  private static func prompt(_ fixture: ScriptedPromptFixture) async throws {
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: promptText))
  }

  // MARK: - The form round trip

  /// A tool that elicits in form mode produces one `elicitation/create`
  /// at the client, and the tool receives the accepted content. While the
  /// question waits for the user, the session reports `requires_action`.
  /// The answer ends the wait, and the session reports `running` again.
  @Test
  func aFormElicitationRoundTripsTheAcceptedContentToTheTool() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.formSnippet, label: "ElicitationRelayTests-form-accept")
    try await Self.prompt(fixture)

    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
    #expect(pending.request.message == ScriptedServer.elicitEchoMessage)
    if case .form(let form) = pending.request.mode {
      #expect(form.requestedSchema.required == [ScriptedServer.elicitEchoAnswerField])
      if case .session(let scope) = form.scope {
        #expect(scope.sessionId == fixture.sessionId)
        #expect(scope.toolCallId != nil)
      } else {
        Issue.record("expected a session scope, got \(form.scope)")
      }
    } else {
      Issue.record("expected a form mode, got \(pending.request.mode)")
    }
    let atPending = try await fixture.collector.wait(for: "the requires_action update") { updates in
      updates.contains { isRequiresActionState($0.update) }
    }
    #expect(Self.stateMarkers(in: atPending) == ["running", "requires_action"])

    await MainActor.run {
      fixture.session.acceptElicitation(
        pending.id,
        content: .object([
          ScriptedServer.elicitEchoAnswerField: .string(Self.acceptedAnswer)
        ]))
    }
    let updates = try await Self.waitForIdle(fixture.collector, afterTheResult: Self.acceptedResultText)
    let creates = await Self.recordedCreates(of: fixture)
    await fixture.close()

    #expect(creates.count == 1)
    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .endTurn)
    // The result of the call comes as mail and starts one more turn, so a `running` can follow
    // the first `idle`.
    #expect(
      Self.stateMarkers(in: updates).prefix(4) == ["running", "requires_action", "running", "idle"])
    let wireText = try encodedWireText(of: updates)
    #expect(wireText.contains(Self.acceptedAnswer))
    #expect(wireText.contains(Self.acceptedResultText))
  }

  /// A question that opens in a call of a snippet ends the settle wait of the snippet at once:
  /// the snippet answers with the pending envelope while the question is still open. No timer
  /// ends the wait; the question does. `tools.settleSeconds` stays the fallback of a call that
  /// gives no signal. No clock-free test of the fallback exists, because its only observable
  /// effect is the elapse of the period.
  @Test
  func aQuestionOpenedInAnInnerCallEndsTheSettleWaitWithThePendingEnvelope() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.formSnippet, label: "ElicitationRelayTests-form-ends-settle-wait")
    try await Self.prompt(fixture)
    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)

    // The question is open and unanswered. The pending envelope of the call comes now.
    let atPending = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the background run marker of the snippet call"
    ) { updates in
      ((try? encodedWireText(of: updates))?.contains(ACPEventTranslator.backgroundRunText)) == true
    }
    #expect(!atPending.isEmpty)

    await MainActor.run {
      fixture.session.declineElicitation(pending.id)
    }
    _ = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    await fixture.close()
  }

  /// A declined form elicitation reaches the tool as `decline`, and the
  /// prompt still ends `end_turn`.
  @Test
  func aDeclinedFormElicitationReachesTheToolAsDecline() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.formSnippet, label: "ElicitationRelayTests-form-decline")
    try await Self.prompt(fixture)
    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)

    await MainActor.run {
      fixture.session.declineElicitation(pending.id)
    }
    let updates = try await Self.waitForIdle(fixture.collector, afterTheResult: Self.declinedResultText)
    let creates = await Self.recordedCreates(of: fixture)
    await fixture.close()

    #expect(creates.count == 1)
    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .endTurn)
    #expect(try encodedWireText(of: updates).contains(Self.declinedResultText))
  }

  // MARK: - The capability gate

  /// A client with no `elicitation` capability gets a headless session
  /// (elicitation-plan task 7): Extras answers the question at once with
  /// cancel and the reason "no user is present", so no
  /// `elicitation/create` is sent, the relay does not decline, and the
  /// tool receives `cancel`.
  @Test
  func aClientWithoutTheCapabilityIsHeadlessAndTheToolGetsCancel() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.formSnippet,
        capabilities: ClientCapabilities(),
        label: "ElicitationRelayTests-no-capability")
      try await Self.prompt(fixture)

      let updates = try await Self.waitForIdle(fixture.collector, afterTheResult: Self.cancelledResultText)
      let creates = await Self.recordedCreates(of: fixture)
      await fixture.close()
      return (updates: updates, creates: creates, records: context.logRecords)
    }

    #expect(captured.creates.isEmpty)
    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .endTurn)
    #expect(!Self.stateMarkers(in: captured.updates).contains("requires_action"))
    #expect(try encodedWireText(of: captured.updates).contains(Self.cancelledResultText))
    #expect(
      !captured.records.contains {
        $0.metadata[ACPAgentTelemetry.LogMetadataKey.elicitationDeclineReason] != nil
      })
  }

  /// A client with `form` only, asked in `url` mode, receives nothing —
  /// the relay never falls back to form — and the tool receives
  /// `decline`.
  @Test
  func aFormOnlyClientAskedInURLModeReceivesNothingAndTheToolReceivesDecline() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.urlSnippet,
      capabilities: Self.formOnlyCapabilities,
      label: "ElicitationRelayTests-form-only-url")
    try await Self.prompt(fixture)

    let updates = try await Self.waitForIdle(fixture.collector, afterTheResult: Self.declinedResultText)
    let creates = await Self.recordedCreates(of: fixture)
    await fixture.close()

    #expect(creates.isEmpty)
    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .endTurn)
    #expect(!Self.stateMarkers(in: updates).contains("requires_action"))
    #expect(try encodedWireText(of: updates).contains(Self.declinedResultText))
  }

  // MARK: - The decline log record

  /// The label of each logger of the elicitation relay.
  private static let elicitationRelayLoggerLabel = "FoundationModelsACPAgent.ElicitationRelay"

  /// A decline of a URL-mode request to a client with `form` only writes
  /// one `notice` record. The mode, the decline reason and the session id
  /// are in the metadata of the record.
  @Test
  func aDeclineForAnUnsupportedModeWritesOneNoticeWithTheModeInMetadata() async throws {
    let modeKey = ACPAgentTelemetry.LogMetadataKey.elicitationMode
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.urlSnippet,
        capabilities: Self.formOnlyCapabilities,
        label: "ElicitationRelayTests-decline-record")
      try await Self.prompt(fixture)
      _ = try await Self.waitForIdle(fixture.collector, afterTheResult: Self.declinedResultText)
      await fixture.close()
      return (sessionId: fixture.sessionId.rawValue, records: context.logRecords)
    }

    let declineRecords = captured.records.filter { $0.metadata[modeKey] == .string("url") }
    #expect(declineRecords.count == 1)
    let record = try #require(declineRecords.first)
    #expect(record.level == .notice)
    #expect(
      record.metadata[ACPAgentTelemetry.LogMetadataKey.elicitationDeclineReason]
        == .string("unsupportedMode"))
    #expect(
      record.metadata[ACPAgentTelemetry.LogMetadataKey.sessionId] == .string(captured.sessionId))
  }

  /// Each decline of the relay goes to Router as `decline` with the raw
  /// value of its reason, so the tool and the model see why.
  @Test(arguments: [
    ElicitationRelay.DeclineReason.unsupportedMode,
    .missingPayload,
    .duplicateURLElicitationId,
  ])
  func eachDeclineOfTheRelayCarriesItsReason(_ reason: ElicitationRelay.DeclineReason) {
    let response = ElicitationRelay.declineResponse(for: reason)

    #expect(response == .decline(reason: reason.rawValue))
    #expect(response.action == .decline)
  }

  /// Relays `request` straight to the relay of the fixture's session, over
  /// a double of the Router session that records each answer.
  ///
  /// - Parameters:
  ///   - request: The request to relay.
  ///   - fixture: The wired fixture.
  ///   - session: The double that records the answers.
  /// - Throws: When the session or its relay is missing.
  private static func relayDirectly(
    _ request: ElicitationRequest, in fixture: ScriptedPromptFixture,
    over session: CloseCountingRoutedSession
  ) async throws {
    let relay = try #require(
      await fixture.harness.agent.sessions[fixture.sessionId]?.projector.relay)
    let event = OperationEvent(
      tool: serverName, op: "elicit", correlationID: "relay-direct", kind: .elicitation, detail: "",
      elicitation: request)
    await relay.relay(event, on: session)
  }

  /// The double of the fixture's Router session that records each answer.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Returns: The double.
  /// - Throws: When the session is missing.
  private static func recordingSession(of fixture: ScriptedPromptFixture) async throws
    -> CloseCountingRoutedSession
  {
    CloseCountingRoutedSession(
      wrapping: try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session))
  }

  /// A URL-mode request to a client with `form` only reaches Router as
  /// `decline` with the reason `unsupportedMode`.
  @Test
  func anUnsupportedModeDeclineReachesRouterWithItsReason() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.formSnippet,
      capabilities: Self.formOnlyCapabilities,
      label: "ElicitationRelayTests-decline-unsupported")
    let session = try await Self.recordingSession(of: fixture)

    try await Self.relayDirectly(
      try OpenQuestion.makeURLRequest(message: Self.requestMessage, link: Self.requestLink),
      in: fixture, over: session)
    let responses = await session.responses.map(\.response)
    await fixture.close()

    #expect(
      responses == [.decline(reason: ElicitationRelay.DeclineReason.unsupportedMode.rawValue)])
  }

  /// A second URL-mode request with the id of an outstanding URL
  /// elicitation reaches Router as `decline` with the reason
  /// `duplicateURLElicitationId`, and sends no second create.
  @Test
  func aDuplicateURLElicitationIdDeclineReachesRouterWithItsReason() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.formSnippet, label: "ElicitationRelayTests-decline-duplicate")
    let session = try await Self.recordingSession(of: fixture)
    let elicitationId = ULID()
    let first = Task {
      try await Self.relayDirectly(
        try OpenQuestion.makeURLRequest(
          elicitationId: elicitationId, message: Self.requestMessage, link: Self.requestLink),
        in: fixture, over: session)
    }
    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)

    try await Self.relayDirectly(
      try OpenQuestion.makeURLRequest(
        elicitationId: elicitationId, message: Self.requestMessage, link: Self.requestLink),
      in: fixture, over: session)
    let responsesAtDuplicate = await session.responses.map(\.response)
    await MainActor.run {
      fixture.session.cancelElicitation(pending.id)
    }
    try await first.value
    let creates = await Self.recordedCreates(of: fixture).count
    await fixture.close()

    #expect(
      responsesAtDuplicate
        == [.decline(reason: ElicitationRelay.DeclineReason.duplicateURLElicitationId.rawValue)])
    #expect(creates == 1)
  }

  /// The logger of the elicitation relay has the module label and the
  /// category of the elicitation relay.
  @Test func elicitationRelayLoggerHasTheModuleLabel() {
    #expect(
      ACPAgentTelemetry.logger(.elicitationRelay).label == Self.elicitationRelayLoggerLabel)
  }

  // MARK: - The URL round trip

  /// Waits until the elicitation span of the relay ended. The span ends
  /// after Router recorded the answer of the client, and after the relay
  /// keeps an accepted URL flow as awaiting completion. Thus a test that
  /// accepts a URL question uses this end as its fixed point after the
  /// accept.
  ///
  /// - Parameter context: The telemetry capture of the test.
  private static func waitForTheEndOfTheElicitationSpan(in context: TelemetryCapture.Context) async
  {
    await context.wait { captured in
      captured.spans.contains { $0.operationName == ACPAgentTelemetry.SpanName.elicitation }
    }
  }

  /// The elicitation ids of the `elicitation/complete` notifications that
  /// reached the client of the fixture.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Returns: The ids, in arrival order.
  /// - Throws: When the fixture has no elicitation recorder.
  private static func recordedCompletions(of fixture: ScriptedPromptFixture) async throws
    -> [ElicitationId]
  {
    await (try #require(fixture.harness.elicitations)).completions.map(\.elicitationId)
  }

  /// The completion token of the run that asked the URL-mode question
  /// `pending`: the tool call id of its session scope.
  ///
  /// - Parameter pending: The pending URL-mode question at the client.
  /// - Returns: The completion token.
  /// - Throws: When the question is not a URL-mode question scoped to a
  ///   tool call.
  private static func runToken(
    ofURLQuestion pending: FoundationModelsACPClient.PendingElicitation
  ) throws -> String {
    guard case .url(let urlMode) = pending.request.mode, case .session(let scope) = urlMode.scope,
      let toolCallId = scope.toolCallId
    else {
      throw URLQuestionNotScoped(mode: "\(pending.request.mode)")
    }
    return toolCallId.rawValue
  }

  /// The wire text of a tool call update with the status `cancelled`: what the client shows
  /// when a cancel of only that run ended it. A snippet that opens a question answers with the
  /// pending envelope at once (Router f7220cf8), so the cancel comes after the call returned,
  /// and the cancelled run shows as this status of its call and no longer as the inline result.
  private static let cancelledCallStatus = #""status":"cancelled""#

  /// A URL-mode question at the client that is not scoped to a tool call.
  private struct URLQuestionNotScoped: Error {
    /// The mode of the question, for the failure message.
    let mode: String
  }

  /// URL mode: an accept does not end the flow (task ^az53ay4). After the
  /// accept no `elicitation/complete` goes out. The out-of-band flow then
  /// completes on the run plane, and Router sends
  /// `elicitationCompleted`: then one `elicitation/complete` reaches the
  /// client, and the tool resumes with the accept.
  @Test
  func aURLElicitationCompletesOnlyWhenItsFlowCompletesAndNotAtTheAccept() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.urlSnippet, label: "ElicitationRelayTests-url-accept")
      try await Self.prompt(fixture)

      let pending = try await ElicitationWait.firstPendingElicitation(
        in: fixture.session, toleratingSettles: 1)
      #expect(pending.request.message == ScriptedServer.elicitURLMessage)
      #expect(pending.url?.absoluteString == ScriptedServer.elicitURLLink)
      let elicitationId = try #require(pending.elicitationId)

      await MainActor.run {
        fixture.session.acceptElicitation(pending.id)
      }
      await Self.waitForTheEndOfTheElicitationSpan(in: context)
      let completionsAtAccept = try await Self.recordedCompletions(of: fixture)

      let actor = try await Self.sessionActor(of: fixture)
      let questionId = try #require(ULID(ulidString: elicitationId.rawValue))
      let delivery = await actor.runPlane.complete(elicitationId: questionId)
      let updates = try await Self.waitForIdle(fixture.collector, afterTheResult: Self.acceptedResultText)
      let completions = try await Self.recordedCompletions(of: fixture)
      await fixture.close()
      return (
        elicitationId: elicitationId, completionsAtAccept: completionsAtAccept, delivery: delivery,
        completions: completions, updates: updates
      )
    }

    #expect(captured.completionsAtAccept.isEmpty)
    #expect(captured.delivery == .completed)
    #expect(captured.completions == [captured.elicitationId])
    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .endTurn)
    #expect(
      Self.stateMarkers(in: captured.updates) == ["running", "requires_action", "running", "idle"])
    #expect(try encodedWireText(of: captured.updates).contains(Self.acceptedResultText))
  }

  /// URL mode: a cancel of the run after the accept ends the flow. Router
  /// sends `elicitationEnded` for the accepted question, and the relay
  /// sends one `elicitation/complete`, so the client leaves its waiting
  /// state. No `elicitation/complete` goes out at the accept.
  @Test
  func aRunCancelAfterAURLAcceptSendsOneCompletion() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.urlSnippet, label: "ElicitationRelayTests-url-accept-run-cancel")
      try await Self.prompt(fixture)

      let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
      let elicitationId = try #require(pending.elicitationId)
      let runToken = try Self.runToken(ofURLQuestion: pending)

      await MainActor.run {
        fixture.session.acceptElicitation(pending.id)
      }
      await Self.waitForTheEndOfTheElicitationSpan(in: context)
      let completionsAtAccept = try await Self.recordedCompletions(of: fixture)

      let actor = try await Self.sessionActor(of: fixture)
      _ = await actor.runPlane.cancel(completionToken: runToken)
      let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      let completions = try await Self.recordedCompletions(of: fixture)
      await fixture.close()
      return (
        elicitationId: elicitationId, runToken: runToken, completionsAtAccept: completionsAtAccept,
        completions: completions, updates: updates
      )
    }

    #expect(captured.completionsAtAccept.isEmpty)
    #expect(captured.completions == [captured.elicitationId])
    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .endTurn)
    #expect(
      try encodedWireText(of: captured.updates).contains(
        Self.cancelledCallStatus))
    #expect(
      Self.stateMarkers(in: captured.updates) == ["running", "requires_action", "running", "idle"])
  }

  // MARK: - A URL flow that ends while the relay waits for respond

  /// The two gates of a hold of the relay after `session.respond`: the
  /// hold opens `reached` when it starts, and waits until the test opens
  /// `release`.
  private struct RespondHold {
    /// Open when the relay holds after `session.respond`.
    let reached = LateAnswerGate()

    /// The test opens it to end the hold.
    let release = LateAnswerGate()
  }

  /// Holds the relay of the fixture's session after each
  /// `session.respond` (task ^t2sen06).
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Returns: The gates of the hold.
  /// - Throws: When the session or its relay is missing.
  private static func holdRelayAfterRespond(of fixture: ScriptedPromptFixture) async throws
    -> RespondHold
  {
    let relay = try #require(
      await fixture.harness.agent.sessions[fixture.sessionId]?.projector.relay)
    let hold = RespondHold()
    await relay.holdAfterRespond { _ in
      await hold.reached.open()
      await hold.release.wait()
    }
    return hold
  }

  /// Waits until the relay wrote a log record with `message`.
  ///
  /// - Parameters:
  ///   - message: The message of the record.
  ///   - context: The telemetry capture of the test.
  private static func waitForRecord(_ message: String, in context: TelemetryCapture.Context) async {
    await context.wait { captured in
      captured.logRecords.contains { $0.message.description == message }
    }
  }

  /// Sends one marker update through the inbox of the fixture's session,
  /// and waits until the client has it. The client reads notifications
  /// one at a time, in arrival order. Thus when the marker is there, each
  /// notification that the agent sent before it is there too.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Throws: When the session is missing, or the test is cancelled.
  private static func sendMarkerAndWait(through fixture: ScriptedPromptFixture) async throws {
    let marker = "relay-order-marker"
    let projector = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.projector)
    await projector.commandSink(.sessionInfoUpdate(SessionInfoUpdate(title: .value(marker))))
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the marker update"
    ) {
      updates in
      updates.contains { notification in
        if case .sessionInfoUpdate(let info) = notification.update, info.title == .value(marker) {
          return true
        }
        return false
      }
    }
  }

  /// The record of the relay for a completion that comes before the
  /// round trip knows of the accept.
  private static let earlyCompletionRecord =
    "A URL flow completed before the relay knew of the accept. The relay keeps the completion."

  /// The record of the relay for an end that comes when no client request
  /// is in flight.
  private static let earlyEndRecord =
    "Router ended a question that has no client request in flight. The relay keeps the end."

  /// URL mode: the flow completes while the relay waits for `respond`
  /// (task ^t2sen06). The relay keeps the completion, and sends no
  /// `elicitation/complete` yet. When the round trip reads the accept,
  /// the relay sends one `elicitation/complete`.
  @Test
  func aURLCompletionWhileTheRelayWaitsForRespondSendsOneCompletionAfterTheAccept() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.urlSnippet, label: "ElicitationRelayTests-url-early-completion")
      let hold = try await Self.holdRelayAfterRespond(of: fixture)
      try await Self.prompt(fixture)
      let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
      let elicitationId = try #require(pending.elicitationId)

      await MainActor.run {
        fixture.session.acceptElicitation(pending.id)
      }
      await hold.reached.wait()
      let actor = try await Self.sessionActor(of: fixture)
      let questionId = try #require(ULID(ulidString: elicitationId.rawValue))
      let delivery = await actor.runPlane.complete(elicitationId: questionId)
      await Self.waitForRecord(Self.earlyCompletionRecord, in: context)
      let completionsInHold = try await Self.recordedCompletions(of: fixture)

      await hold.release.open()
      await Self.waitForTheEndOfTheElicitationSpan(in: context)
      try await Self.sendMarkerAndWait(through: fixture)
      let completions = try await Self.recordedCompletions(of: fixture)
      let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      await fixture.close()
      return (
        elicitationId: elicitationId, delivery: delivery, completionsInHold: completionsInHold,
        completions: completions, updates: updates
      )
    }

    #expect(captured.delivery == .completed)
    #expect(captured.completionsInHold.isEmpty)
    #expect(captured.completions == [captured.elicitationId])
    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .endTurn)
  }

  /// URL mode: a cancel of the run ends the accepted flow while the relay
  /// waits for `respond` (task ^t2sen06). The relay keeps the end, and
  /// sends no `elicitation/complete` yet. When the round trip reads the
  /// accept, the relay sends one `elicitation/complete`, so the client
  /// leaves its waiting state.
  @Test
  func aRunCancelWhileTheRelayWaitsForRespondSendsOneCompletionAfterTheAccept() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.urlSnippet, label: "ElicitationRelayTests-url-early-end")
      let hold = try await Self.holdRelayAfterRespond(of: fixture)
      try await Self.prompt(fixture)
      let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
      let elicitationId = try #require(pending.elicitationId)
      let runToken = try Self.runToken(ofURLQuestion: pending)

      await MainActor.run {
        fixture.session.acceptElicitation(pending.id)
      }
      await hold.reached.wait()
      let actor = try await Self.sessionActor(of: fixture)
      _ = await actor.runPlane.cancel(completionToken: runToken)
      await Self.waitForRecord(Self.earlyEndRecord, in: context)
      let completionsInHold = try await Self.recordedCompletions(of: fixture)

      await hold.release.open()
      await Self.waitForTheEndOfTheElicitationSpan(in: context)
      try await Self.sendMarkerAndWait(through: fixture)
      let completions = try await Self.recordedCompletions(of: fixture)
      let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      await fixture.close()
      return (
        elicitationId: elicitationId, runToken: runToken, completionsInHold: completionsInHold,
        completions: completions, updates: updates
      )
    }

    #expect(captured.completionsInHold.isEmpty)
    #expect(captured.completions == [captured.elicitationId])
    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .endTurn)
    #expect(
      try encodedWireText(of: captured.updates).contains(
        Self.cancelledCallStatus))
  }

  // MARK: - Cancellation

  /// `session/cancel` during a pending elicitation ends the prompt with
  /// `idle(cancelled)` and ends the question. The `cancelAll()` signal of
  /// Router first sends the terminal event of the prompt's mail, and then
  /// ends the question with `cancel` and the reason "run cancelled", and
  /// the relay ends the client request. The states are `running`,
  /// `requires_action` while the question waits, and one `idle`. The
  /// URL-mode tool is used here, so the cancel also releases an outstanding
  /// URL elicitation id.
  ///
  /// The end of the question can come before or after the end of the
  /// prompt. In the first case a `running` goes out between them. The test
  /// reads the records after
  /// `fixture.close()`: a `session/close` that succeeded returns after the
  /// projector sent each event of the session (task ^3546eff).
  @Test
  func sessionCancelDuringAPendingElicitationDeliversCancelBeforeIdle() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.urlSnippet, label: "ElicitationRelayTests-cancel", hasToolLayers: true)
      try await Self.prompt(fixture)
      _ = try await ElicitationWait.firstPendingElicitation(in: fixture.session)

      try await fixture.harness.connection.sessionCancel(
        CancelSessionNotification(sessionId: fixture.sessionId))
      let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      await fixture.close()
      return (updates: updates, records: context.logRecords)
    }

    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .cancelled)
    let markers = Self.stateMarkers(in: captured.updates)
    #expect(markers.prefix(2) == ["running", "requires_action"])
    #expect(markers.last == "idle")
    #expect(markers.count { $0 == "idle" } == 1)
    let ends = Self.endRecords(in: captured.records)
    #expect(ends.count == 1)
    #expect(
      ends.first?.metadata[ACPAgentTelemetry.LogMetadataKey.elicitationEndReason]
        == .string(RunPlane.runCancelledReason))
  }

  /// A person cancels the turn while a question of a snippet is open (form mode): the question
  /// leaves the client at once (the client shows no open question and the answer has no place to
  /// go), the turn ends `cancelled`, and the relay sent the one `elicitation/create` only. A late
  /// accept of the old question changes nothing.
  @Test
  func aSessionCancelRemovesTheOpenQuestionFromTheClient() async throws {
    let fixture = try await Self.makeLoopbackFixture(
      code: Self.formSnippet, label: "ElicitationRelayTests-cancel-form", hasToolLayers: true)
    try await Self.prompt(fixture)
    let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)

    try await fixture.harness.connection.sessionCancel(
      CancelSessionNotification(sessionId: fixture.sessionId))
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    try await ElicitationWait.waitUntilNoPendingElicitation(in: fixture.session)
    await MainActor.run {
      fixture.session.acceptElicitation(
        pending.id, content: .object([ScriptedServer.elicitEchoAnswerField: .string("late")]))
    }
    let creates = await Self.recordedCreates(of: fixture)
    let stillPending = await ElicitationWait.pendingElicitations(in: fixture.session)
    await fixture.close()

    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .cancelled)
    #expect(stillPending.isEmpty)
    #expect(creates.count == 1)
    #expect(Self.stateMarkers(in: updates).last == "idle")
  }

  /// The records of the relay for a question that Router ended: the
  /// records whose metadata has the end reason.
  ///
  /// - Parameter records: The captured log records.
  /// - Returns: The end records, in order.
  private static func endRecords(in records: [TelemetryCapture.LogRecord]) -> [TelemetryCapture
    .LogRecord]
  {
    records.filter { $0.metadata[ACPAgentTelemetry.LogMetadataKey.elicitationEndReason] != nil }
  }

  /// The Router session actor of the fixture's one session, so a test can
  /// cancel one run on its run plane.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Returns: The session actor.
  /// - Throws: When the session is missing or is not the Router actor.
  private static func sessionActor(of fixture: ScriptedPromptFixture) async throws
    -> RoutedSessionActor
  {
    let session = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
    return try #require(session as? RoutedSessionActor)
  }

  /// A cancel of the run of a question while the client request is open
  /// ends that client request (gap ^crjmk34). Router ends the question
  /// with `cancel` and the reason "run cancelled", before the run
  /// settles. The relay ends the client request before the projector reads
  /// the settlement, thus its record is there when the prompt is idle. Then
  /// the client request ends at the client: `$/cancel_request` goes out
  /// on its own task, so the test waits for that end.
  @Test
  func aCancelOfTheRunEndsTheOpenClientRequestWithTheRunCancelledReason() async throws {
    let captured = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.formSnippet, label: "ElicitationRelayTests-run-cancel")
      try await Self.prompt(fixture)
      let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
      guard case .form(let form) = pending.request.mode, case .session(let scope) = form.scope,
        let toolCallId = scope.toolCallId
      else {
        Issue.record("expected a form request scoped to a tool call, got \(pending.request.mode)")
        await fixture.close()
        return (
          records: context.logRecords, creates: 0, runToken: "",
          updates: [UpdateSessionNotification]()
        )
      }

      let actor = try await Self.sessionActor(of: fixture)
      _ = await actor.runPlane.cancel(completionToken: toolCallId.rawValue)
      let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      let endsAtIdle = Self.endRecords(in: context.logRecords)
      try #require(endsAtIdle.count == 1, "the relay did not end the client request: \(endsAtIdle)")
      try await ElicitationWait.waitUntilNoPendingElicitation(in: fixture.session)
      let creates = await Self.recordedCreates(of: fixture).count
      await fixture.close()
      return (
        records: context.logRecords, creates: creates, runToken: toolCallId.rawValue,
        updates: updates
      )
    }

    #expect(captured.creates == 1)
    #expect(ScriptedPromptFixture.idleStopReason(in: captured.updates) == .endTurn)
    #expect(
      try encodedWireText(of: captured.updates).contains(
        Self.cancelledCallStatus))
    let record = try #require(Self.endRecords(in: captured.records).first)
    #expect(record.level == .notice)
    #expect(
      record.metadata[ACPAgentTelemetry.LogMetadataKey.elicitationEndReason]
        == .string(RunPlane.runCancelledReason))
    #expect(
      record.metadata[ACPAgentTelemetry.LogMetadataKey.elicitationOutcome] == .string("cancel"))
  }

  /// A question that the client answered gets no end: Router sends
  /// `elicitationEnded` only for a question that ended with no answer of
  /// the client, so the relay writes no end record.
  @Test
  func anAnsweredQuestionGetsNoEnd() async throws {
    let records = try await TelemetryCapture.run(forbidding: []) { context in
      let fixture = try await Self.makeLoopbackFixture(
        code: Self.formSnippet, label: "ElicitationRelayTests-answered-no-end")
      try await Self.prompt(fixture)
      let pending = try await ElicitationWait.firstPendingElicitation(in: fixture.session)
      await MainActor.run {
        fixture.session.acceptElicitation(
          pending.id,
          content: .object([
            ScriptedServer.elicitEchoAnswerField: .string(Self.acceptedAnswer)
          ]))
      }
      _ = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
      await fixture.close()
      return context.logRecords
    }

    #expect(Self.endRecords(in: records).isEmpty)
  }

  /// The recorded `elicitation/create` requests of the fixture.
  ///
  /// - Parameter fixture: The wired fixture.
  /// - Returns: The recorded requests, in arrival order.
  private static func recordedCreates(
    of fixture: ScriptedPromptFixture
  ) async -> [CreateElicitationRequest] {
    await fixture.harness.elicitations?.creates ?? []
  }
}
