import ACPMarkdown
import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter

// The export of a session as Markdown (D202).
//
// The `export session` operation of the `sessions` tool and the `export` field of the `sessions`
// endpoint need the Markdown of a session. The agent makes it from the retained history of the
// session: the same updates that `session/resume` replays. The renderer of FoundationModelsACP
// makes the text. Thus the agent and the UI give the same document for the same session.
//
// The snapshot of a session for a share (D208) comes from the same updates, through
// `SessionSnapshot.build` of FoundationModelsACP. A session with no history gives the same error.

/// The error of an export of a session that has no history in this server.
///
/// A session whose updates did not go through this server has no history here. A session that an
/// earlier build recorded has no history file either. The `sessions` tool and endpoint put the
/// text of this error in their corrective.
enum SessionTranscriptExportError: Error, CustomStringConvertible {
  /// The server has no retained history of the session.
  case noHistory

  /// The corrective: the UI can export the session from what it shows.
  var description: String {
    "This server has no history of the session. Use Export as Markdown… in the app."
  }
}

/// The exporter of the transcripts of the sessions of an agent (D202). The agent gives one to the
/// `sessions` tool of each session (``ToolCatalog/makeSessionsTool(context:)``), and the tool gives
/// it to the one `sessions` endpoint of the session directory.
///
/// The exporter holds the agent weakly. The endpoint of the directory holds the exporter, and the
/// agent holds the directory. When the agent is gone, each export throws
/// ``SessionTranscriptExportError/noHistory``.
final class AgentTranscriptExporter: SessionTranscriptExporter, Sendable {
  /// The agent whose sessions the exporter renders. Weak, to break the cycle agent → directory →
  /// endpoint → exporter → agent. A `weak let` is set one time, in the initializer, and the agent
  /// is an actor. Thus the class is `Sendable` with no unchecked conformance.
  private weak let agent: RoutedACPAgent?

  /// Makes the exporter of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  /// The Markdown of the transcript of a session
  /// (``RoutedACPAgent/transcriptMarkdown(of:includeThoughts:)``).
  ///
  /// - Parameters:
  ///   - session: The id of the session.
  ///   - includeThoughts: True to include the thoughts of the agent.
  /// - Returns: The Markdown document.
  /// - Throws: ``SessionTranscriptExportError/noHistory`` when the agent is gone or has no history
  ///   of the session, or the error of a read of the history.
  func markdown(of session: ULID, includeThoughts: Bool) async throws -> String {
    guard let agent else {
      throw SessionTranscriptExportError.noHistory
    }
    return try await agent.transcriptMarkdown(of: session, includeThoughts: includeThoughts)
  }
}

extension AgentTranscriptExporter: SessionSnapshotSource {
  /// The snapshot of a session (``RoutedACPAgent/snapshot(of:options:)``). The agent gives the
  /// exporter as the source of its ``HostSessionSharer``, so the sharer holds the agent weakly.
  ///
  /// - Parameters:
  ///   - session: The id of the session.
  ///   - options: The content rules of the share.
  /// - Returns: The snapshot.
  /// - Throws: ``SessionTranscriptExportError/noHistory`` when the agent is gone or has no history
  ///   of the session, or the error of a read of the history.
  func snapshot(of session: ULID, options: SessionSnapshot.Options) async throws -> SessionSnapshot
  {
    guard let agent else {
      throw SessionTranscriptExportError.noHistory
    }
    return try await agent.snapshot(of: session, options: options)
  }
}

/// The transcript updates of a session for an export, and the summary of the session.
private struct ExportedTranscript {
  /// The transcript updates that a `session/resume` replays.
  let updates: [SessionUpdate]

  /// The summary of the session in the directory, or `nil` when the directory does not know the
  /// session.
  let summary: SessionSummary?
}

extension RoutedACPAgent: SessionSnapshotSource {
  /// The snapshot of a session for a share (D208), from its retained history.
  ///
  /// The updates are the transcript updates of ``transcriptMarkdown(of:includeThoughts:)``, so the
  /// snapshot of the server is the snapshot that the UI makes from the updates that it shows. A
  /// `nil` title of `options` takes the title of the session in the session directory, and a `nil`
  /// agent name takes the name of the agent of the session. The same history and the same options
  /// always give the same snapshot.
  ///
  /// - Parameters:
  ///   - session: The id of the session.
  ///   - options: The content rules of the share.
  /// - Returns: The snapshot.
  /// - Throws: ``SessionTranscriptExportError/noHistory`` when this server has no history of the
  ///   session, or the error of a read of the directory, the configuration or the history file.
  public func snapshot(of session: ULID, options: SessionSnapshot.Options) async throws
    -> SessionSnapshot
  {
    let exported = try await exportedTranscript(of: session)
    var resolved = options
    resolved.title = options.title ?? exported.summary?.title
    resolved.agentName = options.agentName ?? exported.summary?.agentName
    return SessionSnapshot.build(updates: exported.updates, options: resolved)
  }
}

extension RoutedACPAgent {
  /// The Markdown of the transcript of a session, from its retained history.
  ///
  /// The text is the render of the transcript updates that a `session/resume` replays
  /// (``SessionMergeEngine/replayedTranscriptUpdates``). The title is the title of the session in
  /// the session directory, and the heading of the turns of the agent is the name of the agent of
  /// the session. The labels are English. The same history and the same options always give the
  /// same text.
  ///
  /// - Parameters:
  ///   - id: The id of the session.
  ///   - includeThoughts: True to include the thoughts of the agent.
  /// - Returns: The Markdown document.
  /// - Throws: ``SessionTranscriptExportError/noHistory`` when this server has no history of the
  ///   session, or the error of a read of the directory, the configuration or the history file.
  func transcriptMarkdown(of id: ULID, includeThoughts: Bool) async throws -> String {
    let exported = try await exportedTranscript(of: id)
    let options = SessionMarkdown.Options(
      includeThoughts: includeThoughts, title: exported.summary?.title,
      agentName: exported.summary?.agentName, labels: .english)
    return SessionMarkdown.render(updates: exported.updates, options: options)
  }

  /// The transcript updates of a session for an export or a snapshot, from its retained history
  /// (``SessionMergeEngine/replayedTranscriptUpdates``), and the summary of the session.
  ///
  /// The summary is the summary of the session in the session directory, or else the summary of
  /// the record of the session (``recordedFolder(of:summary:)``).
  ///
  /// - Parameter id: The id of the session.
  /// - Returns: The updates and the summary.
  /// - Throws: ``SessionTranscriptExportError/noHistory`` when this server has no history of the
  ///   session, or the error of a read of the directory, the configuration, a recording root or
  ///   the history file.
  fileprivate func exportedTranscript(of id: ULID) async throws -> ExportedTranscript {
    let summary = try await sessionDirectory.summary(of: id)
    if let entry = sessions[SessionId(rawValue: id.description)] {
      return ExportedTranscript(updates: entry.history.replayedTranscriptUpdates, summary: summary)
    }
    guard let folder = try await recordedFolder(of: id, summary: summary),
      let history = try await recordedHistory(of: id, in: folder.directory)
    else {
      throw SessionTranscriptExportError.noHistory
    }
    return ExportedTranscript(
      updates: history.replayedTranscriptUpdates, summary: summary ?? folder.summary)
  }

  /// The recording folder of a session that this process does not hold.
  ///
  /// A session records in a folder under the recording root of its working directory. A root
  /// session records in `<root>/<id>/`. A fork records in the folder of its source,
  /// `<root>/<source>/<id>/`. The agent also writes the agent choice of a fork in `<root>/<id>/`
  /// (``SessionAgentStore``), so that folder can exist with no record of the session. Thus, when
  /// `<root>/<id>/` holds no record (`index.md`), the agent walks the session folders under the
  /// root at each depth (``RecordedSessionFolder/all(under:)``), as the transcript tree of a
  /// resume holds them. When the session directory does not know the session, the agent walks
  /// each recording root of the directory
  /// (``folderInRootsOfTheDirectory(of:)``).
  ///
  /// - Parameters:
  ///   - id: The id of the session.
  ///   - summary: The summary of the session in the directory, or `nil` when the directory does
  ///     not know the session.
  /// - Returns: The folder and the summary of the session, or `nil` when no recording root holds
  ///   the session.
  /// - Throws: The error of the resolution of the configuration, or of the listing of the
  ///   recording root of a session that the directory knows.
  private func recordedFolder(of id: ULID, summary: SessionSummary?) async throws
    -> RecordedSessionFolder?
  {
    guard let summary else {
      return await folderInRootsOfTheDirectory(of: id)
    }
    let root = try await loadSessionContext(workingDirectory: summary.workingDirectory)
      .transcriptRoot
    let rootFolder = root.appendingPathComponent(id.description, isDirectory: true)
    let record = rootFolder.appendingPathComponent(RecordedSessionFolder.recordFileName)
    if FileManager.default.fileExists(atPath: record.path) {
      return RecordedSessionFolder(summary: summary, directory: rootFolder)
    }
    return try RecordedSessionFolder.all(under: root).first { $0.summary.id == id }
  }

  /// The recording folder of a session that the session directory does not know: the first
  /// session folder with the id of the session under a recording root of the directory
  /// (``recordingRootsOfTheDirectory()``), at each depth.
  ///
  /// A root whose listing fails gives one `warning` record with the type of the error, and the
  /// walk continues with the next root. The record holds no path, because a path can hold
  /// content.
  ///
  /// - Parameter id: The id of the session.
  /// - Returns: The folder and the recorded summary of the session, or `nil` when no root holds
  ///   the session.
  private func folderInRootsOfTheDirectory(of id: ULID) async -> RecordedSessionFolder? {
    for root in await recordingRootsOfTheDirectory()() {
      do {
        if let folder = try RecordedSessionFolder.all(under: root).first(where: {
          $0.summary.id == id
        }) {
          return folder
        }
      } catch {
        ACPAgentTelemetry.logger(.transcripts).warning(
          "The sessions of a recording root cannot be read. The export does not search that root.",
          metadata: ACPAgentTelemetry.errorMetadata(error))
      }
    }
    return nil
  }

  /// The history that a cold `session/resume` of a session restores: the history file in the
  /// recording folder of the session, completed with the Router journal
  /// (``completedHistory(_:directory:sessionId:writes:)``), with the plans that the Router journal
  /// recorded (``resumedHistory(kept:directory:rootId:sessionId:)``). The export writes no file.
  ///
  /// - Parameters:
  ///   - id: The id of the session.
  ///   - directory: The recording folder of the session.
  /// - Returns: The history, or `nil` when the folder has no history file.
  /// - Throws: The error of the read of the history file.
  private func recordedHistory(of id: ULID, in directory: URL) async throws -> SessionMergeEngine? {
    let sessionId = SessionId(rawValue: id.description)
    guard let read = try SessionHistoryFile.readFile(from: directory) else {
      return nil
    }
    let recorded = await completedHistory(
      read, directory: directory, sessionId: sessionId, writes: false)
    return await resumedHistory(kept: recorded, directory: directory, rootId: id, sessionId: sessionId)
  }
}
