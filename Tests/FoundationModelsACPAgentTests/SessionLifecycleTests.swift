import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsACPClient
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// Session lifecycle: `session/close` runs the tree teardown
/// and keeps the transcript, and `session/delete` removes the transcript
/// directory and the index line for real. The suite drives the wire, and
/// checks the filesystem truth on disk and the spawned server process.
@Suite(.closesHarnesses) struct SessionLifecycleTests {
  // MARK: - Constants

  /// The prompt text of the active-prompt cases.
  private static let promptText = "Run one long prompt"

  /// The exit status `pgrep` reports when no process matches.
  private static let pgrepNoMatchStatus: Int32 = 1

  /// The exit status `pgrep` reports when at least one process matches.
  private static let pgrepMatchStatus: Int32 = 0

  /// The permission bits a copied server binary is set to, so the copy is
  /// executable whatever the source's bits were.
  private static let executablePermissions = 0o755

  // MARK: - Harness

  /// Wires the shared scripted fixture with this suite's directory label.
  ///
  /// - Parameter script: The steps the model plays on every pass.
  /// - Returns: The fixture.
  /// - Throws: Whatever the construction or the handshake throws.
  private static func makeFixture(
    script: [ScriptedPassStep]
  ) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(script: script, label: "SessionLifecycleTests")
  }

  /// The prompt request with one text block and this suite's text.
  ///
  /// - Parameter sessionId: The session to prompt.
  /// - Returns: The request.
  private static func makePromptRequest(sessionId: SessionId) -> PromptRequest {
    AgentClientHarness.makePromptRequest(sessionId: sessionId, text: promptText)
  }

  // MARK: - The unknown-id policy

  /// `session/close` on an unknown id answers `-32602` with the id in
  /// `data`, so a client bug is visible instead of a silent success.
  @Test
  func closeOfAnUnknownSessionIdAnswersInvalidParamsWithTheId() async throws {
    let fixture = try await Self.makeFixture(script: [.endPass])
    let bogus = SessionId(rawValue: syntheticSessionIdValue)

    do {
      _ = try await fixture.harness.connection.closeSession(
        CloseSessionRequest(sessionId: bogus))
      Issue.record("expected invalid params for the unknown id")
    } catch let error as RequestError {
      #expect(error.code == .invalidParams)
      #expect(errorDataField("sessionId", of: error) == bogus.rawValue)
    }

    await fixture.close()
  }

  /// A second close of the same known session answers `{}`: close is
  /// idempotent, so the session stays closed and no error goes out.
  @Test
  func aSecondCloseOfAKnownSessionAnswersEmpty() async throws {
    let fixture = try await Self.makeFixture(script: [.endPass])

    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))
    let second = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    #expect(second == CloseSessionResponse())
    #expect(await fixture.harness.agent.sessions[fixture.sessionId] == nil)
    #expect(await fixture.harness.agent.isClosedInStore(fixture.sessionId))
    await fixture.close()
  }

  // MARK: - Close during an active prompt

  /// Closing a session during a scripted prompt makes the collector see one
  /// `idle` with the `cancelled` stop reason — the close waited for the
  /// terminator before it answered — and the transcript directory survives
  /// on disk.
  @Test
  func closingDuringAnActivePromptSendsIdleCancelledAndKeepsTheTranscript() async throws {
    let fixture = try await Self.makeFixture(script: [.textDelta("working"), .hold])
    _ = try await fixture.harness.connection.prompt(
      Self.makePromptRequest(sessionId: fixture.sessionId))
    try await ScriptedPromptFixture.waitForRunning(fixture.collector)
    let transcriptDirectory = try #require(
      await fixture.harness.agent.sessions[fixture.sessionId]?.transcriptDirectory)

    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    let updates = await fixture.collector.updates
    #expect(ScriptedPromptFixture.idleCount(in: updates) == 1)
    #expect(ScriptedPromptFixture.idleStopReason(in: updates) == .cancelled)
    let lastPromptUpdate = try #require(promptUpdates(in: updates).last).update
    #expect(
      isIdleState(lastPromptUpdate),
      "expected idle(cancelled) as the last prompt update, got \(updates)")
    #expect(FileManager.default.fileExists(atPath: transcriptDirectory.path))
    await fixture.close()
  }

  // MARK: - The tree teardown

  /// After close, a `streamSessionEvents()` subscription taken before the
  /// close finishes: the session sweep finished every outstanding one.
  @Test
  func afterCloseAStreamSessionEventsSubscriptionFinishes() async throws {
    let fixture = try await Self.makeFixture(script: [.endPass])
    let session = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
    let events = await session.streamSessionEvents()
    let drained = Task {
      await TestWait.guarding("the stream loop over _ in events") {
        for await _ in events {}
      }
    }

    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    await drained.value
    await fixture.close()
  }

  /// After close, a descendant the session adopted is closed too: its own
  /// `streamSessionEvents()` subscription finishes, so no orphan child keeps
  /// a run or a submission that waits for the model. The child is a child agent
  /// session of the session, in the same recording root.
  @Test
  func closingASessionClosesItsDescendants() async throws {
    let fixture = try await Self.makeFixture(script: [.endPass])
    let session = try #require(await fixture.harness.agent.sessions[fixture.sessionId]?.session)
    let child = session.profile.standard.makeSession(
      workingDirectory: session.workingDirectory,
      recordingRoot: session.recordingDirectory.deletingLastPathComponent(),
      agentSpawn: SessionRecord.AgentSpawn(
        parentSessionId: session.id, parentToolCallId: "tool-call-1"),
      inlineSettleGrace: CatalogContext.defaultInlineSettleGrace, correctiveRetryCap: nil, personNoticeSink: DroppingPersonNoticeSink())
    await fixture.harness.agent.adoptDescendant(child, of: fixture.sessionId)
    let childEvents = await child.streamSessionEvents()
    let drainedChild = Task {
      await TestWait.guarding("the stream loop over _ in childEvents") {
        for await _ in childEvents {}
      }
    }

    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    await drainedChild.value
    await fixture.close()
  }

  /// After close, no spawned stdio server process remains: the pool shut
  /// each subprocess down after the sweep. The server binary is copied to a
  /// unique path, so `pgrep` matches only this case's own process.
  @Test
  func afterCloseNoSpawnedStdioServerProcessRemains() async throws {
    let serverPath = try Self.copiedServerBinary()
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass],
      label: "SessionLifecycleTests-process",
      projectConfigYAML: Self.mcpConfigYAML(serverCommand: serverPath))
    // The server starts after the session came, and a loaded Mac starts it late: the wait is for
    // the process to appear (a fact with no event of its own), and has the deadline of a wait.
    var serverProcesses: [pid_t] = []
    await TestWait.yieldUntil("the stdio server process of the session starts") {
      serverProcesses = (try? await Self.serverProcessIDs(matching: serverPath)) ?? []
      return !serverProcesses.isEmpty
    }
    #expect(!serverProcesses.isEmpty)

    _ = try await fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: fixture.sessionId))

    // The end of each wait is the result: each server process exited. A
    // server that does not exit holds the test, and a hang is the failure.
    // No read follows the waits, because after the exit event the process
    // can be not yet a zombie, or its pid can belong to a new process.
    for pid in serverProcesses {
      await ProcessExitWatch.waitForExit(of: pid) { ProcessState.hasExited(pid) }
    }
    await fixture.close()
  }

  // MARK: - Resume after close

  /// After close, `session/resume` on that id still works: the transcript
  /// stayed on disk, so the session is resumable, and the resumed session
  /// is idle again.
  @Test
  func afterCloseResumeStillWorks() async throws {
    let resume = try await ResumeSessionFixture.make(label: "SessionLifecycleTests-resume")
    let root = try resume.recordingRoot
    try await resume.runPrompt("first")
    try await ResumeSessionFixture.waitForRecordedResponses(
      under: root, sessionId: resume.fixture.sessionId, count: 1,
      agent: resume.fixture.harness.agent)
    let transcriptDirectory = try #require(
      await resume.fixture.harness.agent.sessions[resume.fixture.sessionId]?
        .transcriptDirectory)

    _ = try await resume.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: resume.fixture.sessionId))
    #expect(FileManager.default.fileExists(atPath: transcriptDirectory.path))

    _ = try await resume.fixture.harness.connection.resumeSession(
      resume.makeResumeRequest())
    #expect(
      await resume.fixture.harness.agent.sessions[resume.fixture.sessionId]?.availability
        == .idle)
    await resume.fixture.close()
  }

  // MARK: - The Trash and the real delete

  /// `session/delete` moves the session to the Trash (card ^q293d42): the
  /// session folder stays, and its record has the trash time.
  @Test
  func deleteMovesTheSessionToTheTrashAndKeepsItsFolder() async throws {
    let resume = try await ResumeSessionFixture.make(label: "SessionLifecycleTests-trash")
    let root = try resume.recordingRoot
    try await resume.runPrompt("first")
    try await ResumeSessionFixture.waitForRecordedResponses(
      under: root, sessionId: resume.fixture.sessionId, count: 1,
      agent: resume.fixture.harness.agent)
    let sessionId = resume.fixture.sessionId.rawValue

    _ = try await resume.fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: resume.fixture.sessionId))

    let record = try RouterSessionDirectory.recordedSessions(in: root).first {
      $0.sessionId.description == sessionId
    }
    #expect(record?.facts.trashedAt != nil)
    await resume.fixture.close()
  }

  /// Empty Trash removes the session folder — the transcript and the
  /// `index.md` record in it — so the recording root lists the session no
  /// more, and a resume of the deleted session then fails: the absence
  /// does the work.
  @Test
  func emptyTrashRemovesTheSessionFolderAndItsRecordAndResumeThenFails() async throws {
    let resume = try await ResumeSessionFixture.make(label: "SessionLifecycleTests-delete")
    let root = try resume.recordingRoot
    try await resume.runPrompt("first")
    try await ResumeSessionFixture.waitForRecordedResponses(
      under: root, sessionId: resume.fixture.sessionId, count: 1,
      agent: resume.fixture.harness.agent)
    let transcriptDirectory = try #require(
      await resume.fixture.harness.agent.sessions[resume.fixture.sessionId]?
        .transcriptDirectory)
    let sessionId = resume.fixture.sessionId.rawValue
    _ = try await resume.fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: resume.fixture.sessionId))

    _ = try await resume.fixture.harness.connection.emptyTrash(
      SAH.Trash.EmptyTrashRequest(sessionIds: [resume.fixture.sessionId]))

    #expect(!FileManager.default.fileExists(atPath: transcriptDirectory.path))
    #expect(
      try !RouterSessionDirectory.recordedSessions(in: root).contains {
        $0.sessionId.description == sessionId
      })
    do {
      _ = try await resume.fixture.harness.connection.resumeSession(
        resume.makeResumeRequest())
      Issue.record("expected resume of a deleted session to fail")
    } catch let error as RequestError {
      #expect(error.code == .invalidParams)
    }
    await resume.fixture.close()
  }

  /// Empty Trash refuses a session that is not in the Trash with
  /// `NOT_TRASHED`, and deletes nothing.
  @Test
  func emptyTrashRefusesASessionThatIsNotInTheTrash() async throws {
    let resume = try await ResumeSessionFixture.make(label: "SessionLifecycleTests-not-trashed")
    let root = try resume.recordingRoot
    try await resume.runPrompt("first")
    try await ResumeSessionFixture.waitForRecordedResponses(
      under: root, sessionId: resume.fixture.sessionId, count: 1,
      agent: resume.fixture.harness.agent)
    _ = try await resume.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: resume.fixture.sessionId))

    do {
      _ = try await resume.fixture.harness.connection.emptyTrash(
        SAH.Trash.EmptyTrashRequest(sessionIds: [resume.fixture.sessionId]))
      Issue.record("expected NOT_TRASHED")
    } catch let error as RequestError {
      #expect(
        SAH.Trash.EmptyTrashError(error) == .notTrashed(sessionIds: [resume.fixture.sessionId]))
    }
    await resume.fixture.close()
  }

  /// Put Back takes the session out of the Trash: its record has no trash
  /// time again.
  @Test
  func putBackTakesTheSessionOutOfTheTrash() async throws {
    let resume = try await ResumeSessionFixture.make(label: "SessionLifecycleTests-put-back")
    let root = try resume.recordingRoot
    try await resume.runPrompt("first")
    try await ResumeSessionFixture.waitForRecordedResponses(
      under: root, sessionId: resume.fixture.sessionId, count: 1,
      agent: resume.fixture.harness.agent)
    let sessionId = resume.fixture.sessionId.rawValue
    _ = try await resume.fixture.harness.connection.trashSession(
      SAH.Trash.TrashRequest(sessionId: resume.fixture.sessionId))

    _ = try await resume.fixture.harness.connection.putBackSession(
      SAH.Trash.PutBackRequest(sessionId: resume.fixture.sessionId))

    let record = try RouterSessionDirectory.recordedSessions(in: root).first {
      $0.sessionId.description == sessionId
    }
    #expect(record != nil && record?.facts.trashedAt == nil)
    await resume.fixture.close()
  }

  /// The `initialize` response advertises the session Trash in
  /// `_meta.sah.trash`, so a client sends the Trash methods.
  @Test
  func initializeAdvertisesTheTrash() async throws {
    let agent = try await AgentClientHarness.makeAgent()
    let harness = await AgentClientHarness.makeRecording(agent: agent)

    let response = try await harness.connection.initialize(
      AgentClientHarness.makeInitializeRequest())
    await harness.close()

    #expect(SAH.InitializeMeta.extract(from: response.meta)?.trash == true)
  }

  /// A Trash method with an id that no session has gives resource-not-found
  /// (`-32002`).
  @Test
  func trashOfAnUnknownSessionIsNotFound() async throws {
    let fixture = try await Self.makeFixture(script: [.endPass])

    do {
      _ = try await fixture.harness.connection.trashSession(
        SAH.Trash.TrashRequest(sessionId: SessionId(rawValue: syntheticSessionIdValue)))
      Issue.record("expected resource-not-found")
    } catch let error as RequestError {
      #expect(error.code == .resourceNotFound)
    }
    await fixture.close()
  }

  /// Deleting an active session closes it first — the collector sees one
  /// `idle` with the `cancelled` stop reason — and then removes it from the
  /// table.
  @Test
  func deletingAnActiveSessionClosesItFirst() async throws {
    let fixture = try await Self.makeFixture(script: [.textDelta("working"), .hold])
    _ = try await fixture.harness.connection.prompt(
      Self.makePromptRequest(sessionId: fixture.sessionId))
    try await ScriptedPromptFixture.waitForRunning(fixture.collector)

    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: fixture.sessionId))

    #expect(ScriptedPromptFixture.idleStopReason(in: await fixture.collector.updates) == .cancelled)
    #expect(await fixture.harness.agent.sessions[fixture.sessionId] == nil)
    await fixture.close()
  }

  /// Deleting an unknown sessionId succeeds silently: "nothing to remove"
  /// is not an error.
  @Test
  func deletingAnUnknownSessionIdSucceeds() async throws {
    let fixture = try await Self.makeFixture(script: [.endPass])

    _ = try await fixture.harness.connection.deleteSession(
      DeleteSessionRequest(sessionId: SessionId(rawValue: syntheticSessionIdValue)))

    await fixture.close()
  }

  // MARK: - The spawned-server helpers

  /// Copies the `mcp-test-server` executable to a unique path, so a
  /// `pgrep -f` on that path matches only this case's own spawned process.
  ///
  /// - Returns: The absolute path of the copied executable.
  /// - Throws: The locator or the copy error.
  private static func copiedServerBinary() throws -> String {
    let source = try BuiltProductLocator.mcpTestServerURL()
    let directory = makeResolvedDirectory(label: "SessionLifecycleTests-server")
    let destination = directory.appendingPathComponent(
      "lifecycle-mcp-\(UUID().uuidString)", isDirectory: false)
    try FileManager.default.copyItem(at: source, to: destination)
    try FileManager.default.setAttributes(
      [.posixPermissions: executablePermissions], ofItemAtPath: destination.path)
    return destination.path
  }

  /// The project `config.yaml` that mounts one config-derived stdio MCP
  /// server over `serverCommand` in echo mode.
  ///
  /// - Parameter serverCommand: The absolute path of the server executable.
  /// - Returns: The YAML document.
  private static func mcpConfigYAML(serverCommand: String) -> String {
    """
    tools:
      mcp:
        - name: lifecycle
          command: \(serverCommand)
          args:
            - --mode
            - echo
    """
  }

  /// The ids of the running processes whose command line holds `path`.
  ///
  /// - Parameter path: The full argument `pgrep -f` matches on.
  /// - Returns: The process ids, empty when no process matches.
  /// - Throws: The spawn error when `pgrep` cannot run, or
  ///   ``ConditionWaitCancelled`` when the test is cancelled first.
  private static func serverProcessIDs(matching path: String) async throws -> [pid_t] {
    let pgrep = Process()
    pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    pgrep.arguments = ["-f", path]
    let output = Pipe()
    pgrep.standardOutput = output
    let capture = ProcessOutputCapture(watching: pgrep, readingOutputOf: output)
    defer { capture.stop() }
    try pgrep.run()
    let data = try await capture.output()
    guard pgrep.terminationStatus == pgrepMatchStatus else { return [] }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
  }
}
