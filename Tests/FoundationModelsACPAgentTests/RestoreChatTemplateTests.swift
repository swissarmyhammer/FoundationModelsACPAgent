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
/// entry. A restore and a fork render the recording in recorded order. Before the fix of Router
/// (`ContextRenderer.context`), the render put the instructions after the run events, and the
/// restore put a second instructions entry at index 0.
///
/// The real agent records the session through Router. The scripted model plays the turns, and
/// it renders the input of each pass with each template (``ChatTemplateCheck``), as a real
/// model does, so a refused input fails the pass.
/// ``ChatTemplateRenderer`` renders the model transcript with the real chat template of each
/// MLX family through swift-jinja, and ``LlamaCppChatTemplateRenderer`` renders it with the jinja
/// engine of llama.cpp and a vocab-only GGUF. No weights load, and no network is used.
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
  private static let snippet = #"return await tools.shell.run({ command: "echo journal" });"#

  /// A long answer of 19,200 characters. The scripted counter counts one token for each
  /// character, and the stub window is 131,072 tokens (``StubMetadata/window``). So four turns
  /// of it hold 76,800 characters: more than the compaction target of 65,536, and `/compact`
  /// has turns to fold.
  private static let longReply = String(
    repeating: "The stocks of the list went up, and the market closed high. ", count: 320)

  /// A text that only the prompt of the compaction summarizer contains: the first words of the
  /// default compaction prompt of Router (`CompactionPrompt.default`). That prompt also holds
  /// the transcript, with ``startMarker``, so its branch comes first and ends the pass.
  private static let summarizerMarker = "Summarize the conversation above."

  /// The summary that the scripted summarizer gives.
  private static let summary = "Values: none.\nThe user started a journal run, and the run ended."

  /// The count of the turns with ``longReply`` before the compaction.
  private static let turnsBeforeCompaction = 4

  /// The name of the named pipe that the background run of
  /// ``aRestoreWithAnUndeliveredBackgroundRunKeepsItsRunEventsAtTheEnd()`` reads.
  private static let releasePipeName = "release.fifo"

  /// The text that the test writes into the named pipe at its end, so the run ends.
  private static let releaseText = "the run can end"

  /// The snippet of a background run: one shell read of the named pipe. The read waits for a
  /// writer, so the run goes to the background.
  private static let pipeReadingSnippet =
    #"return await tools.shell.run({ command: "cat \#(releasePipeName)" });"#

  /// The directory label of the suite.
  private static let label = "RestoreChatTemplateTests"

  // MARK: - Fixtures

  /// The script: the summarizer prompt gets ``summary``, the first prompt calls `runCode`, and
  /// each other pass answers with text.
  ///
  /// - Parameter answer: The text of each other pass.
  /// - Returns: The script.
  /// - Throws: When the arguments of the `runCode` call cannot be encoded.
  private static func script(answer: String = reply) throws -> [ScriptedPassStep] {
    [
      .onPrompt(containing: summarizerMarker, play: [.textDelta(summary), .endPass]),
      .onPrompt(
        containing: startMarker,
        play: try ScriptedPromptFixture.makeToolPromptScript(code: snippet)),
      .textDelta(answer),
      .endPass,
    ]
  }

  /// Runs the first prompt of a new session, which starts a background run, and waits until
  /// the session is idle and its journal holds the turn.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the directories.
  ///   - answer: The text of each pass that does not call `runCode`.
  /// - Returns: The fixture.
  /// - Throws: Whatever the wiring or the prompt throws.
  private static func recordedSession(_ name: String, answer: String = reply) async throws
    -> ScriptedPromptFixture
  {
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(
        script: try script(answer: answer), templateCheck: try .allFamilies()),
      label: "\(label)-\(name)")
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
    try await fixture.harness.closeSession(fixture.sessionId)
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
    let before = await fixture.collector.updates.count
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: sessionId, text: nextPrompt))
    // The prompt request returns when the agent accepts the prompt, not at the end of the turn.
    // Thus the test waits for the `running` update of the turn and the `idle` update after it.
    _ = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the idle update of the turn of \(sessionId.rawValue)"
    ) { updates in
      let turn = updates.dropFirst(before).filter { $0.sessionId == sessionId }
      guard
        let running = turn.firstIndex(where: { notification in
          if case .stateUpdate(.running) = notification.update { return true }
          return false
        })
      else { return false }
      return turn[running...].contains { notification in
        if case .stateUpdate(.idle) = notification.update { return true }
        return false
      }
    }
    #expect(await session.awaitIdle(), "the session closed before it was idle")
  }


  /// Expects that the restored transcript starts with the live transcript, and that each other
  /// entry is a run event that no run mail delivered: a tool output of the run journal, after
  /// the live entries (card 01M8YHP7BXEZMGGEX4Q0064XH8, Router 1e44588d). The prompt cache of the
  /// live session then stays valid, and the model reads each delivered run event one time.
  ///
  /// The check is not an equality: a run event whose mail the session did not deliver before the
  /// close stays in the context, at its end.
  ///
  /// - Parameters:
  ///   - live: The transcript of the live session before the close.
  ///   - restored: The transcript of the restored session.
  ///   - sourceLocation: The location of the caller.
  /// - Throws: A failed requirement when the restored transcript is shorter than the live one.
  private static func expectLivePrefix(
    _ live: Transcript, of restored: Transcript, sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    let liveRoles = ChatTemplateRenderer.roles(of: live)
    let restoredRoles = ChatTemplateRenderer.roles(of: restored)
    try #require(
      restoredRoles.count >= liveRoles.count,
      "restored \(restoredRoles), live \(liveRoles)", sourceLocation: sourceLocation)
    #expect(
      Array(restoredRoles.prefix(liveRoles.count)) == liveRoles,
      "restored \(restoredRoles), live \(liveRoles)", sourceLocation: sourceLocation)
    let rest = Array(restored).filter { entry in
      if case .reasoning = entry { return false }
      return true
    }.dropFirst(liveRoles.count)
    for entry in rest {
      guard case .toolOutput(let output) = entry else {
        Issue.record("a restored entry after the live entries is not a run event: \(entry)",
          sourceLocation: sourceLocation)
        continue
      }
      let holdsRunEvent = output.segments.contains { segment in
        guard case .structure(let structure) = segment else { return false }
        return structure.schemaName == RecordedHistoryRebuild.operationEventSchemaName
      }
      #expect(
        holdsRunEvent, "a restored tool output after the live entries has no run event: \(output)",
        sourceLocation: sourceLocation)
    }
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
    for family in LlamaCppChatTemplateRenderer.Family.allCases {
      #expect(
        throws: Never.self, "the llama.cpp \(family.rawValue) template",
        sourceLocation: sourceLocation
      ) {
        try LlamaCppChatTemplateRenderer(family: family).render(transcript)
      }
    }
  }

  // MARK: - The renderers

  /// Each renderer refuses the input of the bug: a tool output, then the instructions. This
  /// proves that a test with these renderers sees the error that the user saw.
  @Test func eachRendererRefusesInstructionsThatAreNotFirst() throws {
    let transcript = Transcript(entries: [
      .toolOutput(
        Transcript.ToolOutput(
          id: "run-event", toolName: "runCode",
          segments: [.text(Transcript.TextSegment(content: "stdout: journal"))])),
      .instructions(
        Transcript.Instructions(
          segments: [.text(Transcript.TextSegment(content: "Be brief."))], toolDefinitions: [])),
      .prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: Self.nextPrompt))])),
    ])

    for family in ChatTemplateRenderer.Family.allCases {
      #expect(throws: (any Error).self, "the \(family.rawValue) template") {
        try ChatTemplateRenderer(family: family).render(transcript)
      }
    }
    for family in LlamaCppChatTemplateRenderer.Family.allCases {
      #expect(throws: (any Error).self, "the llama.cpp \(family.rawValue) template") {
        try LlamaCppChatTemplateRenderer(family: family).render(transcript)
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
    let live = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
    let liveTranscript = await live.transcript
    let restored = try await Self.restore(fixture)

    // The shell run of the snippet ends inside the settle grace of its call, so the call gives
    // its result inline, and the model reads no run event in mail. The restore drops the run
    // events of that run (Router b2095852, `runSettledInline`): it gives the live transcript.
    #expect(
      ChatTemplateRenderer.roles(of: await restored.transcript)
        == ChatTemplateRenderer.roles(of: liveTranscript))
    try Self.expectLivePrefix(liveTranscript, of: await restored.transcript)
    try Self.expectAcceptedByEachTemplate(await restored.transcript)
    try await Self.runNextPrompt(in: fixture.sessionId, restored, of: fixture)
    try Self.expectAcceptedByEachTemplate(await restored.transcript)
  }

  /// A session restored after a compaction gives an input that each template accepts, before
  /// and after a new prompt. The compaction folds the first turns, with the run of the first
  /// turn, into a summary, and the restore renders the recording from the newest compaction.
  @Test func aRestoreAfterACompactionIsAcceptedByEachTemplate() async throws {
    let fixture = try await Self.recordedSession("compaction", answer: Self.longReply)
    let live = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
    for _ in 0..<Self.turnsBeforeCompaction {
      try await Self.runNextPrompt(in: fixture.sessionId, live, of: fixture)
    }
    let beforeCompaction = ChatTemplateRenderer.roles(of: await live.transcript).count
    try await Self.compact(fixture)
    let afterCompaction = ChatTemplateRenderer.roles(of: await live.transcript).count
    try #require(
      afterCompaction < beforeCompaction,
      "the compaction folded nothing: \(beforeCompaction) messages before, \(afterCompaction) after")
    let restored = try await Self.restore(fixture)

    try Self.expectAcceptedByEachTemplate(await restored.transcript)
    try await Self.runNextPrompt(in: fixture.sessionId, restored, of: fixture)
    try Self.expectAcceptedByEachTemplate(await restored.transcript)
  }

  // MARK: - The sub-agent sessions

  /// Each session of a chain of sub-agent sessions, restored by a new agent, gives an input that
  /// each template accepts. The root starts a child with the `agents` tool, and the child starts
  /// a leaf. A child run is a background run of its parent, so the journal of each parent holds
  /// run events. The first agent shuts down, and a second agent (a new process for the
  /// recording) resumes the root, which restores the child and the leaf.
  @Test func eachRestoredSubAgentSessionIsAcceptedByEachTemplate() async throws {
    let recording = try await ResumeNestedSessionsTests.recordShutDownChain()
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(
        script: [.textDelta(Self.reply), .endPass], templateCheck: try .allFamilies()),
      label: "\(Self.label)-subagents-second", workingDirectory: recording.cwd)
    try await ResumeNestedSessionsTests.resumeRoot(of: recording, on: fixture)
    // The restore re-drives the run of each child, and a child that ends its run leaves the
    // table. So the test takes each session before it renders one.
    let table = await fixture.harness.agent.sessions
    var sessions: [(name: String, session: any RoutedSession)] = []
    for (name, id) in [
      ("root", recording.root), ("child", recording.child), ("leaf", recording.leaf),
    ] {
      sessions.append((name, try #require(table[id]?.session, "the \(name) is not restored")))
    }

    for (name, session) in sessions {
      let transcript = await session.transcript
      #expect(!Array(transcript).isEmpty, "the \(name) has no transcript")
      try Self.expectAcceptedByEachTemplate(transcript)
    }
    await fixture.close()
  }

  /// Runs `/compact` in the session of `fixture` and waits for the end of the compaction.
  ///
  /// - Parameter fixture: The fixture.
  /// - Throws: Whatever the prompt or the wait throws, or a failed requirement when the
  ///   compaction did not complete.
  private static func compact(_ fixture: ScriptedPromptFixture) async throws {
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: "/compact"))
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: fixture.collector, toReach: "the end of the compaction"
    ) { updates in
      updates.contains { notification in
        guard case .compactionUpdate(let compaction) = notification.update else { return false }
        return compaction.status != .inProgress
      }
    }
    let ended = updates.compactMap { notification -> CompactionUpdate? in
      guard case .compactionUpdate(let compaction) = notification.update else { return nil }
      return compaction.status == .inProgress ? nil : compaction
    }
    try #require(
      ended.first?.status == .completed, "the compaction ended: \(String(describing: ended.first))")
    try await ResumeSessionFixture.waitForJournal(of: fixture.sessionId, in: fixture.harness.agent)
  }

  /// A session restored while its background run still waits gives the live transcript, then
  /// the run events that no mail delivered, and each template accepts it. The run reads a named
  /// pipe, so it is still in the background at the restore, and its mail never came.
  @Test
  func aRestoreWithAnUndeliveredBackgroundRunKeepsItsRunEventsAtTheEnd() async throws {
    let directory = try NamedPipe.makeDirectory(
      holding: Self.releasePipeName, label: "\(Self.label)-background-repo")
    let script: [ScriptedPassStep] = [
      .onPrompt(
        containing: Self.startMarker,
        play: try ScriptedPromptFixture.makeToolPromptScript(code: Self.pipeReadingSnippet)),
      .textDelta(Self.reply),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeScriptedModelLoader(script: script, templateCheck: try .allFamilies()),
      label: "\(Self.label)-background", workingDirectory: directory)
    _ = try await fixture.harness.connection.prompt(
      AgentClientHarness.makePromptRequest(sessionId: fixture.sessionId, text: Self.startMarker))
    _ = try await ScriptedPromptFixture.waitForUpdatesBeforeSettle(
      of: fixture.collector, toReach: "the runCode call that returned its pending answer"
    ) { updates in
      updates.contains { notification in
        guard case .toolCallUpdate(let update) = notification.update else { return false }
        return update.marksBackgroundRun
      }
    }
    // The session stays busy while the run works, so the test waits for the end of the prompt,
    // and not for an idle session. The submission of the prompt is recorded at its end.
    await ScriptedPromptFixture.waitForPromptsFinished(fixture.harness.agent, fixture.sessionId)
    let live = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
    let liveTranscript = await live.transcript

    let restored = try await Self.restore(fixture)
    let restoredTranscript = await restored.transcript

    try Self.expectLivePrefix(liveTranscript, of: restoredTranscript)
    #expect(
      ChatTemplateRenderer.roles(of: restoredTranscript).count
        > ChatTemplateRenderer.roles(of: liveTranscript).count,
      "the restore dropped the run events that no mail delivered")
    try Self.expectAcceptedByEachTemplate(restoredTranscript)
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
