import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The `permission` step of the scripted stub model: the pass sends
/// `session/request_permission` to the client, waits for the outcome, and
/// goes on after a selected option. A cancelled outcome ends the pass, as a
/// cancel ends the pass of an `elicit` step. The request goes out under the
/// session id of the run.
@Suite(.closesHarnesses) struct ScriptedPermissionStepTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ScriptedPermissionStepTests"

  /// The marker of the prompt whose pass asks.
  private static let askMarker = "Ask the permission"

  /// The title of the permission request.
  private static let title = "Run the build?"

  /// The text that the pass plays after the request.
  fileprivate static let afterText = "TEXT-AFTER-THE-PERMISSION"

  /// The number of requests that one `permission` step makes at the client.
  private static let requestsOfOneStep = 1

  /// The steps of the asking pass, with the text after the request.
  private static func askingScript() -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: askMarker,
        play: [.permission(title: title), .textDelta(afterText), .endPass]),
      .endPass,
    ]
  }

  /// How the client ends the request.
  private enum Resolution {
    /// The user selects the option with this id.
    case select(String)

    /// The user cancels the request.
    case cancel

    /// The text that the run plays after this answer.
    var followingText: String {
      switch self {
      case .select: ScriptedPermissionStepTests.afterText
      case .cancel: ScriptedElicitation.cancelledText
      }
    }
  }

  /// Sends the asking prompt, waits until the client holds the request,
  /// and ends it as `resolution` says.
  ///
  /// - Parameter resolution: How the client ends the request.
  /// - Returns: The fixture, which the caller closes, and the notifications
  ///   of the session to the idle of the prompt.
  /// - Throws: Whatever the fixture or a wait throws.
  private static func run(resolving resolution: Resolution) async throws
    -> (fixture: ScriptedPromptFixture, updates: [UpdateSessionNotification])
  {
    let fixture = try await ScriptedPromptFixture.make(
      script: askingScript(), label: label, resolvesRequests: true)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: askMarker))
    let session = fixture.session
    let pending = try await PermissionWait.firstPendingPermission(in: session)
    switch resolution {
    case .select(let optionId):
      await session.selectPermission(pending.id, option: PermissionOptionId(rawValue: optionId))
    case .cancel:
      await session.cancelPermission(pending.id)
    }
    await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, fixture.sessionId)
    let updates = try await ScriptedPromptFixture.waitForIdle(
      fixture.collector, afterTheText: resolution.followingText)
    return (fixture, updates)
  }

  /// The permission requests that the client got.
  ///
  /// - Parameter fixture: The fixture of the run.
  /// - Returns: The requests, in arrival order.
  /// - Throws: A failed expectation when the harness has no recorder.
  private static func permissions(of fixture: ScriptedPromptFixture) async throws
    -> [RequestPermissionRequest]
  {
    let recorder = try #require(fixture.harness.elicitations)
    return await recorder.permissions
  }

  // MARK: - The request

  /// One step makes one request at the client, and it names the session of
  /// the run.
  @Test func theRequestGoesOutOnceUnderTheSessionOfTheRun() async throws {
    let run = try await Self.run(resolving: .select(ScriptedPermission.allowOptionId))
    let requests = try await Self.permissions(of: run.fixture)

    #expect(requests.map(\.sessionId) == [run.fixture.sessionId])
    await run.fixture.close()
  }

  /// The request carries the title of the step.
  @Test func theRequestCarriesTheTitleOfTheStep() async throws {
    let run = try await Self.run(resolving: .select(ScriptedPermission.allowOptionId))
    let requests = try await Self.permissions(of: run.fixture)

    #expect(requests.map(\.title) == [Self.title])
    await run.fixture.close()
  }

  /// The request offers allow once and reject once.
  @Test func theRequestOffersAllowOnceAndRejectOnce() async throws {
    let run = try await Self.run(resolving: .select(ScriptedPermission.allowOptionId))
    let requests = try await Self.permissions(of: run.fixture)

    #expect(requests.first?.options.map(\.kind) == [.allowOnce, .rejectOnce])
    await run.fixture.close()
  }

  // MARK: - The outcome

  /// The pass goes on with its next step after a selected option.
  @Test func thePassGoesOnAfterASelectedOption() async throws {
    let run = try await Self.run(resolving: .select(ScriptedPermission.allowOptionId))

    #expect(ScriptedPromptFixture.agentText(in: run.updates) == Self.afterText)
    await run.fixture.close()
  }

  /// A selected reject option is an answer too: the pass goes on, and the
  /// script decides what the rejection means.
  @Test func thePassGoesOnAfterARejectOption() async throws {
    let run = try await Self.run(resolving: .select(ScriptedPermission.rejectOptionId))

    #expect(ScriptedPromptFixture.agentText(in: run.updates) == Self.afterText)
    await run.fixture.close()
  }

  /// A cancelled outcome ends the pass with the text of a cancel, and the
  /// steps after the request do not play.
  @Test func aCancelledOutcomeEndsThePass() async throws {
    let run = try await Self.run(resolving: .cancel)

    #expect(ScriptedPromptFixture.agentText(in: run.updates) == ScriptedElicitation.cancelledText)
    await run.fixture.close()
  }

  /// A session whose client cannot answer a form has no `elicit` in its
  /// sandbox. The step then ends the pass with a clear text, and no request
  /// goes to the client.
  @Test func aSessionWithNoUserEndsThePassWithAClearText() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: Self.askingScript(), label: Self.label, capabilities: ClientCapabilities())
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.askMarker))
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)

    #expect(ScriptedPromptFixture.agentText(in: updates) == ScriptedElicitation.unavailableText)
    await fixture.close()
  }

  /// A judge that cannot judge (the decision slot of the stub profile) makes the rule gate refuse the
  /// top-level call that asks. The gate checks the call, and no call inside a snippet. The request does
  /// not reach the client: the output of the call says that the check could not be made.
  @Test func aDeniedRequestDoesNotReachTheClient() async throws {
    let cwd = makeResolvedDirectory(label: "\(Self.label)-denied-repo")
    try DenyingRuleFixture.write(under: cwd)
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: Self.askingScript()), label: Self.label,
      workingDirectory: cwd, ruleJudgeModel: nil)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.askMarker))
    let updates = try await ScriptedPromptFixture.waitForIdle(fixture.collector)

    #expect(await fixture.harness.elicitations?.permissions.isEmpty == true)
    #expect(
      try ToolOutputText.of(updates, in: fixture.sessionId).contains("could not be made"))
    await fixture.close()
  }
}

/// The `permission` step in a child run: the request goes to the client one
/// time, under the session id of the child and never under the root. A cancel
/// of the child ends the request that waits.
@Suite(.closesHarnesses) struct ChildPermissionTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ChildPermissionTests"

  /// The agent that the root session starts.
  private static let childAgent = "asker"

  /// The marker of the prompt of the root session.
  private static let rootMarker = "ROOT-STARTS-A-CHILD-THAT-ASKS-PERMISSION"

  /// The marker of the prompt of the child.
  private static let childMarker = "CHILD-ASKS-PERMISSION-NOW"

  /// The title of the permission request.
  private static let title = "Delete the folder?"

  /// The text that the child plays after the request.
  private static let afterText = "CHILD-TEXT-AFTER-THE-PERMISSION"

  /// The number of requests that one `permission` step of a child makes at
  /// the client.
  private static let requestsOfOneStep = 1

  /// One run of the root session with a child that asks permission.
  struct AskingRun {
    /// The fixture. The caller closes it.
    let fixture: ScriptedPromptFixture

    /// The client model of the child session.
    let child: SessionModel

    /// The prompt of the root session. It stays open until the child ends.
    let rootPrompt: Task<Void, any Error>

    /// The id of the child session.
    var childId: SessionId { child.sessionId }

    /// The id of the root session.
    var rootId: SessionId { fixture.sessionId }

    /// Cancels the prompt of the root session, then closes the fixture.
    func close() async {
      rootPrompt.cancel()
      await fixture.close()
    }
  }

  /// Starts the root session with a child that asks permission, and waits
  /// until the client holds the request at the model of the child.
  ///
  /// - Parameter runClock: The run clock of the agent, or `nil` (the default) for the real
  ///   clock. With a clock that never moves, the `agents` call of the root stays open.
  /// - Returns: The run.
  /// - Throws: Whatever the fixture or a wait throws.
  static func startAskingRun(runClock: (any RunClock)? = nil) async throws -> AskingRun {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    try AgentsToolTests.writeAgent(named: childAgent, in: cwd)
    let script: [ScriptedPassStep] = [
      .onPrompt(
        containing: childMarker,
        play: [.permission(title: title), .textDelta(afterText), .endPass]),
      .onPrompt(
        containing: rootMarker,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childMarker), .endPass]),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: label, workingDirectory: cwd, runClock: runClock,
      resolvesRequests: true)
    let root = fixture.sessionId
    let rootPrompt = Task {
      _ = try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: rootMarker))
    }
    let rootModel = fixture.session
    try await ObservedValue.wait(for: "the child holds the request") {
      rootModel.children.first?.pendingPermissions.isEmpty == false
    }
    let child = try #require(await rootModel.children.first)
    return AskingRun(fixture: fixture, child: child, rootPrompt: rootPrompt)
  }

  /// Waits for the end of the turn of the child, then gives the
  /// notifications of the wire.
  ///
  /// - Parameter run: The run.
  /// - Returns: The notifications, in wire order.
  /// - Throws: Whatever the wait throws.
  private static func waitForTheEndOfTheChild(_ run: AskingRun) async throws
    -> [UpdateSessionNotification]
  {
    let root = run.rootId
    let updates = try await run.fixture.collector.wait(for: "the child ends") { updates in
      endStopReason(in: updates.filter { $0.sessionId != root }) != nil
    }
    try await run.rootPrompt.value
    return updates
  }

  /// Waits until the child has played `text`, the text after its request.
  ///
  /// The call that opens the request answers pending at once, so the first end of the turn of the
  /// child comes before the answer. The answer reaches the child as mail, and the run of that mail
  /// plays the next steps. A second end of the turn of the child ends the wait too, so a text that
  /// never comes fails the caller's check at once.
  ///
  /// - Parameters:
  ///   - text: The text that the child plays after the answer.
  ///   - run: The run.
  /// - Returns: The notifications, in wire order.
  /// - Throws: Whatever the wait throws.
  private static func waitForTheChildToPlay(_ text: String, in run: AskingRun) async throws
    -> [UpdateSessionNotification]
  {
    let child = run.childId
    return try await run.fixture.collector.wait(for: "the child plays \"\(text)\"") { updates in
      let own = updates.filter { $0.sessionId == child }
      let ends = own.count { notification in
        if case .stateUpdate(.idle(let idle)) = notification.update { return idle.stopReason != nil }
        return false
      }
      return ScriptedPromptFixture.agentText(in: own).contains(text) || ends >= 2
    }
  }

  /// The stop reason of the first `idle` that has one.
  ///
  /// - Parameter updates: The notifications.
  /// - Returns: The stop reason, or `nil`.
  private static func endStopReason(in updates: [UpdateSessionNotification]) -> StopReason? {
    updates.lazy.compactMap { notification -> StopReason? in
      if case .stateUpdate(.idle(let idle)) = notification.update { return idle.stopReason }
      return nil
    }.first
  }

  /// The request of a child arrives with the session id of the child, one
  /// time, and no request names the root.
  @Test func theRequestOfAChildGoesOutOnceUnderTheChildSessionId() async throws {
    let run = try await Self.startAskingRun()
    let recorder = try #require(run.fixture.harness.elicitations)
    let requests = try await recorder.waitForPermissions(count: Self.requestsOfOneStep)
    let pending = try await PermissionWait.firstPendingPermission(in: run.child)
    await run.child.cancelPermission(pending.id)
    _ = try await Self.waitForTheEndOfTheChild(run)

    let all = await recorder.permissions

    #expect(requests.first?.sessionId == run.childId)
    #expect(all.map(\.sessionId) == [run.childId])
    await run.close()
  }

  /// The root session does not hold the request of its child.
  @Test func theRootHoldsNoRequestOfItsChild() async throws {
    let run = try await Self.startAskingRun()
    let rootModel = run.fixture.session
    let rootHeld = await rootModel.pendingPermissions.count
    let pending = try await PermissionWait.firstPendingPermission(in: run.child)
    await run.child.cancelPermission(pending.id)
    _ = try await Self.waitForTheEndOfTheChild(run)

    #expect(rootHeld == 0)
    await run.close()
  }

  /// The answer of the user reaches the child run. The run goes on and plays
  /// its next text under the child id.
  @Test func theSelectedOptionReachesTheRunThatAsked() async throws {
    let run = try await Self.startAskingRun()
    let pending = try await PermissionWait.firstPendingPermission(in: run.child)
    await run.child.selectPermission(
      pending.id, option: PermissionOptionId(rawValue: ScriptedPermission.allowOptionId))

    let updates = try await Self.waitForTheChildToPlay(Self.afterText, in: run)

    let childText = ScriptedPromptFixture.agentText(
      in: updates.filter { $0.sessionId == run.childId })
    #expect(childText.contains(Self.afterText))
    await run.close()
  }

  /// A cancel of the child while the request waits ends the request: the
  /// client holds no request of the child any more.
  @Test func aCancelOfTheChildEndsItsPendingRequest() async throws {
    let run = try await Self.startAskingRun()

    try await run.fixture.harness.connection.sessionCancel(
      CancelSessionNotification(sessionId: run.childId))
    try await PermissionWait.waitUntilNoPendingPermission(in: run.child)
    _ = try await Self.waitForTheEndOfTheChild(run)

    #expect(await run.child.pendingPermissions.isEmpty)
    await run.close()
  }

  /// A cancel of the child ends the pass of the child as cancelled.
  @Test func aCancelOfTheChildEndsItsPassAsCancelled() async throws {
    let run = try await Self.startAskingRun()

    try await run.fixture.harness.connection.sessionCancel(
      CancelSessionNotification(sessionId: run.childId))
    let updates = try await Self.waitForTheEndOfTheChild(run)

    let childUpdates = updates.filter { $0.sessionId == run.childId }
    #expect(Self.endStopReason(in: childUpdates) == .cancelled)
    await run.close()
  }
}

/// The wait for the permission requests that a session sent to the client
/// and that the client did not answer yet.
enum PermissionWait {
  /// Waits until `session` holds a pending permission request, and gives the
  /// first one.
  ///
  /// - Parameter session: The session model that receives the requests.
  /// - Returns: The first pending request of the session.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  static func firstPendingPermission(in session: SessionModel) async throws
    -> PendingPermissionRequest
  {
    try await ObservedValue.wait(for: "a permission request reaches the client") {
      !session.pendingPermissions.isEmpty
    }
    return try #require(await session.pendingPermissions.first)
  }

  /// Waits until `session` holds no pending permission request.
  ///
  /// - Parameter session: The session model that received the requests.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  static func waitUntilNoPendingPermission(in session: SessionModel) async throws {
    try await ObservedValue.wait(for: "each permission request of the session ends") {
      session.pendingPermissions.isEmpty
    }
  }
}
