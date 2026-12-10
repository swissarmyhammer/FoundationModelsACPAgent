import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// A cold `session/resume` restores the recorded nested sessions of the root, not only the root.
/// The first agent records a chain of three sessions (root, child, grandchild) and stops while the
/// child and the grandchild work. A second agent resumes the root. The restored sessions come back
/// idle, and the re-drive starts their runs after the response (``RedriveInterruptedRunsTests``).
@Suite(.closesHarnesses) struct ResumeNestedSessionsTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "ResumeNestedSessionsTests"

  /// The agent that the root session starts.
  static let childAgent = "worker"

  /// The agent that the child starts.
  static let leafAgent = "leaf"

  /// The marker of the prompt of the root session.
  private static let rootPrompt = "ROOT-RESUME-MARKER"

  /// The marker of the prompt of the child.
  private static let childPrompt = "CHILD-RESUME-MARKER"

  /// The marker of the prompt of the grandchild. It is the task prompt of the run of the
  /// grandchild.
  static let leafPrompt = "LEAF-RESUME-MARKER"

  /// The first text of the grandchild. The recording of the chain is complete when it is out.
  private static let leafStartedText = "LEAF-STARTED-TEXT"

  /// A tool of the default tool set that the test denies to the grandchild after the recording.
  /// `runCode` and `searchTools` are kept tools of each run, thus the keys cannot remove them; the
  /// `skills` tool is a plain tool of the run catalog.
  private static let deniedTool = AgentsToolTests.skillsToolName

  /// A tool that stays in the default tool set of the grandchild.
  private static let keptTool = "searchTools"

  /// What the grandchild plays in its first pass in the first agent, and the sign on the wire
  /// that the recording of the chain is complete.
  struct LeafPlay {
    /// The steps of the first pass of the grandchild.
    let steps: [ScriptedPassStep]

    /// The name of the sign, for the error of a wait that does not end.
    let sign: String

    /// Tells whether the updates of the first agent show the sign. The second argument is the
    /// root session.
    let isRecorded: @Sendable ([UpdateSessionNotification], SessionId) -> Bool

    /// The grandchild plays its first text, and then holds. The sign is that text: the
    /// grandchild is announced, and its first pass played model output.
    static var textThenHold: LeafPlay {
      LeafPlay(
        steps: [.textDelta(leafStartedText), .holdUntilReleased(ScriptedHold()), .endPass],
        sign: "the first text of the grandchild"
      ) { updates, root in
        ScriptedPromptFixture.agentText(in: updates.filter { $0.sessionId != root })
          .contains(leafStartedText)
      }
    }
  }

  /// The chain that the first agent recorded.
  struct Recording {
    /// The working directory of the chain.
    let cwd: URL

    /// The root session.
    let root: SessionId

    /// The session that the root started.
    let child: SessionId

    /// The session that the child started.
    let leaf: SessionId
  }

  /// A resumed root in a second agent.
  private struct Resumed {
    /// The second agent, with its wire.
    let fixture: ScriptedPromptFixture

    /// The chain that the resume restored.
    let recording: Recording

    /// The table of the sessions of the second agent.
    var sessions: [SessionId: ActiveSession] {
      get async { await fixture.harness.agent.sessions }
    }
  }

  // MARK: - Fixtures

  /// Records a chain of three sessions and kills the first agent while the child and the
  /// grandchild work. The history of each session is on disk as the end of a prompt writes it,
  /// with every `agents` call open. A hard kill ends the process at once: it ends no prompt and
  /// marks no call as final. The sessions are suspended, so the journal refuses a terminal event
  /// and the runs stay orphans. The first agent is never closed, and its run clock stands still
  /// (``recordChain(endsPrompt:leafPlay:forkingRoot:stopping:)``), so nothing writes after the kill.
  ///
  /// The grandchild plays ``LeafPlay/textThenHold``.
  ///
  /// - Returns: The chain.
  /// - Throws: Whatever the fixture or a wait throws.
  static func recordInterruptedChain() async throws -> Recording {
    try await recordInterruptedChain(leafPlay: .textThenHold) {}
  }

  /// Records the chain as ``recordInterruptedChain()`` does, with another play of the grandchild
  /// and a step before the kill.
  ///
  /// - Parameters:
  ///   - leafPlay: What the grandchild plays before the kill.
  ///   - forkingRoot: Whether the root of the chain is a fork (`session/fork`) of the session of
  ///     the fixture. `false` by default: the root is the session of the fixture.
  ///   - beforeKill: Runs after the sign of `leafPlay` and before the kill.
  /// - Returns: The chain.
  /// - Throws: Whatever the fixture, a wait or `beforeKill` throws.
  static func recordInterruptedChain(
    leafPlay: LeafPlay, forkingRoot: Bool = false, beforeKill: () async throws -> Void
  ) async throws -> Recording {
    try await recordChain(endsPrompt: false, leafPlay: leafPlay, forkingRoot: forkingRoot) {
      fixture in
      try await beforeKill()
      let agent = fixture.harness.agent
      for sessionId in await agent.sessions.keys {
        await agent.writeHistory(of: sessionId)
      }
      await suspendAll(of: agent)
      // A real kill ends the process; this agent stays in the test process with its sessions.
      // It ends after the test, after the second agent read the recording. Its directory lets
      // the sessions go, as the directory of an ended process, so the second agent of the same
      // recording root can restore them (card ^8q3chn7).
      await RouterRelease.releaseLiveSessions(of: agent)
      HarnessRegistry.endAfterTheCurrentTest(agent)
    }
  }

  /// Records the chain, and ends the first agent with the orderly shutdown of the process
  /// (``RoutedACPAgent/shutdown()``). The shutdown cancels nothing: it pauses the open `agents`
  /// call of each session, so the history of the chain holds no final status for them, and the
  /// journal of the run stays an orphan. The history of the chain is written, so a replay finds
  /// it.
  ///
  /// - Returns: The chain.
  /// - Throws: Whatever the fixture or a wait throws.
  static func recordShutDownChain() async throws -> Recording {
    try await recordChain { fixture in
      await fixture.harness.agent.shutdown()
      await fixture.harness.close()
    }
  }

  /// Records the chain, and ends the first agent with a user `session/close` of the root. The
  /// close cancels the open prompt, so the history of the root holds the final status
  /// `cancelled` for the `agents` call of the child. The history of the chain is written, so a
  /// replay finds it.
  ///
  /// - Returns: The chain.
  /// - Throws: Whatever the fixture or a wait throws.
  static func recordClosedChain() async throws -> Recording {
    try await recordChain { fixture in
      _ = try? await fixture.harness.connection.closeSession(
        CloseSessionRequest(sessionId: fixture.sessionId))
      await fixture.harness.close()
    }
  }

  /// Records the chain of three sessions, and ends the first agent while the child and the
  /// grandchild work.
  ///
  /// The first agent lives in the process of the test, and a killed agent is never closed. With the
  /// real clock, its `agents` calls go to the background at the end of the inline wait. The model of
  /// the child then goes on, and the child writes its old `index.md` over the end mark that the
  /// second agent wrote. A killed process writes nothing. So the run clock of the first agent stands
  /// still, and its calls wait inline for as long as the test runs (task ^ghbbv6h).
  ///
  /// - Parameters:
  ///   - endsPrompt: Whether the prompt of the root ends with the stop. A killed process never
  ///     ends it, so the call does not wait for it.
  ///   - leafPlay: What the grandchild plays. ``LeafPlay/textThenHold`` by default.
  ///   - forkingRoot: Whether the root of the chain is a fork (`session/fork`) of the session of
  ///     the fixture. `false` by default: the root is the session of the fixture.
  ///   - stopping: Ends the first agent.
  /// - Returns: The chain.
  /// - Throws: Whatever the fixture, a wait or `stopping` throws.
  private static func recordChain(
    endsPrompt: Bool = true, leafPlay: LeafPlay = .textThenHold, forkingRoot: Bool = false,
    stopping: (ScriptedPromptFixture) async throws -> Void
  ) async throws -> Recording {
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    try AgentsToolTests.writeAgent(
      named: childAgent, in: cwd, tools: AgentsToolTests.agentsToolName)
    try AgentsToolTests.writeAgent(named: leafAgent, in: cwd)
    let script: [ScriptedPassStep] = [
      .onPrompt(containing: leafPrompt, play: leafPlay.steps),
      .onPrompt(
        containing: childPrompt,
        play: [AgentsToolTests.startAgentCall(agent: leafAgent, prompt: leafPrompt), .endPass]),
      .onPrompt(
        containing: rootPrompt,
        play: [AgentsToolTests.startAgentCall(agent: childAgent, prompt: childPrompt), .endPass]),
      .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      script: script, label: label, workingDirectory: cwd, runClock: ManualRunClock())
    let root = forkingRoot ? try await fork(of: fixture) : fixture.sessionId
    let prompt = Task {
      try await fixture.harness.connection.prompt(
        AgentClientHarness.makePromptRequest(sessionId: root, text: rootPrompt))
    }
    let updates = try await fixture.collector.wait(for: leafPlay.sign) { updates in
      leafPlay.isRecorded(updates, root)
    }
    let child = try #require(AnnouncedChild.first(in: updates, on: root))
    let leaf = try #require(AnnouncedChild.first(in: updates, on: child))
    try await stopping(fixture)
    if endsPrompt {
      _ = try? await prompt.value
    }
    return Recording(cwd: cwd, root: root, child: child, leaf: leaf)
  }

  /// Sends `session/fork` for the session of `fixture`, with no cut.
  ///
  /// - Parameter fixture: The first agent.
  /// - Returns: The id of the fork.
  /// - Throws: Whatever the request throws.
  private static func fork(of fixture: ScriptedPromptFixture) async throws -> SessionId {
    try await fixture.harness.connection.forkSession(
      ForkSessionRequest(cwd: AbsolutePath(rawValue: fixture.cwd.path), sessionId: fixture.sessionId)
    ).sessionId
  }

  /// Quits an agent in order: it suspends every live session, and then closes them. A suspended
  /// session gets no ended marker, so the runs that the quit stops stay restorable.
  ///
  /// - Parameter fixture: The agent to quit.
  private static func quit(_ fixture: ScriptedPromptFixture) async {
    await suspendAll(of: fixture.harness.agent)
    await fixture.close()
  }

  /// Suspends every live session of an agent. A suspended session gets no ended marker. It does
  /// not close the sessions.
  ///
  /// - Parameter agent: The agent whose sessions are suspended.
  private static func suspendAll(of agent: RoutedACPAgent) async {
    for entry in await agent.sessions.values {
      entry.session.suspend()
    }
  }

  /// Resumes the root of `recording` in a second agent over the same working directory.
  ///
  /// - Parameter recording: The chain that the first agent recorded.
  /// - Returns: The second agent with the resumed root.
  /// - Throws: Whatever the fixture or the resume throws.
  private static func resume(_ recording: Recording) async throws -> Resumed {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(label)-second", workingDirectory: recording.cwd)
    try await resumeRoot(of: recording, on: fixture)
    return Resumed(fixture: fixture, recording: recording)
  }

  /// Sends `session/resume` for the root of `recording`.
  ///
  /// - Parameters:
  ///   - recording: The chain that the first agent recorded.
  ///   - fixture: The second agent.
  /// - Throws: Whatever the request throws.
  static func resumeRoot(
    of recording: Recording, on fixture: ScriptedPromptFixture
  ) async throws {
    _ = try await fixture.harness.connection.resumeSession(
      ResumeSessionRequest(
        cwd: AbsolutePath(rawValue: recording.cwd.path), sessionId: recording.root))
  }

  /// Waits until the `agents` call that started the restored session `session` has its final
  /// status on the stream of `parent`.
  ///
  /// The first `idle` of a restored caller is not the end of its re-drive. The end of a restored
  /// child first completes the claim of its call in the caller, and that run mail starts no
  /// answer, so the caller goes `idle`. Then a second mail wakes the caller, and it works again
  /// (`AgentRunner`, the `resultMail` of a restored run). The end that the agent names for a run
  /// is its settle (``RoutedACPAgent/settleSubagent(_:root:holds:)``): the session first takes the
  /// end of each of its sources and sends its final `idle`, and only then does the final status
  /// of the call go out on the stream of the parent. That status always comes, also for a run
  /// that failed or was cancelled.
  ///
  /// - Parameters:
  ///   - session: The restored session.
  ///   - parent: The session whose `agents` call started `session`.
  ///   - fixture: The second agent.
  /// - Throws: ``ConditionWaitCancelled`` when the test is cancelled first.
  private static func waitUntilTheRunSettled(
    _ session: SessionId, under parent: SessionId, on fixture: ScriptedPromptFixture
  ) async throws {
    let finalStatuses: Set<FoundationModelsACP.ToolCallStatus> = [.completed, .failed, .cancelled]
    _ = try await fixture.collector.wait(for: "the final status of the call of \(session.rawValue)") {
      updates in
      updates.contains { notification in
        guard notification.sessionId == parent, case .toolCallUpdate(let call) = notification.update,
          case .value(let status) = call.status
        else {
          return false
        }
        return finalStatuses.contains(status)
      }
    }
  }

  /// The names of the tools that the session offers to its model. The recorded names are in the
  /// `index.md` and in the transcript, so the test reads the tools that the restore gave the
  /// Router session.
  ///
  /// - Parameter session: The session.
  /// - Returns: The names.
  private static func toolNames(of session: ActiveSession) throws -> Set<String> {
    let actor = try #require(session.session as? RoutedSessionActor)
    return Set(actor.tools.map(\.name))
  }

  // MARK: - The tree

  /// The launcher of the session directory restores a recorded fork by its own id. The restore
  /// claims the run of the fork with the id of the fork, so the child that the fork started comes
  /// back as a session nested in the fork.
  @Test
  func aLauncherRestoreOfAForkRestoresTheChildOfTheFork() async throws {
    let recording = try await Self.recordInterruptedChain(
      leafPlay: .textThenHold, forkingRoot: true
    ) {}
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(Self.label)-fork-second", workingDirectory: recording.cwd)

    _ = try await AgentSessionLauncher(agent: fixture.harness.agent).restoreSession(
      id: try recording.root.ulid())
    let sessions = await fixture.harness.agent.sessions
    await fixture.close()

    #expect(sessions[recording.child]?.parentSessionId == recording.root)
  }

  /// The child and the grandchild come back as sessions, each with its parent.
  @Test
  func aColdResumeRestoresTheChainWithEachParent() async throws {
    let resumed = try await Self.resume(try await Self.recordInterruptedChain())
    let recording = resumed.recording

    let sessions = await resumed.sessions

    #expect(sessions[recording.child]?.parentSessionId == recording.root)
    #expect(sessions[recording.leaf]?.parentSessionId == recording.child)
    #expect(sessions[recording.root]?.children == [recording.child])
    await resumed.fixture.close()
  }

  /// Every restored session is idle again when its re-driven run ends: the ledger of the session
  /// does not stay busy after the re-drive.
  @Test
  func everyRestoredChildIsIdleWhenItsRedrivenRunEnds() async throws {
    let resumed = try await Self.resume(try await Self.recordInterruptedChain())
    let recording = resumed.recording

    let sessions = await resumed.sessions
    let child = try #require(sessions[recording.child])
    let leaf = try #require(sessions[recording.leaf])
    try await Self.waitUntilTheRunSettled(
      recording.leaf, under: recording.child, on: resumed.fixture)
    try await Self.waitUntilTheRunSettled(
      recording.child, under: recording.root, on: resumed.fixture)

    #expect(await child.stateLedger.isIdle)
    #expect(await leaf.stateLedger.isIdle)
    await resumed.fixture.close()
  }

  /// The ACP id of a restored child is its Router id, and it is the same in the next process: the
  /// second agent quits, and a third agent resumes the same root.
  @Test
  func theIdsOfTheChildrenAreTheSameAfterASecondResume() async throws {
    let recording = try await Self.recordInterruptedChain()
    await Self.quit(try await Self.resume(recording).fixture)

    let third = try await Self.resume(recording)
    let sessions = await third.sessions

    #expect(sessions[recording.child]?.parentSessionId == recording.root)
    #expect(sessions[recording.leaf]?.parentSessionId == recording.child)
    await third.fixture.close()
  }

  // MARK: - The tools

  /// A restored child has the tools of the current definition. The recording gave the grandchild
  /// all the default tools. The definition denies one of them before the resume.
  @Test
  func aRestoredChildFollowsTheCurrentDisallowedTools() async throws {
    let recording = try await Self.recordInterruptedChain()
    try AgentsToolTests.writeAgent(
      named: Self.leafAgent, in: recording.cwd, disallowedTools: Self.deniedTool)

    let resumed = try await Self.resume(recording)
    let leaf = try #require(await resumed.sessions[recording.leaf])
    let names = try Self.toolNames(of: leaf)

    #expect(!names.contains(Self.deniedTool))
    #expect(names.contains(Self.keptTool))
    await resumed.fixture.close()
  }

  // MARK: - A child that does not restore

  /// A child whose definition is gone is not restored, and the root still resumes. The
  /// grandchild of that child has no caller to return to, so it is not restored either.
  @Test
  func aChildWhoseDefinitionIsGoneIsNotRestoredAndTheRootResumes() async throws {
    let recording = try await Self.recordInterruptedChain()
    try AgentsToolTests.removeAgent(named: Self.childAgent, in: recording.cwd)

    let resumed = try await Self.resume(recording)
    let sessions = await resumed.sessions

    #expect(sessions[recording.root] != nil)
    #expect(sessions[recording.child] == nil)
    #expect(sessions[recording.leaf] == nil)
    await resumed.fixture.close()
  }

  /// The failure of the child is kept on the root for the child sync task.
  @Test
  func theFailureOfAChildIsKeptOnTheRoot() async throws {
    let recording = try await Self.recordInterruptedChain()
    try AgentsToolTests.removeAgent(named: Self.childAgent, in: recording.cwd)

    let resumed = try await Self.resume(recording)
    let failed = await resumed.sessions[recording.root]?.nestedRestore?.failed

    #expect(
      failed?.map(\.child.sessionID.description) == [
        recording.child.rawValue, recording.leaf.rawValue,
      ])
    await resumed.fixture.close()
  }

  // MARK: - The close

  /// `session/close` of the root closes the restored children.
  @Test
  func closingTheRootClosesTheRestoredChildren() async throws {
    let resumed = try await Self.resume(try await Self.recordInterruptedChain())
    let recording = resumed.recording
    try #require(await resumed.sessions[recording.child] != nil)
    try #require(await resumed.sessions[recording.leaf] != nil)

    _ = try await resumed.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: recording.root))
    let sessions = await resumed.sessions

    #expect(sessions[recording.child] == nil)
    #expect(sessions[recording.leaf] == nil)
    await resumed.fixture.close()
  }

  // MARK: - The snapshot timeline

  /// The root, the restored child and the restored grandchild share the one snapshot session key
  /// of the project, so the three sessions see one timeline.
  @Test
  func theRestoredSessionsShareTheSnapshotKeyOfTheRoot() async throws {
    let resumed = try await Self.resume(try await Self.recordInterruptedChain())
    let recording = resumed.recording
    let keys = SnapshotSessionKeys.shared

    let rootKey = try #require(keys.sessionKey(of: recording.root.rawValue))

    #expect(keys.sessionKey(of: recording.child.rawValue) == rootKey)
    #expect(keys.sessionKey(of: recording.leaf.rawValue) == rootKey)
    await resumed.fixture.close()
  }
}
