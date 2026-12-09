import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The state that a cold `session/resume` gives a restored nested run that the agent drives
/// again (decision of testudoapp-75). The first agent records a chain of three sessions (root,
/// child, grandchild) and stops while the child and the grandchild work: with the orderly
/// shutdown, or with a kill. A second agent resumes the root, and drives the restored runs again.
///
/// A restored run that the agent drives again is work. So its snapshot after the response says
/// `running`, and no `idle` comes on its own stream before its `running`. The sessions that wait
/// for it (its callers, up to the root) are not idle with noWork either. A session that has really
/// no work still gets idle with noWork.
@Suite(.closesHarnesses) struct RestoredRunStateTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RestoredRunStateTests"

  /// The text for a person of the error that a restored run gives its caller after its end mark
  /// failed: Agents `AgentRunEndError.notSaved(reason:)` (Agents c6883bf, card ^fqdjsh5). The
  /// type is internal to Agents, thus the test names the text.
  private static let notSavedPersonText = "The end of this run couldn’t be saved."

  /// The error that the injected end mark of the child throws.
  private struct InjectedMarkError: Error {}

  /// How the end mark of the re-driven child fails (card ^fqdjsh5).
  enum MarkFailure: CaseIterable, Sendable {
    /// The check before the mark throws (``RoutedACPAgent/useSessionEndFault(_:)``).
    case injected

    /// The folder of the child cannot be written, so the save of its `index.md` fails, as on a
    /// full disk or a folder with no write permission.
    case readOnlyFolder
  }

  /// A step of a test after the response of the resume: it gets the second agent and the chain.
  typealias AfterResponse = (ScriptedPromptFixture, ResumeNestedSessionsTests.Recording)
    async throws -> Void

  /// The permissions of a folder that a test makes read-only: read and search for each user.
  private static let readOnlyFolderMode = 0o555

  /// The seconds that a read of the wire waits for its last event. A read that does not settle
  /// in this time fails the test.
  private static let readWaitSeconds = 30

  /// How the first agent stopped while the child and the grandchild worked.
  enum Stop: CaseIterable, Sendable {
    /// The orderly shutdown of the process.
    case shutDown

    /// A hard kill of the process.
    case kill

    /// Records the chain and stops the first agent this way.
    ///
    /// - Returns: The chain.
    /// - Throws: Whatever the fixture or a wait throws.
    func record() async throws -> ResumeNestedSessionsTests.Recording {
      switch self {
      case .shutDown:
        return try await ResumeNestedSessionsTests.recordShutDownChain()
      case .kill:
        return try await ResumeNestedSessionsTests.recordInterruptedChain()
      }
    }
  }

  /// The wire of one resume.
  private struct Wire {
    /// The second agent.
    let fixture: ScriptedPromptFixture

    /// The chain that the first agent recorded.
    let recording: ResumeNestedSessionsTests.Recording

    /// The request, the updates and the response, in wire order.
    let trace: [WireTraceEvent]

    /// The position of the response.
    var responsePosition: Int {
      trace.firstIndex(where: \.isResumeResponse) ?? trace.count
    }

    /// The trace in words, one line for each event. A failed expectation shows it.
    var traceDescription: String {
      trace.enumerated().map { position, event in
        "\(position): \(event)"
      }.joined(separator: "\n")
    }

    /// The state of the first announcement of `child` after the response: its snapshot.
    ///
    /// - Parameter child: The child.
    /// - Returns: The state, or `nil` when the wire holds no such snapshot.
    func snapshotState(of child: SessionId) -> StateUpdate? {
      trace[responsePosition...].lazy.compactMap { $0.announcedState(of: child) }.first
    }

    /// Every `state_update` on the stream of `session`, in wire order.
    ///
    /// - Parameter session: The session.
    /// - Returns: The states.
    func ownStates(of session: SessionId) -> [StateUpdate] {
      trace.compactMap { $0.ownState(of: session) }
    }

    /// Every state on the wire that tells the state of `session`: its own `state_update`s and the
    /// states of its announcements, in wire order.
    ///
    /// - Parameter session: The session.
    /// - Returns: The states.
    func states(of session: SessionId) -> [StateUpdate] {
      trace.compactMap { event in
        event.ownState(of: session) ?? event.announcedState(of: session)
      }
    }
  }

  // MARK: - Fixtures

  /// Resumes the root of `recording` in a second agent, and reads the wire up to the first event
  /// after the response that `settledBy` accepts. The model of the second agent ends each pass at
  /// once, so the restored runs end on their own.
  ///
  /// - Parameters:
  ///   - recording: The chain that the first agent recorded.
  ///   - failedMark: The session whose end mark throws ``InjectedMarkError``, or `nil` (the
  ///     default) for no failed mark.
  ///   - recorder: The recorder of each prompt of the model of the second agent, or `nil` (the
  ///     default) for none.
  ///   - afterResponse: A step after the response of the resume, while the read goes on, or
  ///     `nil` (the default) for none.
  ///   - settledBy: Tells the last event of the read.
  /// - Returns: The wire of the resume.
  /// - Throws: Whatever the fixture, the request or `afterResponse` throws.
  private static func resume(
    _ recording: ResumeNestedSessionsTests.Recording, failedMark: SessionId? = nil,
    recorder: PromptRecorder? = nil,
    afterResponse: AfterResponse? = nil,
    settledBy: (@Sendable (WireTraceEvent) -> Bool)?
  ) async throws -> Wire {
    let fixture = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(label)-second", workingDirectory: recording.cwd,
      recorder: recorder)
    if let failedMark {
      await fixture.harness.agent.useSessionEndFault { session in
        if session.description == failedMark.rawValue {
          throw InjectedMarkError()
        }
      }
    }
    let connection = fixture.harness.connection
    let subscription = fixture.subscribeToTheResumeWire()
    let first = WireTraceEvent.resumeRequest(id: .number(1), sessionId: recording.root)
    let request = ResumeSessionRequest(
      cwd: AbsolutePath(rawValue: recording.cwd.path), sessionId: recording.root)
    let trace = try await subscription.readResumeTrace(
      startingWith: [first], settledBy: settledBy, timeout: .seconds(readWaitSeconds)
    ) {
      _ = try await connection.resumeSession(request)
      try await afterResponse?(fixture, recording)
    }
    return Wire(fixture: fixture, recording: recording, trace: trace)
  }

  /// Records the chain, resumes it, and reads the wire up to the own `state_update` of the
  /// grandchild: the last send of the sync of the children.
  ///
  /// - Parameters:
  ///   - stop: How the first agent stopped.
  ///   - injectsAMarkError: `true` when the end mark of the child throws ``InjectedMarkError``.
  ///     The default is `false`.
  /// - Returns: The wire of the resume.
  /// - Throws: Whatever the fixture or the request throws.
  private static func resumeUpToTheSync(after stop: Stop, injectsAMarkError: Bool = false)
    async throws -> Wire
  {
    let recording = try await stop.record()
    let leaf = recording.leaf
    return try await resume(recording, failedMark: injectsAMarkError ? recording.child : nil) {
      $0.ownState(of: leaf) != nil
    }
  }

  /// Records the chain, resumes it, and reads the wire until the root says idle with noWork and
  /// lists no background work: the whole tree has no work.
  ///
  /// - Parameters:
  ///   - stop: How the first agent stopped.
  ///   - markFailure: How the end mark of the child fails, or `nil` (the default) for a mark that
  ///     succeeds. A read-only folder gets its permissions back after the read.
  ///   - recorder: The recorder of each prompt of the model, or `nil` (the default) for none.
  ///   - afterResponse: A step after the response of the resume, or `nil` (the default) for none.
  /// - Returns: The wire of the resume.
  /// - Throws: Whatever the fixture, the request or a change of permissions throws.
  private static func resumeUntilTheTreeHasNoWork(
    after stop: Stop, markFailure: MarkFailure? = nil, recorder: PromptRecorder? = nil,
    afterResponse: AfterResponse? = nil
  ) async throws -> Wire {
    let recording = try await stop.record()
    let root = recording.root
    var restoredMode: (folder: URL, mode: NSNumber)?
    if markFailure == .readOnlyFolder {
      let folder = try childFolder(of: recording)
      let mode = try #require(
        try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions]
          as? NSNumber)
      try FileManager.default.setAttributes(
        [.posixPermissions: readOnlyFolderMode], ofItemAtPath: folder.path)
      restoredMode = (folder, mode)
    }
    defer {
      if let restoredMode {
        try? FileManager.default.setAttributes(
          [.posixPermissions: restoredMode.mode], ofItemAtPath: restoredMode.folder.path)
      }
    }
    return try await resume(
      recording, failedMark: markFailure == .injected ? recording.child : nil, recorder: recorder,
      afterResponse: afterResponse
    ) { event in
      guard let state = event.ownState(of: root) else {
        return false
      }
      return state.saysNoWork && state.backgroundList.isEmpty
    }
  }

  /// The recorded folder of the child of `recording`, at any depth under the recording root of
  /// its working directory (`<cwd>/.<dotfolder>/transcripts/`).
  ///
  /// - Parameter recording: The chain.
  /// - Returns: The folder.
  /// - Throws: A failed `#require` when no folder has the id of the child.
  private static func childFolder(of recording: ResumeNestedSessionsTests.Recording) throws -> URL {
    let root = recording.cwd
      .appendingPathComponent(".\(AgentClientHarness.dotfolderName)", isDirectory: true)
      .appendingPathComponent(TranscriptRoot.transcriptsDirectoryName, isDirectory: true)
    let folders = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
      .compactMap { $0 as? URL } ?? []
    return try #require(folders.first { $0.lastPathComponent == recording.child.rawValue })
  }

  // MARK: - A restored run that the agent drives again

  /// The snapshot of a restored run after the response says `running`.
  @Test(arguments: Stop.allCases, [false, true])
  func theSnapshotOfARestoredRunSaysRunning(after stop: Stop, isLeaf: Bool) async throws {
    let wire = try await Self.resumeUpToTheSync(after: stop)
    let run = isLeaf ? wire.recording.leaf : wire.recording.child

    let state = try #require(wire.snapshotState(of: run), "\(wire.traceDescription)")

    #expect(state.isRunning, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  /// The first own `state_update` of a restored run is `running`: no `idle` comes before it.
  @Test(arguments: Stop.allCases, [false, true])
  func aRestoredRunSendsNoIdleBeforeItsRunning(after stop: Stop, isLeaf: Bool) async throws {
    let wire = try await Self.resumeUpToTheSync(after: stop)
    let run = isLeaf ? wire.recording.leaf : wire.recording.child

    let first = try #require(wire.ownStates(of: run).first, "\(wire.traceDescription)")

    #expect(first.isRunning, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  /// The root waits for its restored child. No state of the root says idle with noWork while the
  /// restored runs wait for their re-drive: before the response, and in the sync after it.
  @Test(arguments: Stop.allCases)
  func theRootThatWaitsForARestoredRunIsNotIdleWithNoWork(after stop: Stop) async throws {
    let wire = try await Self.resumeUpToTheSync(after: stop)

    let states = wire.states(of: wire.recording.root)
    try #require(!states.isEmpty, "\(wire.traceDescription)")

    let noWork = states.filter(\.saysNoWork)

    #expect(noWork.isEmpty, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  // MARK: - A session with no work

  /// When the re-driven runs end, the grandchild says idle with noWork: it has no work now.
  @Test(arguments: Stop.allCases)
  func aRestoredRunThatEndedSaysIdleWithNoWork(after stop: Stop) async throws {
    let wire = try await Self.resumeUntilTheTreeHasNoWork(after: stop)

    let last = try #require(
      wire.ownStates(of: wire.recording.leaf).last, "\(wire.traceDescription)")

    #expect(last.saysNoWork, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  /// When the re-driven runs end, the root that waited for them says idle with noWork and lists
  /// no work: the hold of the restore ended with the work of the root.
  @Test(arguments: Stop.allCases)
  func theRootSaysIdleWithNoWorkWhenTheRedrivenRunsEnd(after stop: Stop) async throws {
    let wire = try await Self.resumeUntilTheTreeHasNoWork(after: stop)

    let last = try #require(
      wire.ownStates(of: wire.recording.root).last, "\(wire.traceDescription)")

    #expect(last.saysNoWork && last.backgroundList.isEmpty, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  /// When the end mark of the re-driven child fails (an injected error, or a save of its
  /// `index.md` in a folder that cannot be written), the root that waited for it still says idle with noWork and lists no work: the
  /// claim of the caller completes also after a failed mark (Agents c6883bf, card ^fqdjsh5).
  @Test(arguments: Stop.allCases, MarkFailure.allCases)
  func theRootSaysIdleWithNoWorkWhenTheEndMarkOfTheChildFails(
    after stop: Stop, failure: MarkFailure
  ) async throws {
    let wire = try await Self.resumeUntilTheTreeHasNoWork(after: stop, markFailure: failure)

    let last = try #require(
      wire.ownStates(of: wire.recording.root).last, "\(wire.traceDescription)")

    #expect(last.saysNoWork && last.backgroundList.isEmpty, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  /// When the end mark of the re-driven child fails, its caller gets the text for a person of
  /// the error after the result of the run (card ^fqdjsh5). The caller is the model of the root:
  /// the completion of its claimed call reaches the model as the result of that call, in a pass
  /// after the tree has no work. The test waits for that prompt (`PromptRecorder`), and the
  /// prompt holds the text.
  @Test(arguments: Stop.allCases, MarkFailure.allCases)
  func theCallerGetsThePersonTextWhenTheEndMarkOfTheChildFails(
    after stop: Stop, failure: MarkFailure
  ) async throws {
    let recorder = PromptRecorder()
    let wire = try await Self.resumeUntilTheTreeHasNoWork(
      after: stop, markFailure: failure, recorder: recorder)

    let prompt = await recorder.firstPrompt(containing: Self.notSavedPersonText)

    #expect(prompt.contains(Self.notSavedPersonText))
    await wire.fixture.close()
  }

  /// A `session/cancel` of the root at once after the resume, while the re-driven child has a
  /// failed end mark, ends with the root idle with noWork and no work listed (card ^fqdjsh5).
  @Test(arguments: Stop.allCases)
  func aCancelOfTheRootEndsWithNoWorkWhenTheEndMarkOfTheChildFails(after stop: Stop)
    async throws
  {
    let wire = try await Self.resumeUntilTheTreeHasNoWork(after: stop, markFailure: .injected) {
      fixture, recording in
      try await fixture.harness.connection.sessionCancel(
        CancelSessionNotification(sessionId: recording.root))
    }

    let last = try #require(
      wire.ownStates(of: wire.recording.root).last, "\(wire.traceDescription)")

    #expect(last.saysNoWork && last.backgroundList.isEmpty, "\(wire.traceDescription)")
    await wire.fixture.close()
  }

  /// A `session/close` of the root, while the re-driven child has a failed end mark, leaves no
  /// open session of the chain in the agent (card ^fqdjsh5).
  @Test(arguments: Stop.allCases)
  func aCloseOfTheRootLeavesNoOpenSessionOfTheChainWhenTheEndMarkOfTheChildFails(after stop: Stop)
    async throws
  {
    let wire = try await Self.resumeUpToTheSync(after: stop, injectsAMarkError: true)
    let recording = wire.recording
    let chain: Set = [recording.root, recording.child, recording.leaf]

    _ = try await wire.fixture.harness.connection.closeSession(
      CloseSessionRequest(sessionId: recording.root))
    let open = await wire.fixture.harness.agent.sessions
      .filter { chain.contains($0.key) && !$0.value.isClosed }.keys

    #expect(open.isEmpty, "\(Array(open))")
    await wire.fixture.close()
  }

  /// A resumed root with no interrupted run has no work: its state before the response says idle
  /// with noWork. The user closed the root in the first agent, so the call of the child is final
  /// and nothing is driven again.
  @Test
  func aResumedRootWithNoRestoredRunSaysIdleWithNoWork() async throws {
    let recording = try await ResumeNestedSessionsTests.recordClosedChain()
    let wire = try await Self.resume(recording, settledBy: nil)

    let state = try #require(wire.ownStates(of: recording.root).last, "\(wire.traceDescription)")

    #expect(state.saysNoWork, "\(wire.traceDescription)")
    await wire.fixture.close()
  }
}

extension WireTraceEvent {
  /// The state of this event when it is a `state_update` on the stream of `session`.
  ///
  /// - Parameter session: The session.
  /// - Returns: The state, or `nil` for any other event.
  fileprivate func ownState(of session: SessionId) -> StateUpdate? {
    guard case .update(session, .stateUpdate(let state)) = self else {
      return nil
    }
    return state
  }

  /// The state of this event when it is an announcement of `child` that carries a state.
  ///
  /// - Parameter child: The child.
  /// - Returns: The state, or `nil` for any other event.
  fileprivate func announcedState(of child: SessionId) -> StateUpdate? {
    guard case .update(_, let update) = self, let announcement = update.announcement,
      announcement.sessionId == child, case .value(let state) = announcement.state
    else {
      return nil
    }
    return state
  }
}

extension StateUpdate {
  /// Whether this state is `running`.
  fileprivate var isRunning: Bool {
    if case .running = self {
      return true
    }
    return false
  }

  /// Whether this state is an `idle` that says that the session has no work.
  fileprivate var saysNoWork: Bool {
    if case .idle(let idle) = self {
      return idle.saysNoWork
    }
    return false
  }

  /// The background list of this state, or an empty list for a state with none.
  fileprivate var backgroundList: [BackgroundWork] {
    switch self {
    case .running(let running):
      return running.background ?? []
    case .idle(let idle):
      return idle.background ?? []
    case .requiresAction(let action):
      return action.background ?? []
    case .unknown:
      return []
    }
  }
}
