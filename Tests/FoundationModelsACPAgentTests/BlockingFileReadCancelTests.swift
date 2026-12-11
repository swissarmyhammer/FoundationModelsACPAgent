import Darwin
import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// A session open never waits with no end for a blocking file read (card
/// ^bzk6xe7).
///
/// A coordinated read (`NSFileCoordinator`) waits until each file presenter
/// and each sync engine with a claim on the item lets it go. A claim that is
/// never let go makes the read wait for ever. The read runs on the queue of
/// ``BlockingFileReads``. The wait of the task ends on the cancel: the task
/// gets a cancel error at once, and the late result of the read is dropped.
/// The read of the root `AGENT.md` ends on the cancel too.
///
/// Each wait of a test waits for an event of a gate, and uses no clock. A
/// test of a cancelled wait opens the gate after `cancel()` returned. The cancel
/// error is then the answer of the caller already; a product that waits for
/// the end of the read gives the late result, and the test fails.
@Suite(.closesHarnesses) struct BlockingFileReadCancelTests {
  /// The prefix of the directory labels of this suite.
  private static let label = "BlockingFileReadCancelTests"

  /// The id of the project agent, whose file each build of the agent
  /// registry reads.
  private static let projectAgentID = "reader"

  /// The `name` key of the root `AGENT.md` of the working directory of the
  /// session tests.
  fileprivate static let folderAgentName = "folder"

  /// The value that held work gives when its gate opens.
  private static let lateValue = 7

  /// The name of the system value of the most worker threads of the
  /// dispatch queues that are not overcommit queues, as the concurrent
  /// queue of ``BlockingFileReads``: `kern.wq_max_constrained_threads`
  /// (`sysctl(8)`; 150 on a Mac with 30 cores, 160 on a Mac with 32).
  private static let threadLimitName = "kern.wq_max_constrained_threads"

  // MARK: - The work on the read executor

  /// More reads than the queue has threads all finish, and each caller gets
  /// the value of its own read: a read waits for a thread, and it never
  /// starves.
  @Test func moreReadsThanTheQueueHasThreadsAllFinish() async throws {
    let count = try Self.threadLimit() + 1
    let gate = ReadGate()
    defer { gate.open() }
    let callers = WatchedValue(0)
    let values = try await withThrowingTaskGroup(of: Int.self) { group in
      for index in 0..<count {
        group.addTask {
          callers.update { $0 += 1 }
          return try await BlockingFileReads.withReadExecutor { () async -> Int in
            gate.pass()
            return index
          }
        }
      }
      _ = try await callers.wait(for: "each caller of a read") { $0 == count }
      gate.open()
      return try await group.reduce(into: [Int]()) { $0.append($1) }
    }

    #expect(values.sorted() == Array(0..<count))
  }

  /// Async work on the executor of the reads that blocks gives the cancel
  /// error to the waiting task at once.
  @Test func cancelledWorkOnTheReadExecutorIsAnsweredAtOnce() async throws {
    let gate = ReadGate()
    defer { gate.open() }
    let work = Task {
      try await BlockingFileReads.withReadExecutor { () async -> Int in
        gate.pass()
        return Self.lateValue
      }
    }
    _ = try await gate.enteredReads.wait(for: "the work in the gate") { $0 == 1 }

    work.cancel()
    gate.open()

    await #expect(throws: CancellationError.self) { try await work.value }
  }

  /// The late result of cancelled work on the executor of the reads runs
  /// the end action: the caller that dropped the result ends what the work
  /// started, for example the watch of a loaded agent registry.
  @Test func theLateResultOfCancelledWorkRunsTheEndAction() async throws {
    let gate = ReadGate()
    defer { gate.open() }
    let endActions = WatchedValue(0)
    let work = Task {
      try await BlockingFileReads.withReadExecutor(
        { () async -> Int in
          gate.pass()
          return Self.lateValue
        },
        afterLateResult: { endActions.update { $0 += 1 } })
    }
    _ = try await gate.enteredReads.wait(for: "the work in the gate") { $0 == 1 }
    work.cancel()
    gate.open()
    let count = try await endActions.wait(for: "the end action of the late result") { $0 > 0 }

    #expect(count == 1)
  }

  /// An agent registry whose load was cancelled stops to watch when its
  /// late load ends: it follows no change stream, so it keeps no file
  /// presenter.
  ///
  /// A released registry stops to watch too. So the ``ReloadHold`` keeps a
  /// reload of the registry, and the reload keeps the registry: only the
  /// stop of the late result ends its stream.
  @Test func aCancelledRegistryLoadStopsTheLateRegistry() async throws {
    let gate = ReadGate()
    let hold = ReloadHold()
    defer {
      gate.open()
      hold.release()
    }
    let source = ProbingConflictVersionSource(reloadHold: hold, readGate: gate)
    let workingDirectory = makeResolvedDirectory(label: "\(Self.label)-load")
    try AgentFolderFixture.writeProjectAgent(id: Self.projectAgentID, in: workingDirectory)
    let context = try await CatalogRegistryFixture.makeContext(
      workingDirectory: workingDirectory, configuration: StubProfileConfiguration.configuration,
      agentConflictVersions: source,
      folderWatcher: FolderWatcher(events: GivenFolderEvents(), clock: GivenClock()))
    let load = Task {
      _ = try await AgentsComposition.loadedAgentRegistry(
        context: context.groups, marketplaces: nil)
    }
    _ = try await gate.enteredReads.wait(for: "the read of the load") { $0 == 1 }
    try #require(source.liveChangeStreams.value == 1)

    load.cancel()
    gate.open()
    await #expect(throws: CancellationError.self) { try await load.value }
    _ = try await source.endedChangeStreams.wait(for: "the stop of the late registry") { $0 == 1 }

    #expect(source.liveChangeStreams.value == 0)
  }

  // MARK: - The read of the agent file

  /// A cancel ends the coordinated read of the root `AGENT.md` too, and not
  /// only the wait for it: the read ends while the presenter still holds the
  /// file. So a claim that is never let go holds no thread.
  @Test func aCancelledResolutionEndsTheReadOfTheAgentFile() async throws {
    let gate = ReadGate()
    let workingDirectory = makeResolvedDirectory(label: "\(Self.label)-read")
    try AgentFolderFixture.writeAgent(named: Self.folderAgentName, in: workingDirectory)
    let presenter = ItemHoldingPresenter(
      of: workingDirectory.appendingPathComponent(AgentFolderFixture.documentName),
      claim: .holdReads(gate))
    defer {
      gate.open()
      presenter.remove()
    }
    let endedReads = WatchedValue(0)
    let resolution = Task {
      try await SessionAgentResolution.resolve(
        requested: nil, catalog: AgentRegistry(layers: [], watchService: nil).catalog(),
        workingDirectory: workingDirectory, layerRoots: [],
        readRootAgent: { folder, id in
          defer { endedReads.update { $0 += 1 } }
          return try await SessionAgentResolution.coordinatedRootAgentReader(folder, id)
        })
    }
    _ = try await gate.enteredReads.wait(for: "the read of the AGENT.md") { $0 == 1 }

    resolution.cancel()

    _ = try await endedReads.wait(for: "the end of the held read") { $0 == 1 }
    await #expect(throws: CancellationError.self) { try await resolution.value }
  }

  // MARK: - The session open

  /// A session open whose `AGENT.md` a file presenter holds ends with a
  /// cancel error at once when its task is cancelled.
  @Test func aHeldSessionOpenEndsWithACancelErrorOnCancel() async throws {
    let gate = ReadGate()
    let held = try await HeldSessionOpen.start(
      label: "\(Self.label)-cancel", gate: gate, claim: .holdThenFailSaves(gate))
    defer { held.end() }

    held.open.cancel()
    gate.open()

    await #expect(throws: CancellationError.self) { try await held.open.value }
  }

  /// After the presenter lets the file go, a new session open in the same
  /// folder succeeds.
  @Test func aSessionOpenAfterTheHoldEndsSucceeds() async throws {
    let gate = ReadGate()
    let held = try await HeldSessionOpen.start(
      label: "\(Self.label)-again", gate: gate, claim: .holdReads(gate))
    defer { held.end() }
    held.open.cancel()
    gate.open()
    _ = await held.open.result

    let response = try await held.agent.newSession(
      AgentClientHarness.makeNewSessionRequest(cwd: held.workingDirectory))

    #expect(!response.sessionId.rawValue.isEmpty)
  }

  /// A session open whose `AGENT.md` cannot be read answers with the coded
  /// error of an agent file that cannot be read: the internal error kind,
  /// and ``RequestError/unreadableSessionAgentCode`` in `data.code`.
  @Test func anUnreadableAgentFileGivesACodedErrorToTheSessionOpen() async throws {
    let label = "\(Self.label)-open"
    let unreadable = try UnreadableAgentFolder(label: label)
    defer { unreadable.presenter.remove() }
    let agent = try await AgentClientHarness.makeInitializedAgent(label: label)

    let error = await #expect(throws: RequestError.self) {
      try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: unreadable.folder))
    }

    #expect(error?.code == .internalError)
    #expect(jsonObject(of: error?.data)?["code"] == .string(RequestError.unreadableSessionAgentCode))
  }

  /// The resolution of the agent of a session gives the coded error, and
  /// not the default agent, when the `AGENT.md` of the working directory
  /// cannot be read.
  @Test func anUnreadableAgentFileGivesACodedErrorToTheResolution() async throws {
    let error = try await Self.resolutionError(label: "\(Self.label)-resolve")

    #expect(jsonObject(of: error.data)?["code"] == .string(RequestError.unreadableSessionAgentCode))
  }

  /// The error of an agent file that cannot be read is of the internal
  /// error kind, as the other coded internal errors of the agent.
  @Test func anUnreadableAgentFileGivesTheInternalErrorKind() async throws {
    let error = try await Self.resolutionError(label: "\(Self.label)-kind")

    #expect(error.code == .internalError)
  }

  /// The text for the person in `data.message` names the file relative to
  /// the project, and holds no absolute path.
  @Test func theMessageOfAnUnreadableAgentFileHoldsNoAbsolutePath() async throws {
    let error = try await Self.resolutionError(label: "\(Self.label)-message")
    let message = try #require(jsonString(of: jsonObject(of: error.data)?["message"]))

    #expect(message.contains(AgentFolderFixture.documentName) && !message.contains("/"))
  }

  // MARK: - Helpers

  /// Resolves the agent of a session in a folder whose `AGENT.md` cannot be
  /// read, and gives the error of the resolution.
  ///
  /// - Parameter label: The label of the folder.
  /// - Returns: The error.
  /// - Throws: The error of the folder, or a failed `#require` when the
  ///   resolution gives no `RequestError`.
  private static func resolutionError(label: String) async throws -> RequestError {
    let unreadable = try UnreadableAgentFolder(label: label)
    defer { unreadable.presenter.remove() }
    let error = await #expect(throws: RequestError.self) {
      _ = try await SessionAgentResolution.resolve(
        requested: nil, catalog: AgentRegistry(layers: [], watchService: nil).catalog(),
        workingDirectory: unreadable.folder, layerRoots: [])
    }
    return try #require(error)
  }

  /// Reads the most worker threads of a queue that is not an overcommit
  /// queue (``threadLimitName``).
  ///
  /// - Returns: The limit.
  /// - Throws: A failed `#require` when the system has no such value.
  private static func threadLimit() throws -> Int {
    var limit: Int32 = 0
    var size = MemoryLayout<Int32>.size
    let status = sysctlbyname(threadLimitName, &limit, &size, nil, 0)
    try #require(status == 0)
    return Int(limit)
  }
}

/// A `session/new` of an initialized stub agent whose read of the root
/// `AGENT.md` of the working directory waits: a file presenter holds the
/// file at a gate.
private struct HeldSessionOpen {
  /// The agent of the session.
  let agent: RoutedACPAgent

  /// The working directory of the session.
  let workingDirectory: URL

  /// The presenter that holds the `AGENT.md`.
  let presenter: ItemHoldingPresenter

  /// The gate of the presenter.
  let gate: ReadGate

  /// The task of the `session/new`.
  let open: Task<NewSessionResponse, any Error>

  /// Writes the `AGENT.md`, holds it with a presenter, starts the
  /// `session/new`, and waits until its read waits at the gate.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - gate: The gate of the presenter.
  ///   - claim: The claim of the presenter on the read, which holds the read
  ///     at `gate`.
  /// - Returns: The open that waits.
  /// - Throws: The error of the write or of the agent start, or a cancelled
  ///   wait.
  static func start(
    label: String, gate: ReadGate, claim: ItemHoldingPresenter.Claim
  ) async throws -> HeldSessionOpen {
    let workingDirectory = makeResolvedDirectory(label: label)
    try AgentFolderFixture.writeAgent(
      named: BlockingFileReadCancelTests.folderAgentName, in: workingDirectory)
    let agent = try await AgentClientHarness.makeInitializedAgent(label: label)
    let presenter = ItemHoldingPresenter(
      of: workingDirectory.appendingPathComponent(AgentFolderFixture.documentName),
      claim: claim)
    let open = Task {
      try await agent.newSession(AgentClientHarness.makeNewSessionRequest(cwd: workingDirectory))
    }
    let held = HeldSessionOpen(
      agent: agent, workingDirectory: workingDirectory, presenter: presenter, gate: gate,
      open: open)
    do {
      _ = try await gate.enteredReads.wait(for: "the read of the AGENT.md") { $0 == 1 }
    } catch {
      held.end()
      throw error
    }
    return held
  }

  /// Opens the gate, cancels the open, and removes the presenter. Each exit
  /// path of a test calls it, so no thread stays at the gate.
  func end() {
    gate.open()
    open.cancel()
    presenter.remove()
  }
}

/// A folder whose root `AGENT.md` cannot be read: a file presenter fails
/// the save before each coordinated read of the file.
private struct UnreadableAgentFolder {
  /// The folder.
  let folder: URL

  /// The presenter that fails each read. A test removes it on each exit
  /// path.
  let presenter: ItemHoldingPresenter

  /// Writes the `AGENT.md` of a new folder, and registers the presenter.
  ///
  /// - Parameter label: The label of the folder.
  /// - Throws: The error of the write.
  init(label: String) throws {
    folder = makeResolvedDirectory(label: label)
    try AgentFolderFixture.writeAgent(
      named: BlockingFileReadCancelTests.folderAgentName, in: folder)
    presenter = ItemHoldingPresenter(
      of: folder.appendingPathComponent(AgentFolderFixture.documentName), claim: .failSaves)
  }
}
