import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRouter

/// The one read of the recorded history of a session (^61z6qzq): the reconcile of the transcript
/// search, an export and a resume give each message the same position and the same id. Each test
/// changes the history file of a closed session, and then reads the session in the three ways.
@Suite(.closesHarnesses) struct RecordedHistoryReadTests {
  // MARK: - The script

  /// The prefix of the folders of this suite.
  private static let label = "RecordedHistoryReadTests"

  /// The prompt of each turn.
  private static let prompts = ["Plan the first trip.", "Plan the second trip."]

  /// The name of the tool that posts a plan.
  private static let planToolName = "plan_trip"

  /// A tool that posts a plan as the progress of its call.
  struct PlanTool: FoundationModels.Tool {
    /// The arguments. The tool reads nothing from them.
    @Generable
    struct Arguments {}

    let name = RecordedHistoryReadTests.planToolName
    let description = "Plan a trip."

    func call(arguments: Arguments) async throws -> String {
      let context = try #require(ToolContext.current)
      await context.progress(
        "1 of 1 done",
        plan: PlanSnapshot(
          id: context.completionToken,
          entries: [PlanSnapshot.Entry(content: "Buy a map", priority: .high, status: .completed)]))
      return "The trip has a plan."
    }
  }

  /// The script of each turn: a thought, a call of ``PlanTool``, and an agent message.
  private static let script: [ScriptedPassStep] = [
    .reasoning("I make a plan."),
    .toolCall(name: planToolName, argumentsJSON: "{}"),
    .textDelta("The trip is ready."),
    .endPass,
  ]

  // MARK: - The change of the history file

  /// What happened to the history file of the session before the three reads.
  enum Damage: String, CaseIterable, CustomTestStringConvertible {
    /// A build before the order of the model wrote the file: each thought is after the answer.
    case earlierOrder

    /// A build that wrote the file only at the end of a turn lost the second turn.
    case missingTurn

    /// The process stopped before the write of the plans.
    case missingPlans

    /// The file is missing.
    case missingFile

    /// The file does not decode.
    case unreadableFile

    var testDescription: String { rawValue }

    /// Changes the history file in `directory`.
    ///
    /// - Parameter directory: The transcript directory of the closed session.
    /// - Throws: The error of the read or of the write.
    func apply(in directory: URL) throws {
      let file = SessionHistoryFile.url(in: directory)
      let full = try #require(try SessionHistoryFile.read(from: directory))
      switch self {
      case .earlierOrder:
        try Self.writeEarlierOrder(of: file)
      case .missingTurn:
        let secondTurn = try #require(
          full.transcriptUpdates.indices.filter {
            if case .userMessage = full.transcriptUpdates[$0] { true } else { false }
          }.dropFirst().first)
        try SessionHistoryFile.write(
          SessionMergeEngine(
            replaying: full.transcriptUpdates.prefix(secondTurn) + full.stateUpdates),
          in: directory)
      case .missingPlans:
        let kept = full.transcriptUpdates.filter {
          if case .planUpdate = $0 { false } else { true }
        }
        try #require(kept.count < full.transcriptUpdates.count)
        try SessionHistoryFile.write(
          SessionMergeEngine(replaying: kept + full.stateUpdates), in: directory)
      case .missingFile:
        try FileManager.default.removeItem(at: file)
      case .unreadableFile:
        try Data("{ this is not a history".utf8).write(to: file, options: .atomic)
      }
    }

    /// Writes the history file `file` with each thought of a turn after the answer of the turn,
    /// and with no record of the order of the model.
    ///
    /// - Parameter file: The history file.
    /// - Throws: The error of the read or of the write.
    private static func writeEarlierOrder(of file: URL) throws {
      var contents = try #require(
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
      contents.removeValue(forKey: "recordsModelOrder")
      let updates = try #require(contents["updates"] as? [[String: Any]])
      var moved: [[String: Any]] = []
      var thoughts: [[String: Any]] = []
      for update in updates {
        switch update["sessionUpdate"] as? String {
        case "agent_thought":
          thoughts.append(update)
        case "agent_message":
          moved += [update] + thoughts
          thoughts = []
        default:
          moved.append(update)
        }
      }
      contents["updates"] = moved + thoughts
      try JSONSerialization.data(withJSONObject: contents).write(to: file, options: .atomic)
    }
  }

  // MARK: - The closed session

  /// A closed session whose history file a ``Damage`` changed, with a second agent over its
  /// working folder.
  struct ClosedSession {
    /// The session.
    let sessionId: SessionId

    /// The working folder of the session.
    let cwd: URL

    /// The recording root of the working folder.
    let root: URL

    /// The search chunks of the session before the damage.
    let liveChunks: [SessionSearchChunk]

    /// The second agent. It did not resume the session.
    let second: ScriptedPromptFixture

    /// The transcript directory of the session.
    var directory: URL {
      root.appendingPathComponent(sessionId.rawValue, isDirectory: true)
    }

    /// The history files and the journal of the session with their bytes, by name.
    ///
    /// - Returns: The bytes of each file but the record of Router (`index.md`).
    /// - Throws: The error of the read.
    func files() throws -> [String: Data] {
      var files: [String: Data] = [:]
      for name in try FileManager.default.contentsOfDirectory(atPath: directory.path)
      where name != RecordedSessionIndexFile.fileName {
        files[name] = try? Data(contentsOf: directory.appendingPathComponent(name))
      }
      return files
    }

    /// The entries that the reconcile of the transcript search gives to a new index.
    ///
    /// - Returns: The chunks of the session in the index.
    func reconciledChunks() async -> [SessionSearchChunk] {
      let index = TranscriptSearchIndex(
        folder: makeResolvedDirectory(label: "\(RecordedHistoryReadTests.label)-index"),
        embedder: nil, modelID: nil, readableFolder: { _ in true })
      await index.load()
      let updates = TranscriptSearchUpdates(index: index) { _ in nil }
      await updates.reconcile(folders: [cwd], recordingRoot: { [root] _ in root })
      await updates.waitUntilApplied()
      return await RecordedHistoryReadTests.chunks(of: sessionId, in: index)
    }

    /// The history that an export of the session renders.
    ///
    /// - Returns: The history.
    /// - Throws: The error of the read.
    func exportedHistory() async throws -> SessionMergeEngine {
      let agent = second.harness.agent
      let id = try sessionId.ulid()
      let summary = try await agent.sessionDirectory.summary(of: id)
      return try #require(try await agent.exportedHistory(of: id, summary: summary))
    }

    /// Resumes the session in the second agent.
    ///
    /// - Returns: The history of the session in the session table.
    /// - Throws: The error of the resume.
    func resume() async throws -> SessionMergeEngine {
      _ = try await second.harness.connection.resumeSession(
        ResumeSessionRequest(cwd: AbsolutePath(rawValue: cwd.path), sessionId: sessionId))
      return try #require(await second.harness.agent.sessions[sessionId]).history
    }
  }

  /// Runs the turns in a first agent, closes the session, changes its history file, and makes a
  /// second agent.
  ///
  /// - Parameter damage: The change of the history file.
  /// - Returns: The closed session.
  /// - Throws: Whatever a wire call or the change throws.
  private static func closedSession(after damage: Damage) async throws -> ClosedSession {
    let label = "\(Self.label)-\(damage.rawValue)"
    let first = try await ScriptedPromptFixture.make(
      script: script, label: label, hostTools: [PlanTool()])
    for (index, prompt) in prompts.enumerated() {
      try await ScriptedPromptFixture.runPrompt(on: first, text: prompt, count: index + 1)
    }
    await first.close()
    let root = try ResumeSessionFixture.projectRecordingRoot(of: first.cwd)
    let directory = root.appendingPathComponent(first.sessionId.rawValue, isDirectory: true)
    let live = try #require(try SessionHistoryFile.read(from: directory)).searchChunks
    try damage.apply(in: directory)
    let second = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "\(label)-second", workingDirectory: first.cwd,
      hostTools: [PlanTool()])
    await second.harness.agent.transcriptSearchUpdates.waitUntilApplied()
    return ClosedSession(
      sessionId: first.sessionId, cwd: first.cwd, root: root, liveChunks: live, second: second)
  }

  /// The chunks of a session in an index, in order.
  ///
  /// - Parameters:
  ///   - session: The session.
  ///   - index: The index.
  /// - Returns: The chunks.
  fileprivate static func chunks(of session: SessionId, in index: TranscriptSearchIndex) async
    -> [SessionSearchChunk]
  {
    await index.items(of: session).compactMap { item in
      guard case .chunk(let chunk) = item.content else { return nil }
      return chunk
    }
  }

  // MARK: - The proofs

  /// The reconcile gives the index the chunks of the history that a later resume restores: each
  /// message has the same turn, the same place, the same id and the same date.
  @Test(arguments: Damage.allCases)
  func theReconcileGivesTheHistoryOfAResume(damage: Damage) async throws {
    let session = try await Self.closedSession(after: damage)
    let reconciled = await session.reconciledChunks()
    let resumed = try await session.resume()
    await session.second.close()

    #expect(!reconciled.isEmpty)
    #expect(reconciled == resumed.searchChunks)
  }

  /// An export renders the entries of the history that a later resume restores, with the same
  /// ids in the same order.
  @Test(arguments: Damage.allCases)
  func anExportGivesTheHistoryOfAResume(damage: Damage) async throws {
    let session = try await Self.closedSession(after: damage)
    let exported = try await session.exportedHistory()
    let resumed = try await session.resume()
    await session.second.close()

    #expect(!exported.entries.isEmpty)
    #expect(exported.entries.map(\.id) == resumed.entries.map(\.id))
  }

  /// A reconcile and an export write no history file and no journal.
  @Test(arguments: Damage.allCases)
  func aReconcileAndAnExportWriteNoFile(damage: Damage) async throws {
    let session = try await Self.closedSession(after: damage)
    let before = try session.files()
    _ = await session.reconciledChunks()
    _ = try? await session.exportedHistory()
    let after = try session.files()
    await session.second.close()

    #expect(after == before)
  }

  /// A resume that completes or rebuilds the history gives that history to the index of the agent
  /// in the same step, so no entry with an old id stays in the index.
  @Test(arguments: Damage.allCases)
  func aResumeReplacesTheOldEntriesInTheIndex(damage: Damage) async throws {
    let session = try await Self.closedSession(after: damage)
    let agent = session.second.harness.agent
    await agent.transcriptSearchIndex.index(
      session: session.sessionId, chunks: session.liveChunks,
      metadata: TranscriptSessionMetadata(
        name: "", slug: "", tags: [], folder: session.cwd, agentName: nil, recap: nil,
        lastSummary: nil))

    let resumed = try await session.resume()
    await agent.transcriptSearchUpdates.waitUntilApplied()
    let indexed = await Self.chunks(of: session.sessionId, in: agent.transcriptSearchIndex)
    await session.second.close()

    #expect(indexed == resumed.searchChunks)
  }

  /// A stop of the process after the write of the file and before the change of the index leaves
  /// the new file. The reconcile of the next launch reads the same entries from it.
  @Test(arguments: Damage.allCases)
  func theNextReconcileReadsTheSameEntriesFromTheWrittenFile(damage: Damage) async throws {
    let session = try await Self.closedSession(after: damage)
    let resumed = try await session.resume()
    let reconciled = await session.reconciledChunks()
    await session.second.close()

    #expect(reconciled == resumed.searchChunks)
  }
}
