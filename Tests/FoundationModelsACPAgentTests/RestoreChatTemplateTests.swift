import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// A restored session and a fork give the model an input that the real chat templates accept:
/// one system message, at the start (Qwen `TemplateException` "System message must be at the
/// beginning.").
///
/// The first prompt of each session runs a background shell command through `runCode`, as the
/// session of the bug did. The journal of the run records each run event as a `.toolOutput`
/// entry when the run posts it, before the first submission records its `.instructions`
/// entry. A restore and a fork render the recording in `seq` order. Before the fix of Router
/// (`ContextRenderer.context`), the render put the instructions after the run events, and the
/// restore put a second instructions entry at index 0.
///
/// The real agent records the session through Router. The scripted model plays the turns, and
/// ``ChatTemplateRenderer`` renders the model transcript with the real chat template of each
/// family through the real Jinja renderer. No weights load, and no network is used.
@Suite(.closesHarnesses) struct RestoreChatTemplateTests {
  // MARK: - Constants

  /// The marker of the first prompt, which starts the background run.
  private static let startMarker = "Start the journal run"

  /// The prompt after the restore or the fork.
  private static let nextPrompt = "What comes next?"

  /// The answer that the mail of the settled run starts, and the answer of each later prompt.
  private static let reply = "The run ended."

  /// The snippet of the first prompt: one shell run. The shell gives its pending answer at
  /// once, so the run goes on in the background and posts its events to the journal.
  private static let snippet = #"return await tools.shell.execute({ command: "echo journal" });"#

  /// The directory label of the suite.
  private static let label = "RestoreChatTemplateTests"

  // MARK: - Fixtures

  /// The script: the first prompt calls `runCode`, and each other pass answers with text.
  ///
  /// - Returns: The script.
  /// - Throws: When the arguments of the `runCode` call cannot be encoded.
  private static func script() throws -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: startMarker,
        play: try ScriptedPromptFixture.makeToolPromptScript(code: snippet)),
      .textDelta(reply),
      .endPass,
    ]
  }

  /// Runs the first prompt of a new session, which starts a background run, and waits until
  /// the session is idle and its journal holds the turn.
  ///
  /// - Parameter name: The name of the test, for the directories.
  /// - Returns: The fixture.
  /// - Throws: Whatever the wiring or the prompt throws.
  private static func recordedSession(_ name: String) async throws -> ScriptedPromptFixture {
    let fixture = try await ScriptedPromptFixture.make(
      script: try script(), label: "\(label)-\(name)")
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: startMarker))
    _ = try await ScriptedPromptFixture.waitForIdle(fixture.collector)
    try await ResumeSessionFixture.waitForJournal(
      of: fixture.sessionId, in: fixture.harness.agent)
    return fixture
  }

  /// Closes the session of `fixture` and restores it from its recording, as the first resume
  /// after a launch of the host does.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The restored session.
  /// - Throws: Whatever the resume throws, or a failed requirement when the table does not hold
  ///   the session.
  private static func restore(_ fixture: ScriptedPromptFixture) async throws -> any RoutedSession {
    await fixture.harness.agent.markSessionClosed(fixture.sessionId)
    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId))
    return try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
  }

  /// Forks a session of the agent of `fixture`.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - meta: The `_meta` of the request: a cut, or `nil` for no cut.
  /// - Returns: The id and the session of the fork.
  /// - Throws: Whatever the request throws, or a failed requirement when the table does not hold
  ///   the fork.
  private static func fork(of fixture: ScriptedPromptFixture, meta: FoundationModelsACP.JSONValue? = nil)
    async throws -> (id: SessionId, session: any RoutedSession)
  {
    let fork = try await fixture.harness.connection.forkSession(
      ForkSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId, meta: meta))
    let session = try #require(await fixture.harness.agent.sessions[fork.sessionId]?.session)
    return (fork.sessionId, session)
  }

  /// Runs ``nextPrompt`` in a session and waits until the session is idle.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - session: The Router session of `sessionId`.
  ///   - fixture: The fixture.
  /// - Throws: Whatever the prompt throws.
  private static func runNextPrompt(
    in sessionId: SessionId, _ session: any RoutedSession, of fixture: ScriptedPromptFixture
  ) async throws {
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: sessionId, text: nextPrompt))
    #expect(await session.awaitIdle(), "the session closed before it was idle")
  }

  /// The index of each system message of the model input of a transcript.
  ///
  /// - Parameter transcript: The transcript.
  /// - Returns: The indices, in order.
  private static func systemIndices(of transcript: Transcript) -> [Int] {
    ChatTemplateRenderer.roles(of: transcript).enumerated().compactMap { index, role in
      role == "system" ? index : nil
    }
  }

  /// Expects one system message at index 0, and a render with the real chat template of each
  /// family.
  ///
  /// - Parameters:
  ///   - transcript: The model transcript of a session.
  ///   - sourceLocation: The location of the caller.
  /// - Throws: A render error of a template.
  private static func expectAcceptedByEachTemplate(
    _ transcript: Transcript, sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    #expect(
      systemIndices(of: transcript) == [0], "roles: \(ChatTemplateRenderer.roles(of: transcript))",
      sourceLocation: sourceLocation)
    for family in ChatTemplateRenderer.Family.allCases {
      #expect(
        throws: Never.self, "the \(family.rawValue) template", sourceLocation: sourceLocation
      ) {
        try ChatTemplateRenderer(family: family).render(transcript)
      }
    }
  }

  // MARK: - The live session

  /// The live session that started a background run gives an input that each template
  /// accepts. This is the control: the live transcript has its instructions first.
  @Test func theLiveSessionIsAcceptedByEachTemplate() async throws {
    let fixture = try await Self.recordedSession("live")
    let session = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)

    try Self.expectAcceptedByEachTemplate(await session.transcript)
  }

  // MARK: - The restore

  /// A session restored from its recording gives an input that each template accepts, before
  /// and after a new prompt.
  @Test func aRestoredSessionIsAcceptedByEachTemplate() async throws {
    let fixture = try await Self.recordedSession("restore")
    let restored = try await Self.restore(fixture)

    try Self.expectAcceptedByEachTemplate(await restored.transcript)
    try await Self.runNextPrompt(in: fixture.sessionId, restored, of: fixture)
    try Self.expectAcceptedByEachTemplate(await restored.transcript)
  }

  // MARK: - The fork

  /// A fork of a restored session gives an input that each template accepts, before and after
  /// its first prompt.
  @Test func aForkOfARestoredSessionIsAcceptedByEachTemplate() async throws {
    let fixture = try await Self.recordedSession("fork")
    _ = try await Self.restore(fixture)
    let fork = try await Self.fork(of: fixture)

    try Self.expectAcceptedByEachTemplate(await fork.session.transcript)
    try await Self.runNextPrompt(in: fork.id, fork.session, of: fixture)
    try Self.expectAcceptedByEachTemplate(await fork.session.transcript)
  }

  /// A Fork from Here, at the first agent message of a restored session, gives an input that
  /// each template accepts, before and after its first prompt.
  @Test func aForkFromHereOfARestoredSessionIsAcceptedByEachTemplate() async throws {
    let fixture = try await Self.recordedSession("fork-here")
    _ = try await Self.restore(fixture)
    let history = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.history)
    let firstAgentMessage = try #require(
      history.entries.compactMap { entry -> MessageId? in
        guard case .agentMessage(let message) = entry.kind else { return nil }
        return message.messageId
      }.first)
    let meta = try SAH.ForkCut(messageId: firstAgentMessage, side: .after).inject(into: nil)
    let fork = try await Self.fork(of: fixture, meta: meta)

    try Self.expectAcceptedByEachTemplate(await fork.session.transcript)
    try await Self.runNextPrompt(in: fork.id, fork.session, of: fixture)
    try Self.expectAcceptedByEachTemplate(await fork.session.transcript)
  }
}
