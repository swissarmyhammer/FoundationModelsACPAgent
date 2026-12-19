import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The fork of `session/fork` through the session directory of the Router (D205): the copied
/// turns, the refusals of a cut, the replay of a fork, and the `fork session` operation of the
/// `sessions` tool.
@Suite(.closesHarnesses) struct SessionForkHandlerTests {
  // MARK: - Constants

  /// The prompt of turn 1.
  private static let firstPrompt = "Turn one"

  /// The prompt of turn 2.
  private static let secondPrompt = "Turn two"

  /// The prompt of turn 3, which holds until the test releases it.
  private static let thirdPrompt = "Turn three"

  /// The text of the first message of the session directory, which comes while turn 3 runs.
  private static let firstNote = "Note one"

  /// The text of the second message of the session directory, which comes while turn 3 runs.
  private static let secondNote = "Note two"

  /// The text of the answer to the batch of the two messages of the session directory.
  private static let notesReply = "Notes read"

  /// The client id of the user who sends the messages of the session directory.
  private static let noteClientID = "SessionForkHandlerTests-client"

  /// The action command that runs between two prompts.
  private static let helpCommand = "/help"

  /// The text of the agent message of turn 2.
  private static let secondText = "Second"

  /// The prompt whose answer starts the gated background run.
  private static let runPrompt = "Start a run"

  /// The text of the answer that starts the gated background run.
  private static let runStartedText = "Run started"

  /// The text of the answer to the result of the gated run. Router keeps back the text of an
  /// answer that only mail started, so the test waits for ``AnswerSignalTool`` and not for this
  /// text.
  private static let runAnswerPartialText = "Run answer partial"

  /// The prompts of the suite, in the order of a session that runs each one.
  private static let knownPrompts = [
    firstPrompt, secondPrompt, thirdPrompt, firstNote, secondNote, runPrompt,
  ]

  /// The prompt that runs a tool.
  private static let toolPrompt = "Run a tool"

  /// The prompt whose answer forks its own session through the `graphql` tool.
  private static let forkPrompt = "Fork here"

  /// The text that the answer of turn 3 sends before it holds.
  private static let thirdPartialText = "Third partial"

  /// The text that the answer of turn 3 sends after the release.
  private static let thirdFinalText = "Third final"

  /// The prompt whose answer runs a tool and then forks its own session.
  private static let toolThenForkPrompt = "Work, then branch"

  /// The prompt whose answer forks its own session at that call (``ForkHereTool``).
  private static let forkAtCallPrompt = "Cut at the call"

  /// The prompt whose answer sends ``heldText`` and then forks its own session at that call.
  private static let heldForkAtCallPrompt = "Cut after the held text"

  /// The prompt whose answer forks its own session with a first prompt.
  private static let forkWithPromptPrompt = "Fork with a first prompt"

  /// The first prompt of the fork that ``forkWithPromptPrompt`` makes.
  private static let forkFirstPrompt = "Work in the fork"

  /// The text of the answer to the first prompt of the fork. It comes after the hold.
  private static let forkAnswerText = "Fork answer"

  /// The prompt whose answer sends ``heldText`` and then forks its own session.
  private static let heldForkPrompt = "Fork after the held text"

  /// The text that the answer of ``heldForkPrompt`` sends before its fork call. The
  /// agent end of the wire keeps the frame of this text, so the projector of the source waits in
  /// that send, and the record of the call that forks is late. The answer holds after the text
  /// until the wire keeps its frame: the Router can give the text to the projector after the
  /// event of a call that comes later.
  private static let heldText = "HELD-TEXT-BEFORE-THE-FORK"

  /// The snippet that the tool prompt runs.
  private static let toolCode = "1 + 1"

  /// The label of the directories of this suite.
  private static let label = "SessionForkHandlerTests"

  /// The number of idle updates after two completed turns.
  private static let twoTurns = 2

  /// The number of idle updates after three completed turns.
  private static let threeTurns = 3

  /// A message id that no history holds.
  private static let unknownMessageId = MessageId(rawValue: "no-such-message")

  /// The session that the refusal tests name.
  private static let sampleSessionId = SessionId(rawValue: "SessionForkHandlerTests-sample")

  /// The index of turn 2 of the sample history with a compaction.
  private static let secondTurn = 1

  /// The index of turn 3 of the sample history with a compaction.
  private static let thirdTurn = 2

  /// A turn index that the sample history with a compaction does not have.
  private static let missingTurn = 9

  /// The MCP server of the client of the source. Its command is not an absolute path, so the
  /// server does not start, and the session still opens.
  private static let sourceServer = FoundationModelsACP.MCPServer.stdio(
    MCPServerStdio(command: AbsolutePath(rawValue: "fork-test-server"), name: "fork-test-server"))

  /// The MCP server of a `session/fork` request, which the source does not have.
  private static let requestServer = FoundationModelsACP.MCPServer.stdio(
    MCPServerStdio(
      command: AbsolutePath(rawValue: "fork-request-server"), name: "fork-request-server"))

  // MARK: - Fixtures

  /// The script of the suite: one answer for each prompt.
  ///
  /// - Parameters:
  ///   - hold: The hold of the answer of turn 3, of the answer to the result of the gated run,
  ///     and of the answer to the first prompt of a tool fork.
  ///   - calls: The files of the calls that name the session.
  /// - Returns: The script.
  /// - Throws: The encode error of the tool call.
  private static func script(
    holding hold: ScriptedHold = ScriptedHold(), calls: ForkCallFiles = ForkCallFiles()
  ) throws -> [ScriptedPassStep] {
    [
      .onPrompt(containing: firstPrompt, play: [.textDelta("First"), .endPass]),
      .onPrompt(containing: secondPrompt, play: [.textDelta(secondText), .endPass]),
      .onPrompt(
        containing: thirdPrompt,
        play: [
          .textDelta(thirdPartialText), .holdUntilReleased(hold), .textDelta(thirdFinalText),
          .endPass,
        ]),
      .onPrompt(
        containing: toolPrompt,
        play: [try ScriptedPromptFixture.makeRunCodeCall(code: toolCode), .endPass]),
      .onPrompt(
        containing: toolThenForkPrompt,
        play: [
          try ScriptedPromptFixture.makeRunCodeCall(code: toolCode), calls.forkCall, .endPass,
        ]),
      .onPrompt(containing: forkPrompt, play: [calls.forkCall, .endPass]),
      .onPrompt(containing: forkWithPromptPrompt, play: [calls.forkWithPromptCall, .endPass]),
      .onPrompt(
        containing: forkAtCallPrompt,
        play: [.toolCall(name: ForkHereTool.toolName, argumentsJSON: "{}"), .endPass]),
      .onPrompt(
        containing: forkFirstPrompt,
        play: [.holdUntilReleased(hold), .textDelta(forkAnswerText), .endPass]),
      .onPrompt(
        containing: heldForkPrompt,
        play: [
          .textDelta(heldText), .holdUntilReleased(hold), calls.forkCall,
          .writeFile(path: calls.callEnded.path, text: ""), .endPass,
        ]),
      .onPrompt(
        containing: heldForkAtCallPrompt,
        play: [
          .textDelta(heldText), .holdUntilReleased(hold),
          .toolCall(name: ForkHereTool.toolName, argumentsJSON: "{}"),
          .writeFile(path: calls.callEnded.path, text: ""), .endPass,
        ]),
      .onPrompt(containing: firstNote, play: [.textDelta(notesReply), .endPass]),
      .onPrompt(
        containing: runPrompt,
        play: [
          .toolCall(name: GatedRunTool.toolName, argumentsJSON: "{}"), .textDelta(runStartedText),
          .endPass,
        ]),
      .onPrompt(
        containing: GatedRunTool.toolName,
        play: [
          .textDelta(runAnswerPartialText),
          .toolCall(name: AnswerSignalTool.toolName, argumentsJSON: "{}"),
          .holdUntilReleased(hold), .endPass,
        ]),
      .endPass,
    ]
  }

  /// A fixture over the script of the suite.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the directories.
  ///   - hold: The hold of the answer of turn 3.
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction throws.
  private static func makeFixture(_ name: String, holding hold: ScriptedHold = ScriptedHold())
    async throws -> ScriptedPromptFixture
  {
    let calls = ForkCallFiles()
    let forkHere = ForkHereTool()
    let fixture = try await ScriptedPromptFixture.make(
      script: try script(holding: hold, calls: calls), label: "\(label)-\(name)",
      hostTools: [forkHere])
    forkHere.use(fixture.harness.agent)
    try calls.write(for: fixture.sessionId)
    return fixture
  }

  /// Runs turn 1 and turn 2 in the session of `fixture`.
  ///
  /// - Parameter fixture: The fixture.
  /// - Throws: Whatever a prompt throws.
  private static func runTwoTurns(on fixture: ScriptedPromptFixture) async throws {
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: firstPrompt)
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: secondPrompt, count: twoTurns)
  }

  /// Runs turns 1 to 3, and sends two messages through the session directory while turn 3 runs.
  /// The session gets the two messages in one batch when turn 3 ends.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - hold: The hold of the answer of turn 3.
  /// - Throws: Whatever a prompt, a send or a wait throws.
  private static func runBatch(on fixture: ScriptedPromptFixture, holding hold: ScriptedHold)
    async throws
  {
    try await runTwoTurns(on: fixture)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: thirdPrompt))
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the partial answer of turn 3"
    ) { ScriptedPromptFixture.agentChunkTexts(in: $0).contains(thirdPartialText) }
    let target = try #require(ULID(ulidString: fixture.sessionId.rawValue))
    for note in [firstNote, secondNote] {
      _ = try await fixture.harness.agent.sessionDirectory.send(
        OutgoingSessionMessage(
          from: .user(clientID: noteClientID), to: .session(target), text: note))
    }
    hold.release()
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the answer of the batch and the view of each message"
    ) { updates in
      ScriptedPromptFixture.agentChunkTexts(in: updates).contains(notesReply)
        && sessionMessageTexts(of: updates.map(\.update)).contains(secondNote)
    }
  }

  /// The text of each message between sessions of a sequence of updates, in order.
  ///
  /// - Parameter updates: The updates.
  /// - Returns: The texts.
  private static func sessionMessageTexts(of updates: [SessionUpdate]) -> [String] {
    sessionMessageTexts(of: SessionMergeEngine(replaying: updates))
  }

  /// The text of each message between sessions of a history, in order.
  ///
  /// - Parameter history: The history.
  /// - Returns: The texts.
  private static func sessionMessageTexts(of history: SessionMergeEngine) -> [String] {
    history.entries.compactMap { entry in
      guard case .sessionMessage(let message) = entry.kind else { return nil }
      return text(of: message.content)
    }
  }

  /// The id of the incoming view of the message of the session directory with a text.
  ///
  /// - Parameters:
  ///   - text: The text of the message.
  ///   - history: The history.
  /// - Returns: The id.
  /// - Throws: A failed requirement when the history has no such message.
  private static func sessionMessageId(_ text: String, in history: SessionMergeEngine) throws
    -> MessageId
  {
    try #require(
      history.entries.lazy.compactMap { entry -> MessageId? in
        guard case .sessionMessage(let message) = entry.kind, Self.text(of: message.content) == text
        else { return nil }
        return message.messageId
      }.first)
  }

  /// Runs the prompt that starts the gated background run, opens the gate of the run, and waits
  /// until the answer to the result of the run holds.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the directories.
  ///   - hold: The hold of the answer to the result of the run.
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction, the prompt or a wait throws.
  private static func runResultAnswerRuns(_ name: String, holding hold: ScriptedHold)
    async throws -> ScriptedPromptFixture
  {
    let run = GatedRunTool()
    let signal = AnswerSignalTool()
    let fixture = try await ScriptedPromptFixture.make(
      script: try script(holding: hold), label: "\(label)-\(name)", hostTools: [run, signal],
      inlineSettleGrace: 0)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: runPrompt))
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the answer that started the run"
    ) { ScriptedPromptFixture.agentChunkTexts(in: $0).contains(runStartedText) }
    await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, fixture.sessionId)
    run.gate.update { $0 = true }
    _ = try await signal.reached.wait(for: "the answer to the run result") { $0 }
    return fixture
  }

  /// The user messages and the agent text of a fork.
  private struct ForkMessages: Equatable {
    /// The prompts of the suite that the fork holds, in order.
    let prompts: [String]

    /// The text of the agent, joined in order.
    let agentText: String
  }

  /// The messages of the ACP history that the agent copied for a fork: each user message and each
  /// message between sessions that is a prompt of the suite, and the agent messages.
  ///
  /// - Parameters:
  ///   - forkId: The fork.
  ///   - fixture: The fixture.
  /// - Returns: The messages.
  /// - Throws: A failed requirement when the table does not hold the fork.
  private static func copiedMessages(of forkId: SessionId, in fixture: ScriptedPromptFixture)
    async throws -> ForkMessages
  {
    let history = try await history(of: forkId, in: fixture)
    let agentText = history.entries.compactMap { entry -> String? in
      guard case .agentMessage(let message) = entry.kind else { return nil }
      return text(of: message.content)
    }.joined()
    let prompts = history.entries.compactMap { entry -> String? in
      switch entry.kind {
      case .userMessage(let message):
        return text(of: message.content)
      case .sessionMessage(let message):
        return text(of: message.content)
      default:
        return nil
      }
    }
    return ForkMessages(prompts: prompts.filter(knownPrompts.contains), agentText: agentText)
  }

  /// The messages of the Router journal of a fork: the prompts of the suite that each `.prompt`
  /// entry delivers, and the text of the `.response` entries.
  ///
  /// - Parameters:
  ///   - forkId: The fork.
  ///   - fixture: The fixture.
  /// - Returns: The messages.
  /// - Throws: A failed requirement when the table does not hold the fork.
  private static func routerMessages(of forkId: SessionId, in fixture: ScriptedPromptFixture)
    async throws -> ForkMessages
  {
    let session = try #require(await fixture.harness.agent.sessions[forkId]?.session)
    let transcript = Array(await session.transcript)
    let prompts = transcript.flatMap { entry -> [String] in
      guard case .prompt(let prompt) = entry else { return [] }
      let delivered = segmentText(of: prompt.segments)
      return knownPrompts.filter(delivered.contains)
    }
    let agentText = transcript.compactMap { entry -> String? in
      guard case .response(let response) = entry else { return nil }
      return segmentText(of: response.segments)
    }.joined()
    return ForkMessages(prompts: prompts, agentText: agentText)
  }

  /// The text segments of a transcript entry, joined.
  ///
  /// - Parameter segments: The segments.
  /// - Returns: The text.
  private static func segmentText(of segments: [Transcript.Segment]) -> String {
    segments.compactMap { segment in
      guard case .text(let text) = segment else { return nil }
      return text.content
    }.joined()
  }

  /// The id of the agent message with a text.
  ///
  /// - Parameters:
  ///   - text: The text of the message.
  ///   - history: The history.
  /// - Returns: The id.
  /// - Throws: A failed requirement when the history has no such message.
  private static func agentMessageId(_ text: String, in history: SessionMergeEngine) throws
    -> MessageId
  {
    try #require(
      history.entries.lazy.compactMap { entry -> MessageId? in
        guard case .agentMessage(let message) = entry.kind, Self.text(of: message.content) == text
        else { return nil }
        return message.messageId
      }.first)
  }

  /// Sends `session/fork` for the session of `fixture`.
  ///
  /// - Parameters:
  ///   - fixture: The fixture of the source session.
  ///   - cut: The message at the cut and its side, or `nil` for no cut.
  /// - Returns: The response.
  /// - Throws: The error of the request.
  private static func fork(
    _ fixture: ScriptedPromptFixture, cutting cut: (MessageId, SAH.ForkCut.Side)? = nil
  ) async throws -> ForkSessionResponse {
    let meta = try cut.map { try SAH.ForkCut(messageId: $0.0, side: $0.1).inject(into: nil) }
    return try await fixture.harness.connection.forkSession(
      ForkSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId, meta: meta))
  }

  /// Sends `session/fork` for the session of `fixture` with the MCP servers, the additional
  /// directories and the `cwd` of a request, and gives the table entry of the fork.
  ///
  /// - Parameters:
  ///   - fixture: The fixture of the source session.
  ///   - cwd: The `cwd` of the request, or `nil` for the folder of the source.
  ///   - mcpServers: The MCP servers of the request, or `nil` for none.
  ///   - additionalDirectories: The additional directories of the request, or `nil` for none.
  /// - Returns: The entry of the fork.
  /// - Throws: The error of the request, or a failed requirement when the table does not hold
  ///   the fork.
  private static func forkEntry(
    of fixture: ScriptedPromptFixture, cwd: URL? = nil,
    mcpServers: [FoundationModelsACP.MCPServer]? = nil,
    additionalDirectories: [AbsolutePath]? = nil
  ) async throws -> ActiveSession {
    let response = try await fixture.harness.connection.forkSession(
      ForkSessionRequest(
        cwd: AbsolutePath(rawValue: (cwd ?? fixture.cwd).path), sessionId: fixture.sessionId,
        additionalDirectories: additionalDirectories, mcpServers: mcpServers))
    return try #require(await fixture.harness.agent.sessions[response.sessionId])
  }

  /// Forks the session of `fixture` through the session directory with no cut, as a client does
  /// through the `sessions` endpoint, and gives the table entry of the fork.
  ///
  /// - Parameters:
  ///   - fixture: The fixture of the source session.
  ///   - client: The client that asks for the fork.
  /// - Returns: The entry of the fork.
  /// - Throws: The refusal of the session directory, or a failed requirement when the table does
  ///   not hold the fork.
  private static func directoryForkEntry(of fixture: ScriptedPromptFixture, client: ConnectionId)
    async throws -> ActiveSession
  {
    let summary = try await fixture.harness.agent.sessionDirectory.fork(
      SessionForkRequest(
        sourceID: try #require(ULID(ulidString: fixture.sessionId.rawValue)),
        cut: .lastCompletedTurn, requestedByClient: client.rawValue,
        forker: .user(clientID: client.rawValue)))
    return try #require(
      await fixture.harness.agent.sessions[SessionId(rawValue: summary.id.description)])
  }

  /// Runs `body` while a `session/fork` request of `client` for the session of `fixture`, with
  /// the MCP servers ``requestServer``, waits for its launcher.
  ///
  /// - Parameters:
  ///   - fixture: The fixture of the source session.
  ///   - client: The connection of the waiting request.
  ///   - body: The work to run while the request waits.
  /// - Returns: The result of `body`.
  /// - Throws: Whatever `body` throws.
  private static func whileForkRequestWaits<Result: Sendable>(
    in fixture: ScriptedPromptFixture, client: ConnectionId,
    _ body: @Sendable () async throws -> Result
  ) async throws -> Result {
    let requested = RequestedFork(
      placement: SessionPlacement(
        workingDirectory: fixture.cwd, additionalRoots: [], userPresence: .interactive,
        clientMCPServers: [requestServer]),
      copiedHistory: SessionMergeEngine(), caller: client)
    return try await fixture.harness.agent.whileForkRequestWaits(requested, body).result
  }

  /// The retained history of a session of the agent of `fixture`.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - fixture: The fixture.
  /// - Returns: The history.
  /// - Throws: A failed requirement when the table does not hold the session.
  private static func history(of sessionId: SessionId, in fixture: ScriptedPromptFixture)
    async throws -> SessionMergeEngine
  {
    try #require(await fixture.harness.agent.sessions[sessionId]?.history)
  }

  /// The text of each user message of a history, in order.
  ///
  /// - Parameter history: The history.
  /// - Returns: The texts.
  private static func userTexts(of history: SessionMergeEngine) -> [String] {
    history.entries.compactMap { entry in
      guard case .userMessage(let message) = entry.kind else { return nil }
      return text(of: message.content)
    }
  }

  /// The text of each user message of a sequence of updates, in order.
  ///
  /// - Parameter updates: The updates.
  /// - Returns: The texts.
  private static func userTexts(of updates: [SessionUpdate]) -> [String] {
    userTexts(of: SessionMergeEngine(replaying: updates))
  }

  /// The text blocks of a content list, joined.
  ///
  /// - Parameter content: The content.
  /// - Returns: The text.
  private static func text(of content: [ContentBlock]) -> String {
    content.compactMap { block in
      guard case .text(let text) = block else { return nil }
      return text.text
    }.joined()
  }

  /// The id of the first agent message of a history.
  ///
  /// - Parameter history: The history.
  /// - Returns: The id.
  /// - Throws: A failed requirement when the history has no agent message.
  private static func firstAgentMessageId(of history: SessionMergeEngine) throws -> MessageId {
    try #require(
      history.entries.lazy.compactMap { entry -> MessageId? in
        guard case .agentMessage(let message) = entry.kind else { return nil }
        return message.messageId
      }.first)
  }

  /// The id of the user message with a text.
  ///
  /// - Parameters:
  ///   - text: The text of the message.
  ///   - history: The history.
  /// - Returns: The id.
  /// - Throws: A failed requirement when the history has no such message.
  private static func userMessageId(_ text: String, in history: SessionMergeEngine) throws
    -> MessageId
  {
    try #require(
      history.entries.lazy.compactMap { entry -> MessageId? in
        guard case .userMessage(let message) = entry.kind, Self.text(of: message.content) == text
        else { return nil }
        return message.messageId
      }.first)
  }

  /// The forks that the session directory of the agent of `fixture` holds.
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - includesRecorded: `true` (the default) for the live and the recorded forks, `false` for
  ///     the live forks only.
  /// - Returns: The summaries of the forks.
  /// - Throws: The error of the query.
  private static func forks(
    in fixture: ScriptedPromptFixture, includesRecorded: Bool = true
  ) async throws -> [SessionSummary] {
    try await fixture.harness.agent.sessionDirectory.sessions(
      matching: SessionQuery(kind: .fork, includesRecorded: includesRecorded))
  }

  /// Runs a prompt whose answer forks its session, and gives the fork that the call made.
  ///
  /// - Parameters:
  ///   - fixture: The fixture, after turn 1.
  ///   - prompt: The prompt whose answer forks: ``forkPrompt`` by default.
  /// - Returns: The summary of the fork.
  /// - Throws: Whatever the prompt or the query throws.
  private static func forkFromTheTool(
    on fixture: ScriptedPromptFixture, prompt: String = forkPrompt
  ) async throws -> SessionSummary {
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt, count: twoTurns)
    return try #require(try await forks(in: fixture).first)
  }

  /// A fixture over the script of the suite whose source session has one additional directory.
  ///
  /// - Parameters:
  ///   - directory: The additional directory of the source.
  ///   - name: The name of the test, for the directories.
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction throws.
  private static func makeFixtureWithDirectory(_ directory: URL, name: String) async throws
    -> ScriptedPromptFixture
  {
    let calls = ForkCallFiles()
    let fixture = try await ScriptedPromptFixture.make(
      script: try script(calls: calls), label: "\(label)-\(name)",
      additionalDirectories: [AbsolutePath(rawValue: directory.path)])
    try calls.write(for: fixture.sessionId)
    return fixture
  }

  /// Runs turn 1, then the prompt whose answer forks, and gives the id of the fork that the call
  /// made.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The id of the fork.
  /// - Throws: Whatever a prompt or the query throws.
  private static func toolForkAfterTurnOne(on fixture: ScriptedPromptFixture) async throws -> ULID
  {
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: firstPrompt)
    return try await forkFromTheTool(on: fixture).id
  }

  /// The recording folder of the source session of `fixture`, which holds the folder of each of
  /// its forks.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The folder.
  /// - Throws: A failed requirement when the table does not hold the source.
  private static func recordingFolder(of fixture: ScriptedPromptFixture) async throws -> URL {
    try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.transcriptDirectory)
  }

  /// The paths of the additional directories that the `index.md` record of a fork holds, as the
  /// file on disk holds them now.
  ///
  /// - Parameters:
  ///   - fork: The id of the fork.
  ///   - folder: The recording folder of the source of the fork.
  /// - Returns: The paths, in order.
  /// - Throws: The read error of a record, or a failed requirement when the folder holds no
  ///   record of the fork.
  private static func recordedDirectories(of fork: ULID, in folder: URL) throws -> [String] {
    let records = try RouterSessionDirectory.recordedSessions(in: folder)
    let record = try #require(records.first { $0.sessionId == fork })
    return record.additionalDirectories.map(\.path)
  }

  /// A source session whose agent end of the wire keeps the frame of ``heldText``.
  private struct HeldRecordSource {
    /// The fixture of the source, after turn 1.
    let fixture: ScriptedPromptFixture

    /// The agent end of the wire, which keeps the frame of ``heldText``.
    let holder: FrameHoldingTransport

    /// The hold of the answer of ``heldForkPrompt`` between ``heldText`` and the call.
    let hold: ScriptedHold

    /// The recording folder of the source, where the fork node of a tool fork is.
    let recordingFolder: URL

    /// The file that the script writes after the call that forks ended.
    let callEnded: URL
  }

  /// Makes a source session whose agent end of the wire keeps the frame of ``heldText``, and runs
  /// turn 1 in it.
  ///
  /// - Parameter name: The name of the test, for the directories.
  /// - Returns: The source.
  /// - Throws: Whatever the construction or the prompt throws, or a failed requirement when the
  ///   table does not hold the source.
  private static func makeHeldRecordSource(_ name: String) async throws -> HeldRecordSource {
    let wire = HarnessWire.makeInMemory()
    let holder = FrameHoldingTransport(
      wrapping: wire.agentEnd, holdingFirstFrameContaining: heldText)
    let hold = ScriptedHold()
    let calls = ForkCallFiles()
    let forkHere = ForkHereTool()
    let fixture = try await ScriptedPromptFixture.make(
      script: try script(holding: hold, calls: calls), label: "\(label)-\(name)",
      hostTools: [forkHere], wire: wire.replacingAgentEnd(with: holder))
    forkHere.use(fixture.harness.agent)
    try calls.write(for: fixture.sessionId)
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: firstPrompt)
    let folder = try #require(
      await fixture.harness.agent.sessions[fixture.sessionId]?.transcriptDirectory)
    return HeldRecordSource(
      fixture: fixture, holder: holder, hold: hold, recordingFolder: folder,
      callEnded: calls.callEnded)
  }

  /// Runs a prompt with a held record in `source`: waits until the wire keeps the frame of ``heldText``,
  /// lets the answer go on to its call, runs `whileHeld`, lets the frame go, and waits until the
  /// prompt ends.
  ///
  /// - Parameters:
  ///   - source: The source.
  ///   - prompt: The prompt: ``heldForkPrompt`` by default.
  ///   - whileHeld: The work of the test while the wire keeps the frame.
  /// - Throws: Whatever the prompt, `whileHeld` or a wait throws.
  private static func runHeldForkPrompt(
    on source: HeldRecordSource, prompt: String = heldForkPrompt,
    whileHeld: () async throws -> Void
  ) async throws {
    try await ScriptedPromptFixture.runPrompt(on: source.fixture, text: prompt, count: twoTurns) {
      defer {
        source.hold.release()
        source.holder.release()
      }
      await source.holder.waitUntilHolding()
      source.hold.release()
      try await whileHeld()
    }
  }

  /// Gives the session directory of the agent of `fixture` a launcher that builds each fork as the
  /// agent does, and tells when the build ended (``ForkLaunchWatch``).
  ///
  /// - Parameters:
  ///   - fixture: The fixture.
  ///   - start: A gate that the build waits for, or `nil` for a build that starts at once.
  /// - Returns: The launcher.
  private static func useForkLaunchWatch(
    in fixture: ScriptedPromptFixture, startingWhen start: WatchedValue<Bool>? = nil
  ) async -> ForkLaunchWatch {
    let launcher = ForkLaunchWatch(agent: fixture.harness.agent, startingWhen: start)
    await fixture.harness.agent.sessionDirectory.use(launcher: launcher)
    return launcher
  }

  /// The names of the fork folders in a recording folder: each folder whose name is a session
  /// id. The fork records in the folder of its source, under its own id.
  ///
  /// - Parameter folder: The recording folder of the source.
  /// - Returns: The names, or none when the folder cannot be listed.
  private static func forkFolderNames(in folder: URL) -> Set<String> {
    let children =
      (try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
    let folders = children.filter { child in
      (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
    return Set(folders.map(\.lastPathComponent).filter { ULID(ulidString: $0) != nil })
  }

  /// Waits until the recording folder of the source holds a fork folder, and fails when the
  /// launcher or the call that forks ends first. The launcher builds the fork, and so makes its
  /// folder, only after the composition of the fork. A launcher that ends with no folder seen (a
  /// composition error, or a build that throws and removes its folder) ends the wait. A call that
  /// the model gets a refusal for never starts the launcher: the script writes
  /// ``HeldRecordSource/callEnded`` after the call, which ends the wait too. So the wait always
  /// ends. The folder waits watch with a kernel event source, so they use no clock and no poll.
  ///
  /// - Parameters:
  ///   - source: The source.
  ///   - launcher: The launcher of the directory.
  /// - Throws: A failed requirement when the launcher or the call ended before the folder came,
  ///   ``ConditionWaitCancelled`` when the test is cancelled first, or `CocoaError` when a folder
  ///   cannot be opened.
  private static func waitForForkFolder(
    of source: HeldRecordSource, builtBy launcher: ForkLaunchWatch
  ) async throws {
    let folder = source.recordingFolder
    let callEnded = source.callEnded
    let folderCameFirst = try await withThrowingTaskGroup(of: Bool.self) { group in
      group.addTask {
        try await FileWriteWatch.wait(on: folder, for: "a fork folder in the recording folder") {
          !forkFolderNames(in: folder).isEmpty
        }
        return true
      }
      group.addTask {
        _ = try await launcher.hasEnded.wait(for: "the end of the fork launch") { $0 }
        return false
      }
      group.addTask {
        try await FileWriteWatch.wait(
          on: callEnded.deletingLastPathComponent(), for: "the end of the call that forks"
        ) {
          FileManager.default.fileExists(atPath: callEnded.path)
        }
        return false
      }
      defer { group.cancelAll() }
      return try await group.next() ?? false
    }
    try #require(folderCameFirst, "the launcher or the call ended before the fork folder came")
  }

  /// Waits until the session directory removed the fork node of a build that threw.
  ///
  /// The launcher ends its build (``ForkLaunchWatch/hasEnded``) before the session directory
  /// removes the recording node of the refused fork, and a cancel does not make the answer wait
  /// for its tool bodies. So the end of the prompt and the end of the build are no sign that the
  /// node is gone (card ^fa9fpa1). The wait watches the recording folder with a kernel event
  /// source and ends when no fork folder is in it. A build that returned a fork never gets its
  /// node removed, so the wait does not start: the test then reads the fork that stays and fails.
  ///
  /// - Parameters:
  ///   - source: The source.
  ///   - launcher: The launcher of the directory, whose build ended.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first, or `CocoaError` when
  ///   the folder cannot be opened.
  private static func waitForForkNodeRemoval(
    of source: HeldRecordSource, after launcher: ForkLaunchWatch
  ) async throws {
    guard !launcher.hasReturned.value else {
      return
    }
    let folder = source.recordingFolder
    try await FileWriteWatch.wait(on: folder, for: "the removal of the fork folder") {
      forkFolderNames(in: folder).isEmpty
    }
  }

  /// Stops the work of the source with `session/cancel`, and waits until the stop took effect: the
  /// task of each tool call of the stopped answer, and so the task of a tool fork, is cancelled.
  ///
  /// The agent sends `cancelAll()` before its handler returns. That call returns at once, and the
  /// session runs the stop later, in the order of its signals. So the wait sends one more signal,
  /// the cancel of a mail id that names no mail, which changes nothing, and waits for its terminal
  /// event. The session runs its signals one at a time, so that event comes after the stop of the
  /// answer, which cancels the model call and each tool call in it. The event always comes, also
  /// when a tool call ignores the cancel.
  ///
  /// - Parameter source: The source.
  /// - Throws: A failed requirement when the table does not hold the source, or the error of the
  ///   wait for the terminal event.
  private static func cancelWork(of source: HeldRecordSource) async throws {
    let agent = source.fixture.harness.agent
    await agent.sessionCancel(CancelSessionNotification(sessionId: source.fixture.sessionId))
    let session = try #require(await agent.sessions[source.fixture.sessionId]).session
    _ = try await session.awaitTerminal(of: session.cancel(MailID()))
  }

  /// The text of each tool output of the transcript of a Router session, in order.
  ///
  /// - Parameter transcript: The transcript.
  /// - Returns: The texts.
  private static func toolOutputTexts(of transcript: Transcript) -> [String] {
    transcript.compactMap { entry in
      guard case .toolOutput(let output) = entry else { return nil }
      return output.segments.map(AgentsToolTests.segmentText).joined()
    }
  }

  /// The agent text of the updates of one session.
  ///
  /// - Parameters:
  ///   - sessionId: The session.
  ///   - updates: The updates that the client got.
  /// - Returns: The text of the agent message chunks of the session, in order.
  private static func agentChunkTexts(
    of sessionId: SessionId, in updates: [UpdateSessionNotification]
  ) -> [String] {
    ScriptedPromptFixture.agentChunkTexts(in: updates.filter { $0.sessionId == sessionId })
  }

  /// Resumes a session of the agent of `fixture` over the connection of `fixture`, with the
  /// replay from the start.
  ///
  /// - Parameters:
  ///   - sessionId: The session to resume.
  ///   - fixture: The fixture.
  /// - Returns: The updates of the session that the client got after the request, in order.
  /// - Throws: The error of the resume.
  private static func resume(_ sessionId: SessionId, in fixture: ScriptedPromptFixture)
    async throws -> [SessionUpdate]
  {
    let countBefore = await fixture.collector.updates.count
    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: sessionId,
        replayFrom: .start(ReplayFromStart())))
    return await fixture.collector.updates.dropFirst(countBefore)
      .filter { $0.sessionId == sessionId }.map(\.update)
  }

  /// The mails of the three turns of the sample history with a compaction.
  private static let compactedTurnMails = [MailID(), MailID(), MailID()]

  /// A history of three turns with a completed compaction after turn 2. The answer of turn 3 has
  /// no end, so it runs when the state of the source says so.
  private static var compactedHistory: SessionMergeEngine {
    let mails = compactedTurnMails
    func turn(_ index: Int, answer: String?) -> [SessionUpdate] {
      let mail = mails[index]
      let prompt = SessionUpdate.userMessage(
        UserMessage(
          messageId: MessageId(rawValue: mail.description),
          content: .value([.text(TextContent(text: "\(index)"))])))
      let delivered = MailDeliveryRecord.delivered(mail: mail, batch: mail, answer: mail).update
      guard let answer else { return [prompt, delivered] }
      return [
        prompt, delivered,
        .agentMessageChunk(
          ContentChunk(
            content: .text(TextContent(text: answer)), messageId: MessageId(rawValue: answer))),
        MailDeliveryRecord.answerEnded(answer: mail).update,
      ]
    }
    let compaction = SessionUpdate.compactionUpdate(
      CompactionUpdate(compactionId: CompactionId(rawValue: "c1"), status: .completed))
    return SessionMergeEngine(
      replaying: turn(0, answer: "a") + turn(1, answer: "b") + [compaction]
        + turn(2, answer: nil))
  }

  /// The refusal of a cut that the session directory found out of range, in the sample history
  /// with a compaction.
  ///
  /// - Parameters:
  ///   - point: The point of the cut.
  ///   - runsTurn: Whether the source runs a turn.
  /// - Returns: The text of the refusal.
  private static func outOfRangeText(of point: SessionForkPoint, runsTurn: Bool = false)
    -> String
  {
    RequestError.forkCutOutOfRange(
      point,
      in: ForkSourceHistory(
        history: compactedHistory, recipients: [sampleSessionId], runsTurn: runsTurn),
      id: sampleSessionId
    ).message
  }

  // MARK: - The capability

  /// `initialize` announces `fork` with `_meta.sah.forkCut = true`.
  @Test func initializeAnnouncesForkWithTheCutFlag() {
    #expect(
      SAH.ForkCut.isAdvertised(by: RoutedACPAgent.advertisedCapabilities(in: .open).session?.fork))
  }

  // MARK: - The cut

  /// With no cut, a fork of a session with two completed turns and one running turn has the two
  /// completed turns.
  @Test func noCutForksTheTwoCompletedTurns() async throws {
    let hold = ScriptedHold()
    let fixture = try await Self.makeFixture("no-cut", holding: hold)
    defer { hold.release() }
    try await Self.runTwoTurns(on: fixture)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.thirdPrompt))
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the partial answer of turn 3"
    ) { ScriptedPromptFixture.agentChunkTexts(in: $0).contains(Self.thirdPartialText) }

    let fork = try await Self.fork(fixture)

    #expect(
      Self.userTexts(of: try await Self.history(of: fork.sessionId, in: fixture))
        == [Self.firstPrompt, Self.secondPrompt])
  }

  /// The running turn of the source goes on after a fork with no cut.
  @Test func theRunningTurnContinuesInTheSource() async throws {
    let hold = ScriptedHold()
    let fixture = try await Self.makeFixture("running", holding: hold)
    try await Self.runTwoTurns(on: fixture)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.thirdPrompt))
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the partial answer of turn 3"
    ) { ScriptedPromptFixture.agentChunkTexts(in: $0).contains(Self.thirdPartialText) }
    _ = try await Self.fork(fixture)

    hold.release()
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the final answer of turn 3"
    ) { ScriptedPromptFixture.agentChunkTexts(in: $0).contains(Self.thirdFinalText) }

    #expect(
      updates.contains { notification in
        guard notification.sessionId == fixture.sessionId,
          case .agentMessageChunk(let chunk) = notification.update,
          case .text(let text) = chunk.content
        else { return false }
        return text.text == Self.thirdFinalText
      })
  }

  /// A cut after the agent message of turn 1 forks turn 1 only.
  @Test func aCutAfterTheAgentMessageOfTurnOneForksTurnOne()
    async throws
  {
    let fixture = try await Self.makeFixture("after")
    try await Self.runTwoTurns(on: fixture)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)

    let fork = try await Self.fork(
      fixture, cutting: (try Self.firstAgentMessageId(of: source), .after))

    #expect(
      Self.userTexts(of: try await Self.history(of: fork.sessionId, in: fixture))
        == [Self.firstPrompt])
  }

  /// A cut before the user message of turn 2 forks turn 1 only.
  @Test func aCutBeforeTheUserMessageOfTurnTwoForksTurnOne()
    async throws
  {
    let fixture = try await Self.makeFixture("before")
    try await Self.runTwoTurns(on: fixture)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)
    let messageId = try Self.userMessageId(Self.secondPrompt, in: source)

    let fork = try await Self.fork(fixture, cutting: (messageId, .before))

    #expect(
      Self.userTexts(of: try await Self.history(of: fork.sessionId, in: fixture))
        == [Self.firstPrompt])
  }

  /// A cut on a message id that the source does not hold makes no fork.
  @Test func anUnknownMessageIdMakesNoFork() async throws {
    let fixture = try await Self.makeFixture("unknown")
    try await Self.runTwoTurns(on: fixture)

    _ = await #expect(throws: RequestError.self) {
      _ = try await Self.fork(fixture, cutting: (Self.unknownMessageId, .after))
    }

    #expect(try await Self.forks(in: fixture).isEmpty)
  }

  /// A cut in the turns that a compaction folded gets the text of a compacted part.
  @Test func aCutInTheCompactedTurnsGetsTheCompactedText() {
    #expect(
      Self.outOfRangeText(of: .beforeTurn(Self.secondTurn))
        == RequestError.compactedForkCutText)
  }

  /// A cut on a turn that does not exist gets a text that is not the text of a compacted part.
  @Test func aCutOnAMissingTurnGetsTheMissingTurnText() {
    #expect(
      Self.outOfRangeText(of: .afterTurn(Self.missingTurn)) == RequestError.missingForkTurnText)
  }

  /// A cut after the turn that runs gets the text of a running turn.
  @Test func aCutAfterTheRunningTurnGetsTheRunningTurnText() {
    #expect(
      Self.outOfRangeText(of: .afterTurn(Self.thirdTurn), runsTurn: true)
        == RequestError.runningForkTurnText)
  }

  // MARK: - The turn count of the session directory

  /// An action command between two prompts is no turn: a cut after the answer to the second
  /// prompt forks both prompts and the action command, as the session directory counts two turns.
  @Test func anActionCommandBetweenTwoPromptsIsNoTurnOfTheFork()
    async throws
  {
    let fixture = try await Self.makeFixture("action")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.helpCommand, count: 2)
    try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: Self.secondPrompt, count: Self.threeTurns)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)

    let fork = try await Self.fork(
      fixture, cutting: (try Self.agentMessageId(Self.secondText, in: source), .after))

    #expect(
      Self.userTexts(of: try await Self.history(of: fork.sessionId, in: fixture))
        == [Self.firstPrompt, Self.helpCommand, Self.secondPrompt])
  }

  /// A cut before the second message of a batch of the session directory forks the same
  /// messages in the ACP copy and in the Router journal of the fork: the turns before the batch.
  @Test func aCutOnTheSecondMessageOfABatchCopiesTheRouterFork()
    async throws
  {
    let hold = ScriptedHold()
    let fixture = try await Self.makeFixture("batch", holding: hold)
    defer { hold.release() }
    try await Self.runBatch(on: fixture, holding: hold)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)

    let fork = try await Self.fork(
      fixture, cutting: (try Self.sessionMessageId(Self.secondNote, in: source), .before))

    let copied = try await Self.copiedMessages(of: fork.sessionId, in: fixture)
    let forked = try await Self.routerMessages(of: fork.sessionId, in: fixture)

    #expect(copied == forked)
  }

  /// A cut before the second message of a batch of the session directory keeps no message of the
  /// batch.
  @Test func aCutOnTheSecondMessageOfABatchKeepsNoMessageOfTheBatch()
    async throws
  {
    let hold = ScriptedHold()
    let fixture = try await Self.makeFixture("batch-turns", holding: hold)
    defer { hold.release() }
    try await Self.runBatch(on: fixture, holding: hold)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)

    let fork = try await Self.fork(
      fixture, cutting: (try Self.sessionMessageId(Self.secondNote, in: source), .before))

    let copied = try await Self.copiedMessages(of: fork.sessionId, in: fixture)

    #expect(copied.prompts == [Self.firstPrompt, Self.secondPrompt, Self.thirdPrompt])
  }

  /// With no cut, a fork while the answer to the result of a background run runs has the last
  /// completed turn, in the ACP copy and in the Router journal of the fork.
  @Test func noCutWhileARunResultRunsForksTheLastCompletedTurn()
    async throws
  {
    let hold = ScriptedHold()
    defer { hold.release() }
    let fixture = try await Self.runResultAnswerRuns("run-result", holding: hold)

    let fork = try await Self.fork(fixture)
    let copied = try await Self.copiedMessages(of: fork.sessionId, in: fixture)

    #expect(copied == ForkMessages(prompts: [Self.runPrompt], agentText: Self.runStartedText))
  }

  /// With no cut, a fork while the answer to the result of a background run runs has the same
  /// messages in the ACP copy and in the Router journal of the fork.
  @Test func noCutWhileARunResultRunsCopiesTheRouterFork()
    async throws
  {
    let hold = ScriptedHold()
    defer { hold.release() }
    let fixture = try await Self.runResultAnswerRuns("run-result-router", holding: hold)

    let fork = try await Self.fork(fixture)
    let copied = try await Self.copiedMessages(of: fork.sessionId, in: fixture)
    let forked = try await Self.routerMessages(of: fork.sessionId, in: fixture)

    #expect(copied == forked)
  }

  // MARK: - The fork

  /// A tool that ran in the source runs in the fork, and the client gets no permission request.
  @Test func aToolOfTheSourceRunsInTheForkWithNoPermissionRequest()
    async throws
  {
    let fixture = try await Self.makeFixture("tool")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.toolPrompt)
    let fork = try await Self.fork(fixture)

    try await ScriptedPromptFixture.runPrompt(
      AgentClientHarness.makePromptRequest(sessionId: fork.sessionId, text: Self.toolPrompt),
      through: fixture.harness, count: Self.twoTurns)

    let recorder = try #require(fixture.harness.elicitations)
    #expect(await recorder.permissions.isEmpty)
  }

  /// A `session/resume` of a fork replays the copied turns.
  @Test func aResumeOfTheForkReplaysTheCopiedTurns() async throws {
    let fixture = try await Self.makeFixture("resume")
    try await Self.runTwoTurns(on: fixture)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)
    let fork = try await Self.fork(
      fixture, cutting: (try Self.firstAgentMessageId(of: source), .after))

    let replayed = try await Self.resume(fork.sessionId, in: fixture)

    #expect(Self.userTexts(of: replayed) == [Self.firstPrompt])
  }

  /// A `session/resume` of a fork with a cut before the first user message replays no
  /// message of the source: the fork copied no turn.
  @Test func aResumeOfAForkBeforeTheFirstTurnReplaysNoTurn()
    async throws
  {
    let fixture = try await Self.makeFixture("resume-empty")
    try await Self.runTwoTurns(on: fixture)
    let source = try await Self.history(of: fixture.sessionId, in: fixture)
    let fork = try await Self.fork(
      fixture, cutting: (try Self.userMessageId(Self.firstPrompt, in: source), .before))

    let replayed = try await Self.resume(fork.sessionId, in: fixture)

    #expect(Self.userTexts(of: replayed).isEmpty)
  }

  /// With no history file, the agent cannot find the cut of a fork whose source left out no
  /// tool call, so it copies no entry of the source: the fork never shows the whole source.
  @Test func aForkThatLeftOutNoToolCallHasNoKnownEnd() {
    #expect(Self.compactedHistory.forkEnd(keepingToolCalls: []) == nil)
  }

  /// A model slot switch of a source moves the fork that the agent holds onto the new slot. The
  /// restore of the source does not move a live fork, so the agent restores the fork by its id.
  @Test func aModelSlotSwitchOfTheSourceMovesItsFork() async throws {
    let fixture = try await Self.makeFixture("source-slot")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let fork = try await Self.fork(fixture)

    _ = try await fixture.harness.connection.setSessionConfigOption(
      SetSessionConfigOptionRequest(
        configId: ConfigOptions.modelOptionId, sessionId: fixture.sessionId,
        value: .id(SessionConfigValueId(rawValue: ModelSlot.flash.rawValue))))

    #expect(await fixture.harness.agent.sessions[fork.sessionId]?.selectedSlot == .flash)
  }

  /// A model slot switch of a fork restores the fork from the recording root, and the fork
  /// works on the new slot.
  @Test func aModelSlotSwitchOfTheForkSelectsTheNewSlot() async throws {
    let fixture = try await Self.makeFixture("slot")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let fork = try await Self.fork(fixture)

    _ = try await fixture.harness.connection.setSessionConfigOption(
      SetSessionConfigOptionRequest(
        configId: ConfigOptions.modelOptionId, sessionId: fork.sessionId,
        value: .id(SessionConfigValueId(rawValue: ModelSlot.flash.rawValue))))

    #expect(await fixture.harness.agent.sessions[fork.sessionId]?.selectedSlot == .flash)
  }

  /// A fork request with no MCP servers gives the fork no MCP servers of a client, also when
  /// the source has some (ACP: omitted and `[]` mean none).
  @Test func aForkWithNoMCPServersGetsNoServers() async throws {
    let fixture = try await ScriptedPromptFixture.make(
      script: try Self.script(), label: "\(Self.label)-source-servers",
      mcpServers: [Self.sourceServer])

    let fork = try await Self.forkEntry(of: fixture)

    #expect(fork.clientMCPServers.isEmpty)
  }

  /// A fork request with MCP servers gives the fork the MCP servers of the request.
  @Test func aForkWithMCPServersGetsTheServersOfTheRequest()
    async throws
  {
    let fixture = try await ScriptedPromptFixture.make(
      script: try Self.script(), label: "\(Self.label)-request-servers")

    let fork = try await Self.forkEntry(of: fixture, mcpServers: [Self.sourceServer])

    #expect(fork.clientMCPServers == [Self.sourceServer])
  }

  /// A fork request with no additional directories gives the fork no additional directories,
  /// also when the source has some (ACP: omitted or empty activates no additional roots).
  @Test func aForkWithNoDirectoriesGetsNoDirectories() async throws {
    let directory = makeResolvedDirectory(label: "\(Self.label)-source-root")
    let fixture = try await ScriptedPromptFixture.make(
      script: try Self.script(), label: "\(Self.label)-source-roots",
      additionalDirectories: [AbsolutePath(rawValue: directory.path)])

    let fork = try await Self.forkEntry(of: fixture)

    #expect(fork.additionalRoots.isEmpty)
  }

  /// A fork request with additional directories gives the fork the directories of the request.
  @Test func aForkWithDirectoriesGetsTheDirectoriesOfTheRequest()
    async throws
  {
    let sourceDirectory = makeResolvedDirectory(label: "\(Self.label)-source-root")
    let requestDirectory = makeResolvedDirectory(label: "\(Self.label)-request-root")
    let fixture = try await ScriptedPromptFixture.make(
      script: try Self.script(), label: "\(Self.label)-request-roots",
      additionalDirectories: [AbsolutePath(rawValue: sourceDirectory.path)])

    let fork = try await Self.forkEntry(
      of: fixture, additionalDirectories: [AbsolutePath(rawValue: requestDirectory.path)])

    #expect(fork.additionalRoots.map(\.path) == [requestDirectory.path])
  }

  /// A `session/fork` request that waits for its launcher, and a fork that the same client asks
  /// for through the `sessions` endpoint of the same source at the same time, each get their own
  /// surface: the request its MCP servers, and the endpoint fork the MCP servers of the source.
  @Test func aSessionForkAndAnEndpointForkOfOneClientGetTheirOwnSurfaces()
    async throws
  {
    let fixture = try await ScriptedPromptFixture.make(
      script: try Self.script(), label: "\(Self.label)-endpoint-fork",
      mcpServers: [Self.sourceServer])
    let client = ConnectionId.direct

    let servers = try await Self.whileForkRequestWaits(in: fixture, client: client) {
      // The endpoint fork runs in a task of its own, as a request of the `sessions` endpoint does.
      let endpointFork = try await Task.detached {
        try await Self.directoryForkEntry(of: fixture, client: client)
      }.value
      let requestedFork = try await Self.directoryForkEntry(of: fixture, client: client)
      return [endpointFork.clientMCPServers, requestedFork.clientMCPServers]
    }

    #expect(servers == [[Self.sourceServer], [Self.requestServer]])
  }

  /// A fork request with a `cwd` that is not the folder of the source is invalid params.
  @Test func aForkInAnotherFolderIsInvalidParams() async throws {
    let fixture = try await Self.makeFixture("other-folder")
    let other = makeResolvedDirectory(label: "\(Self.label)-other-folder")

    let refusal = await #expect(throws: RequestError.self) {
      _ = try await Self.forkEntry(of: fixture, cwd: other)
    }

    #expect(refusal?.code == .invalidParams)
  }

  // MARK: - The tool

  /// A `graphql` fork of the session of the call gives a fork with the completed turns of the
  /// source. The mutation cuts at the last completed turn, so the model of the fork does not know
  /// the turn of the call, and the history of the fork does not show it.
  @Test func aGraphQLForkOfTheCallingSessionCopiesTheCompletedTurns() async throws {
    let fixture = try await Self.makeFixture("tool-fork")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let fork = try await Self.forkFromTheTool(on: fixture).id
    let forkId = SessionId(rawValue: fork.description)

    let history = try await Self.history(of: forkId, in: fixture)
    let model = try await Self.routerMessages(of: forkId, in: fixture)

    #expect(Self.userTexts(of: history) == [Self.firstPrompt])
    #expect(model.prompts == [Self.firstPrompt])
  }

  /// A `graphql` fork after an other tool call of the same turn gives a fork with the completed
  /// turns only. The Router settles the source transcript after that call, so the source then
  /// shows the running turn, which the fork does not have.
  @Test func aGraphQLForkAfterAToolCallOfTheTurnCopiesTheCompletedTurns() async throws {
    let fixture = try await Self.makeFixture("tool-then-fork")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let fork = try await Self.forkFromTheTool(on: fixture, prompt: Self.toolThenForkPrompt).id

    let history = try await Self.history(of: SessionId(rawValue: fork.description), in: fixture)

    #expect(Self.userTexts(of: history) == [Self.firstPrompt])
  }

  /// A fork of a session that runs no turn, with no `session/fork` request, as a client makes it
  /// through the `sessions` endpoint, gives a fork with each turn of the source: its model knows
  /// them all.
  @Test func aDirectoryForkOfAnIdleSessionCopiesItsTurns() async throws {
    let fixture = try await Self.makeFixture("idle-directory-fork")
    try await Self.runTwoTurns(on: fixture)

    let fork = try await Self.directoryForkEntry(of: fixture, client: .direct)

    #expect(
      Self.userTexts(of: fork.history) == [Self.firstPrompt, Self.secondPrompt])
  }

  /// A fork at the calling tool call (`SessionForkCut.callingToolCall`) gives a fork with the
  /// history up to the call: the prompt of the call, and no tool call.
  @Test func aForkAtTheCallingCallForksTheHistoryUpToTheCall() async throws {
    let fixture = try await Self.makeFixture("at-call-fork")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let summary = try await Self.forkFromTheTool(on: fixture, prompt: Self.forkAtCallPrompt)
    let forkId = SessionId(rawValue: summary.id.description)
    let live = try #require(fixture.harness.agent.sessionDirectory.session(id: summary.id))

    let history = try await Self.history(of: forkId, in: fixture)
    let transcript = Array(await live.transcript)

    #expect(Self.userTexts(of: history) == [Self.firstPrompt, Self.forkAtCallPrompt])
    #expect(
      !transcript.contains { entry in
        guard case .toolCalls = entry else { return false }
        return true
      })
  }

  /// A `session/resume` of a fork that a `graphql` call made replays the user messages of the
  /// completed turns.
  @Test func aResumeOfAToolForkReplaysTheCompletedTurns()
    async throws
  {
    let fixture = try await Self.makeFixture("tool-resume")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let summary = try await Self.forkFromTheTool(on: fixture)

    let replayed = try await Self.resume(SessionId(rawValue: summary.id.description), in: fixture)

    #expect(Self.userTexts(of: replayed) == [Self.firstPrompt])
  }

  /// The first prompt of a fork that a `graphql` call made runs on the surface that the agent gave
  /// the fork, and the agent holds the fork from its start. Thus a `session/resume` of the fork
  /// while the prompt runs takes the live fork, and the prompt ends with its answer.
  ///
  /// The source is the parent of the fork, so the source has work until the first prompt of the
  /// fork ends (Router ^zq9dm8z): the test resumes the fork and releases its prompt while the
  /// prompt of the source runs, and only then waits for the turns of the source.
  @Test func theFirstPromptOfAToolForkEndsAfterAResumeOfTheFork()
    async throws
  {
    let hold = ScriptedHold()
    let fixture = try await Self.makeFixture("tool-first-prompt", holding: hold)
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    var forkId = SessionId(rawValue: "")
    try await ScriptedPromptFixture.runPrompt(
      on: fixture, text: Self.forkWithPromptPrompt, count: Self.twoTurns
    ) {
      await TestWait.yieldUntil("the fork of the tool call exists") {
        (try? await Self.forks(in: fixture).first) != nil
      }
      let summary = try #require(try await Self.forks(in: fixture).first)
      forkId = SessionId(rawValue: summary.id.description)
      _ = try await Self.resume(forkId, in: fixture)
      hold.release()
    }
    let fork = forkId
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the answer to the first prompt of the fork"
    ) { Self.agentChunkTexts(of: fork, in: $0).contains(Self.forkAnswerText) }

    #expect(
      try await Self.history(of: fork, in: fixture).entries.contains { entry in
        guard case .agentMessage(let message) = entry.kind else { return false }
        return Self.text(of: message.content) == Self.forkAnswerText
      })
  }

  /// A cold `session/resume` of the source of a fork that a `graphql` call made does not make a
  /// second live fork: the fork that the agent holds stays the live fork of the session
  /// directory.
  @Test func aColdResumeOfTheSourceKeepsTheHeldToolFork() async throws {
    let fixture = try await Self.makeFixture("tool-cold-source")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let summary = try await Self.forkFromTheTool(on: fixture)
    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    _ = try await Self.resume(fixture.sessionId, in: fixture)
    let held = try #require(
      await fixture.harness.agent.sessions[SessionId(rawValue: summary.id.description)]?.session)
    let live = try #require(fixture.harness.agent.sessionDirectory.session(id: summary.id))

    #expect((held as AnyObject) === (live as AnyObject))
  }

  // MARK: - The additional directories of the record of a fork

  /// The `index.md` record of a fork that a `graphql` call made holds the additional directories
  /// of its source.
  @Test func theRecordOfAToolForkHasTheDirectoriesOfTheSource()
    async throws
  {
    let directory = makeResolvedDirectory(label: "\(Self.label)-tool-record-root")
    let fixture = try await Self.makeFixtureWithDirectory(directory, name: "tool-record")
    let fork = try await Self.toolForkAfterTurnOne(on: fixture)

    let recorded = try await Self.recordedDirectories(
      of: fork, in: Self.recordingFolder(of: fixture))

    #expect(recorded == [directory.path])
  }

  /// The `index.md` record of a fork that a client asks for through the `sessions` endpoint
  /// holds the additional directories of its source.
  @Test func theRecordOfAnEndpointForkHasTheDirectoriesOfTheSource()
    async throws
  {
    let directory = makeResolvedDirectory(label: "\(Self.label)-endpoint-record-root")
    let fixture = try await Self.makeFixtureWithDirectory(directory, name: "endpoint-record")
    let fork = try await Self.directoryForkEntry(of: fixture, client: .direct)

    let recorded = try await Self.recordedDirectories(
      of: fork.session.id, in: Self.recordingFolder(of: fixture))

    #expect(recorded == [directory.path])
  }

  /// The `index.md` record of a `session/fork` fork holds the additional directories of the
  /// request, not those of the source.
  @Test func theRecordOfASessionForkHasTheDirectoriesOfTheRequest()
    async throws
  {
    let sourceDirectory = makeResolvedDirectory(label: "\(Self.label)-record-source-root")
    let requestDirectory = makeResolvedDirectory(label: "\(Self.label)-record-request-root")
    let fixture = try await Self.makeFixtureWithDirectory(sourceDirectory, name: "request-record")
    let fork = try await Self.forkEntry(
      of: fixture, additionalDirectories: [AbsolutePath(rawValue: requestDirectory.path)])

    let recorded = try await Self.recordedDirectories(
      of: fork.session.id, in: Self.recordingFolder(of: fixture))

    #expect(recorded == [requestDirectory.path])
  }

  /// The `index.md` record of a `session/fork` fork whose request omits the additional
  /// directories holds none, also when the source has some (ACP: omitted gives none).
  @Test func theRecordOfASessionForkWithNoDirectoriesHasNone()
    async throws
  {
    let directory = makeResolvedDirectory(label: "\(Self.label)-omitted-record-root")
    let fixture = try await Self.makeFixtureWithDirectory(directory, name: "omitted-record")
    let fork = try await Self.forkEntry(of: fixture)

    let recorded = try await Self.recordedDirectories(
      of: fork.session.id, in: Self.recordingFolder(of: fixture))

    #expect(recorded.isEmpty)
  }

  /// The `index.md` record of a fork that a `graphql` call made keeps the additional directories
  /// of its source after a restart: the first agent closes, and a second agent over the same
  /// folder resumes the source cold.
  @Test func theRecordOfAToolForkKeepsTheDirectoriesAfterARestart()
    async throws
  {
    let directory = makeResolvedDirectory(label: "\(Self.label)-restart-record-root")
    let fixture = try await Self.makeFixtureWithDirectory(directory, name: "restart-record")
    let fork = try await Self.toolForkAfterTurnOne(on: fixture)
    let folder = try await Self.recordingFolder(of: fixture)

    let recorded = try await fixture.closeAndResume { cwd in
      try await ScriptedPromptFixture.make(
        script: try Self.script(), label: "\(Self.label)-restart-record-second",
        workingDirectory: cwd, additionalDirectories: [AbsolutePath(rawValue: directory.path)])
    } read: { _, _ in
      try Self.recordedDirectories(of: fork, in: folder)
    }

    #expect(recorded == [directory.path])
  }

  // MARK: - The late record of the calling tool call

  /// A `graphql` fork that was made while the record of its calling tool call was late copies the
  /// completed turns. The wire keeps the frame of the text before the call until the launcher
  /// built the fork node, so the projector of the source records the call only then.
  @Test func aToolForkWhoseCallRecordIsLateCopiesTheCompletedTurns()
    async throws
  {
    let source = try await Self.makeHeldRecordSource("tool-late-record")
    let launcher = await Self.useForkLaunchWatch(in: source.fixture)
    try await Self.runHeldForkPrompt(on: source) {
      try await Self.waitForForkFolder(of: source, builtBy: launcher)
    }
    let fork = try #require(try await Self.forks(in: source.fixture).first)

    let history = try await Self.history(
      of: SessionId(rawValue: fork.id.description), in: source.fixture)

    #expect(Self.userTexts(of: history) == [Self.firstPrompt])
  }

  /// A fork at the calling tool call that was made while the record of that call was late copies
  /// the turns before the call.
  @Test func aForkAtTheCallWhoseRecordIsLateCopiesTheTurnsBeforeTheCall()
    async throws
  {
    let source = try await Self.makeHeldRecordSource("at-call-late-record")
    let launcher = await Self.useForkLaunchWatch(in: source.fixture)
    try await Self.runHeldForkPrompt(on: source, prompt: Self.heldForkAtCallPrompt) {
      try await Self.waitForForkFolder(of: source, builtBy: launcher)
    }
    let fork = try #require(try await Self.forks(in: source.fixture).first)

    let history = try await Self.history(
      of: SessionId(rawValue: fork.id.description), in: source.fixture)

    #expect(Self.userTexts(of: history) == [Self.firstPrompt, Self.heldForkAtCallPrompt])
  }

  /// A cancel of the source ends the wait of a `graphql` fork for the record of its source,
  /// while the wire still keeps the frame before the call. The session directory then removes the
  /// fork node and registers no fork.
  @Test func aCancelEndsTheWaitOfAToolForkForItsCallRecord() async throws {
    try await Self.expectCancelEndsTheWait("tool-cancelled-wait", prompt: Self.heldForkPrompt)
  }

  /// A tool fork whose task was cancelled registers no fork, also when the record of its call is
  /// in the history of the source when the build looks for it (card ^fa9fpa1). The launcher
  /// waits for the record only when the history does not hold it, and the cancel ends only that
  /// wait. So the test holds the build back until the cancel took effect and the projector
  /// recorded the call: the build then finds the record at once, with a cancelled task.
  @Test func aCancelledToolForkThatFindsTheRecordAtOnceRegistersNoFork() async throws {
    let source = try await Self.makeHeldRecordSource("tool-cancelled-record-found")
    let start = WatchedValue(false)
    let launcher = await Self.useForkLaunchWatch(in: source.fixture, startingWhen: start)

    try await Self.runHeldForkPrompt(on: source, prompt: Self.heldForkPrompt) {
      _ = try await launcher.hasBegun.wait(for: "the begin of the fork launch") { $0 }
      try await Self.cancelWork(of: source)
      source.holder.release()
      let held = try #require(await source.fixture.harness.agent.sessions[source.fixture.sessionId])
      await held.projector.handleSentOutputs()
      start.update { $0 = true }
      _ = try await launcher.hasEnded.wait(for: "the end of the fork launch") { $0 }
      try await Self.waitForForkNodeRemoval(of: source, after: launcher)
    }

    let left = try await Self.forks(in: source.fixture)
    #expect(left.isEmpty, "\(left)")
  }

  /// A cancel of the source ends the wait of a fork at the calling tool call for the record of
  /// that call.
  @Test func aCancelEndsTheWaitOfAForkAtTheCallForItsRecord() async throws {
    try await Self.expectCancelEndsTheWait(
      "at-call-cancelled-wait", prompt: Self.heldForkAtCallPrompt)
  }

  /// A `session/cancel` of the source returns when the fork that its work builds is in no session
  /// list. The read is at the return of the cancel, with no wait after it: the person who
  /// cancelled reads the list then.
  ///
  /// The test forces the order that left a cancelled fork in the list for ever. The build made
  /// its fork, so the fork has its recording node, and it has not read the history of its source.
  /// There the build waits until the stop of the cancel cancelled its task, and until the
  /// projector recorded the call that forks. So the build finds the record with no wait that a
  /// cancel ends: it has only the stop of the cancel to read. A build that does not read it
  /// mounts and returns its fork, and the session directory registers it.
  @Test func aCancelOfTheSourceReturnsWhenTheForkThatItStopsIsInNoList() async throws {
    let source = try await Self.makeHeldRecordSource("cancel-returns-unlisted")
    let launcher = await Self.useForkLaunchWatch(in: source.fixture)
    let agent = source.fixture.harness.agent
    let held = try #require(await agent.sessions[source.fixture.sessionId])
    let forkWasMade = WatchedValue(false)
    await agent.useForkHistoryGate { _ in
      forkWasMade.update { $0 = true }
      // The wait ends when the stop of the cancel cancels the task of the call that forks.
      _ = try? await WatchedValue(false).wait(for: "the cancel of the task of the fork") { $0 }
      source.holder.release()
      await Task { await held.projector.handleSentOutputs() }.value
    }

    try await Self.runHeldForkPrompt(on: source, prompt: Self.heldForkAtCallPrompt) {
      _ = try await forkWasMade.wait(for: "the fork of the build") { $0 }
      #expect(!Self.forkFolderNames(in: source.recordingFolder).isEmpty)

      await agent.sessionCancel(CancelSessionNotification(sessionId: source.fixture.sessionId))

      let left = try await Self.forks(in: source.fixture)
      #expect(left.isEmpty, "\(left)")
      #expect(Self.forkFolderNames(in: source.recordingFolder).isEmpty)
      #expect(launcher.hasEnded.value)
      #expect(!launcher.hasReturned.value)
    }
    let after = try await Self.forks(in: source.fixture)
    #expect(after.isEmpty, "\(after)")
  }

  /// Runs a prompt with a held record, cancels the source while the fork waits, and expects that
  /// no fork stays.
  ///
  /// The fork folder shows that the launcher built the fork after its composition. The cancel
  /// takes effect while the wire keeps the frame, and the frame goes only then. So the record
  /// comes after the cancel, and the wait for the end of the launcher always ends: a launcher
  /// that ignores the cancel gets the record, and the directory registers its fork.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the directories.
  ///   - prompt: The prompt whose answer forks.
  /// - Throws: Whatever the construction, the prompt or a wait throws.
  private static func expectCancelEndsTheWait(_ name: String, prompt: String) async throws {
    let source = try await makeHeldRecordSource(name)
    let launcher = await useForkLaunchWatch(in: source.fixture)

    try await runHeldForkPrompt(on: source, prompt: prompt) {
      try await waitForForkFolder(of: source, builtBy: launcher)
      try await cancelWork(of: source)
      source.holder.release()
      _ = try await launcher.hasEnded.wait(for: "the end of the fork launch") { $0 }
      try await waitForForkNodeRemoval(of: source, after: launcher)
    }

    let left = try await forks(in: source.fixture)
    #expect(left.isEmpty, "\(left)")
  }

  /// When the projector of the source stopped, the record of the calling tool call cannot come.
  /// The fork call then gives the error of the missing record to the model, and the
  /// session directory registers no fork.
  @Test func aToolForkWithNoCallRecordFailsWithTheMissingRecordError() async throws {
    let fixture = try await Self.makeFixture("tool-no-record")
    try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.firstPrompt)
    let source = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    await source.projector.stop()

    _ = try await source.session.respond(to: Self.forkAtCallPrompt)

    let expected = ToolForkHistoryError.callingToolCallNotRecorded(source: fixture.sessionId)
    let outputs = await Self.toolOutputTexts(of: source.session.transcript)
    #expect(outputs.map { $0.contains(expected.description) } == [true], "\(outputs)")
    let left = try await Self.forks(in: fixture)
    #expect(left.isEmpty, "\(left)")
  }

  // MARK: - A fork that the agent cannot open

  /// A `session/fork` request whose project file save fails gets the internal error of the
  /// failed save.
  @Test func aForkWhoseProjectSaveFailsGetsTheSaveError() async throws {
    let fixture = try await Self.makeFixture("project-save-error")
    try Self.blockProjectStore(of: fixture)

    try await Self.expectProjectSaveError(on: fixture)
  }

  /// A `session/fork` request whose project file save fails leaves no fork in the session table.
  @Test func aForkWhoseProjectSaveFailsLeavesNoForkInTheTable()
    async throws
  {
    let fixture = try await Self.makeFixture("project-save-table")
    try Self.blockProjectStore(of: fixture)

    try await Self.expectProjectSaveError(on: fixture)

    #expect(await Self.tableSessionIds(of: fixture) == [fixture.sessionId])
  }

  /// A `session/fork` request whose project file save fails leaves no live fork in the session
  /// directory.
  @Test func aForkWhoseProjectSaveFailsLeavesNoLiveForkInTheDirectory()
    async throws
  {
    let fixture = try await Self.makeFixture("project-save-directory")
    try Self.blockProjectStore(of: fixture)

    try await Self.expectProjectSaveError(on: fixture)

    #expect(try await Self.forks(in: fixture, includesRecorded: false).isEmpty)
  }

  /// A `session/fork` request whose fork the launcher did not mount for the request gets the
  /// internal error of a fork that the agent cannot open, with the id of the fork.
  @Test func anUnmountedForkGetsTheUnopenedForkError() async throws {
    let fixture = try await Self.makeFixture("unmounted-error")
    await Self.useUnopenedForkLauncher(.agentWithNoRequest, in: fixture)

    try await Self.expectUnopenedForkError(on: fixture)
  }

  /// A `session/fork` request whose fork the launcher did not mount for the request leaves no
  /// fork in the session table.
  @Test func anUnmountedForkLeavesNoForkInTheTable() async throws {
    let fixture = try await Self.makeFixture("unmounted-table")
    await Self.useUnopenedForkLauncher(.agentWithNoRequest, in: fixture)

    try await Self.expectUnopenedForkError(on: fixture)

    #expect(await Self.tableSessionIds(of: fixture) == [fixture.sessionId])
  }

  /// A `session/fork` request whose fork the launcher did not mount for the request leaves no
  /// live fork in the session directory.
  @Test func anUnmountedForkLeavesNoLiveForkInTheDirectory()
    async throws
  {
    let fixture = try await Self.makeFixture("unmounted-directory")
    await Self.useUnopenedForkLauncher(.agentWithNoRequest, in: fixture)

    try await Self.expectUnopenedForkError(on: fixture)

    #expect(try await Self.forks(in: fixture, includesRecorded: false).isEmpty)
  }

  /// A `session/fork` request whose fork a launcher built with no surface of the agent leaves no
  /// live fork in the session directory.
  @Test func aForkWithNoAgentSurfaceLeavesNoLiveForkInTheDirectory()
    async throws
  {
    let fixture = try await Self.makeFixture("no-surface-directory")
    await Self.useUnopenedForkLauncher(.sourceTools, in: fixture)

    try await Self.expectUnopenedForkError(on: fixture)

    #expect(try await Self.forks(in: fixture, includesRecorded: false).isEmpty)
  }

  // MARK: - Fixtures of a fork that the agent cannot open

  /// Puts a file where the project store of the agent of `fixture` keeps its folder, so each
  /// later save of a project file fails.
  ///
  /// - Parameter fixture: The fixture.
  /// - Throws: The error of the remove of the folder or of the write of the file.
  private static func blockProjectStore(of fixture: ScriptedPromptFixture) throws {
    let folder = fixture.harness.agent.home.projectsDirectory
    if FileManager.default.fileExists(atPath: folder.path) {
      try FileManager.default.removeItem(at: folder)
    }
    try Data().write(to: folder)
  }

  /// Gives the session directory of the agent of `fixture` a launcher that builds a fork that
  /// the `session/fork` request cannot open (``UnopenedForkLauncher``).
  ///
  /// - Parameters:
  ///   - build: How the launcher builds the fork.
  ///   - fixture: The fixture.
  private static func useUnopenedForkLauncher(
    _ build: UnopenedForkLauncher.Build, in fixture: ScriptedPromptFixture
  ) async {
    await fixture.harness.agent.sessionDirectory.use(
      launcher: UnopenedForkLauncher(build: build, agent: fixture.harness.agent))
  }

  /// The ids of the sessions that the session table of the agent of `fixture` holds.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The ids.
  private static func tableSessionIds(of fixture: ScriptedPromptFixture) async -> Set<SessionId> {
    Set(await fixture.harness.agent.sessions.keys)
  }

  /// Sends `session/fork` for the session of `fixture`, and checks that the request gets the
  /// internal error of the failed project file save (after ``blockProjectStore(of:)``).
  ///
  /// The test makes the same save in the project store of the agent before the request, and the
  /// agent gives the description of that save error in `data`. The description of a save error
  /// holds the address of its underlying error, which is different for each error. Thus the check
  /// compares the two descriptions with no address (``withoutAddresses(_:)``).
  ///
  /// - Parameter fixture: The fixture, with a blocked project store.
  /// - Throws: A failed requirement when the save of the test does not fail, the request does
  ///   not fail, or the table holds no source.
  private static func expectProjectSaveError(on fixture: ScriptedPromptFixture) async throws {
    let source = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    let saveError = try #require(
      #expect(throws: CocoaError.self) {
        try ProjectStore(directory: fixture.harness.agent.home.projectsDirectory).register(
          workingDirectory: source.workingDirectory)
      })
    let expected = RequestError.internalError(detail: String(describing: saveError as NSError))

    let error = try #require(
      await #expect(throws: RequestError.self) {
        _ = try await Self.fork(fixture)
      })

    #expect(
      withoutAddresses(String(describing: error))
        == withoutAddresses(String(describing: expected)))
  }

  /// A description with each hexadecimal pointer address (`0x` and its digits) replaced by `0x`.
  ///
  /// - Parameter description: The description.
  /// - Returns: The description with no address.
  private static func withoutAddresses(_ description: String) -> String {
    description.replacing(/0x[0-9a-fA-F]+/, with: "0x")
  }

  /// Sends `session/fork` for the session of `fixture`, and checks that the request gets the
  /// internal error of a fork that the agent cannot open
  /// (``RequestError/unopenedFork(_:)``), with the id of the fork that the directory recorded.
  ///
  /// - Parameter fixture: The fixture, with an ``UnopenedForkLauncher``.
  /// - Throws: A failed requirement when the directory recorded no fork, or the error of the
  ///   query.
  private static func expectUnopenedForkError(on fixture: ScriptedPromptFixture) async throws {
    let error = await #expect(throws: RequestError.self) {
      _ = try await Self.fork(fixture)
    }
    let fork = try #require(try await forks(in: fixture).first)

    #expect(error == RequestError.unopenedFork(SessionId(rawValue: fork.id.description)))
  }

  /// The files of the calls of one script that name their session. The id of the session exists
  /// only while the test runs, so each call reads its document from a file.
  private struct ForkCallFiles: Sendable {
    /// The file of the fork call with no first prompt.
    private let fork = GraphQLCallFile(label: "\(SessionForkHandlerTests.label)-fork-call")

    /// The file of the fork call with ``forkFirstPrompt``.
    private let forkWithPrompt = GraphQLCallFile(
      label: "\(SessionForkHandlerTests.label)-fork-prompt-call")

    /// The file that the script writes after the call that forks ended.
    let callEnded = makeResolvedDirectory(label: "\(SessionForkHandlerTests.label)-call-ended")
      .appendingPathComponent("call-ended")

    /// The step that forks the session through the `graphql` tool.
    var forkCall: ScriptedPassStep { fork.step }

    /// The step that forks the session with a first prompt through the `graphql` tool.
    var forkWithPromptCall: ScriptedPassStep { forkWithPrompt.step }

    /// Writes the documents of the calls that name a session.
    ///
    /// - Parameter sessionId: The session.
    /// - Throws: The error of the encode or of the write.
    func write(for sessionId: SessionId) throws {
      let id = "id: \"\(sessionId.rawValue)\""
      try fork.write(Self.mutation(input: id))
      try forkWithPrompt.write(
        Self.mutation(input: "\(id), message: \"\(forkFirstPrompt)\""))
    }

    /// The document of one `sessions { fork }` mutation.
    ///
    /// - Parameter input: The fields of the input object.
    /// - Returns: The document.
    private static func mutation(input: String) -> String {
      "mutation { sessions { fork(input: {\(input)}) { id } } }"
    }
  }
}

/// A launcher whose fork a `session/fork` request of the agent cannot open: the agent did not
/// mount the fork for the request.
private final class UnopenedForkLauncher: SessionLauncher, Sendable {
  /// How the launcher builds a fork.
  enum Build: Sendable {
    /// The agent builds and mounts the fork as a fork that no request of the agent asked for.
    /// The session table holds the fork, and the request gets no activation.
    case agentWithNoRequest

    /// The request builds the fork with the tools of the source. The session table does not
    /// hold the fork.
    case sourceTools
  }

  /// How the launcher builds a fork.
  private let build: Build

  /// The agent of the session directory. Weak, to break the cycle agent → directory →
  /// launcher → agent. A `weak let` is set one time, in the initializer, and the agent is an
  /// actor. Thus the class is `Sendable` with no unchecked conformance.
  private weak let agent: RoutedACPAgent?

  /// Makes the launcher.
  ///
  /// - Parameters:
  ///   - build: How the launcher builds a fork.
  ///   - agent: The agent of the session directory.
  init(build: Build, agent: RoutedACPAgent) {
    self.build = build
    self.agent = agent
  }

  /// Not available.
  ///
  /// - Parameter request: The start request.
  /// - Returns: Never.
  /// - Throws: `SessionDirectoryError.noLauncher`, always.
  func launchRootSession(for request: SessionStartRequest) async throws -> any RoutedSession {
    throw SessionDirectoryError.noLauncher
  }

  /// Not available.
  ///
  /// - Parameter id: The id of the recorded session.
  /// - Returns: Never.
  /// - Throws: `SessionDirectoryError.noLauncher`, always.
  func restoreSession(id: ULID) async throws -> any RoutedSession {
    throw SessionDirectoryError.noLauncher
  }

  /// Builds the fork of `request` as ``build`` tells.
  ///
  /// - Parameter request: The fork request of the session directory.
  /// - Returns: The fork.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone, or the error of the
  ///   build.
  func forkSession(_ request: SessionLaunchForkRequest) async throws -> any RoutedSession {
    switch build {
    case .agentWithNoRequest:
      guard let agent else {
        throw SessionDirectoryError.noLauncher
      }
      return try await agent.launchFork(request, for: nil)
    case .sourceTools:
      return try await request.makeFork()
    }
  }
}

/// A launcher that builds each fork as the agent does (``RoutedACPAgent/launchFork(_:for:)``),
/// and tells the test when the build returned or threw. So a test can keep the record of the
/// calling tool call of a tool fork back until the agent ended the build of the fork.
private final class ForkLaunchWatch: SessionLauncher, Sendable {
  /// Whether the build of the agent returned or threw.
  let hasEnded = WatchedValue(false)

  /// Whether the session directory called the build.
  let hasBegun = WatchedValue(false)

  /// Whether the build returned a fork. It stays `false` for a build that threw. The value is
  /// set before ``hasEnded``.
  let hasReturned = WatchedValue(false)

  /// The gate that the build waits for before it builds, or `nil` for none. The wait is a task
  /// of its own, so a cancel of the task of the build does not end it.
  private let startingWhen: WatchedValue<Bool>?

  /// The agent of the session directory. Weak, to break the cycle agent → directory →
  /// launcher → agent. A `weak let` is set one time, in the initializer, and the agent is an
  /// actor. Thus the class is `Sendable` with no unchecked conformance.
  private weak let agent: RoutedACPAgent?

  /// Makes the launcher.
  ///
  /// - Parameters:
  ///   - agent: The agent of the session directory.
  ///   - startingWhen: A gate that the build waits for, or `nil` for a build that starts at once.
  init(agent: RoutedACPAgent, startingWhen: WatchedValue<Bool>? = nil) {
    self.agent = agent
    self.startingWhen = startingWhen
  }

  /// Not available.
  ///
  /// - Parameter request: The start request.
  /// - Returns: Never.
  /// - Throws: `SessionDirectoryError.noLauncher`, always.
  func launchRootSession(for request: SessionStartRequest) async throws -> any RoutedSession {
    throw SessionDirectoryError.noLauncher
  }

  /// Not available.
  ///
  /// - Parameter id: The id of the recorded session.
  /// - Returns: Never.
  /// - Throws: `SessionDirectoryError.noLauncher`, always.
  func restoreSession(id: ULID) async throws -> any RoutedSession {
    throw SessionDirectoryError.noLauncher
  }

  /// Builds the fork of `request` as the agent does, and then marks the end of the build.
  ///
  /// - Parameter request: The fork request of the session directory.
  /// - Returns: The fork.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone, or the error of the
  ///   build of the agent.
  func forkSession(_ request: SessionLaunchForkRequest) async throws -> any RoutedSession {
    defer { hasEnded.update { $0 = true } }
    hasBegun.update { $0 = true }
    if let startingWhen {
      _ = try? await Task { try await startingWhen.wait(for: "the start gate") { $0 } }.value
    }
    guard let agent else {
      throw SessionDirectoryError.noLauncher
    }
    let fork = try await agent.launchFork(request, for: ForkLaunchID.current)
    hasReturned.update { $0 = true }
    return fork
  }
}

/// A background tool whose run ends when the test opens its gate. Its result is mail to the
/// session, and that mail starts an answer of its own, which is no turn.
private struct GatedRunTool: FoundationModels.Tool, BackgroundTool {
  /// The wire arguments; the tool reads nothing from them.
  @Generable
  struct Arguments {}

  /// The name of the tool.
  static let toolName = "gated_run"

  /// The result of the run.
  static let resultText = "GATED-RUN-RESULT"

  let name = Self.toolName

  let description = "a scripted run that ends when the test opens its gate"

  var mount: ToolMount? { ToolMount(mode: .background) }

  var inlineSettleGrace: TimeInterval { 0 }

  /// The gate of the run. The test opens it.
  let gate = WatchedValue(false)

  func call(arguments: Arguments) async throws -> String {
    _ = try await gate.wait(for: "the gate of the gated run") { $0 }
    return Self.resultText
  }
}

/// An inline tool that the answer to the result of the gated run calls before it holds, so the
/// test knows that the answer runs.
private struct AnswerSignalTool: FoundationModels.Tool {
  /// The wire arguments; the tool reads nothing from them.
  @Generable
  struct Arguments {}

  /// The name of the tool.
  static let toolName = "answer_signal"

  let name = Self.toolName

  let description = "a scripted tool that tells the test that an answer runs"

  /// Whether an answer called the tool.
  let reached = WatchedValue(false)

  func call(arguments: Arguments) async throws -> String {
    reached.update { $0 = true }
    return Self.toolName
  }
}

/// A tool that forks its session at its own call (`SessionForkCut.callingToolCall`). The Router
/// gives that cut only to a tool body of the open model call. The `graphql` tool cannot ask for
/// it: its `fork` mutation cuts at the last completed turn.
private struct ForkHereTool: FoundationModels.Tool {
  /// The wire arguments; the tool reads nothing from them.
  @Generable
  struct Arguments {}

  /// The name of the tool.
  static let toolName = "fork_here"

  let name = Self.toolName

  let description = "a scripted tool that forks its session at this call"

  /// The agent whose session directory forks. The test gives it after the agent exists.
  private let forkingAgent = WatchedValue<RoutedACPAgent?>(nil)

  /// Gives the tool the agent whose session directory forks.
  ///
  /// - Parameter agent: The agent.
  func use(_ agent: RoutedACPAgent) {
    forkingAgent.update { $0 = agent }
  }

  func call(arguments: Arguments) async throws -> String {
    let agent = try #require(
      try await forkingAgent.wait(for: "the agent of the fork") { $0 != nil })
    let caller = try #require(ToolContext.current?.sessionID)
    do {
      let fork = try await agent.sessionDirectory.fork(
        SessionForkRequest(sourceID: caller, cut: .callingToolCall, forker: .session(caller)))
      return fork.id.description
    } catch let error as ToolForkHistoryError {
      // A refusal is text for the model, as the `graphql` tool gives it.
      return error.description
    }
  }
}
