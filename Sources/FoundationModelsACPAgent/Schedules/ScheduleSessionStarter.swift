import Foundation
import FoundationModelsAgents
import FoundationModelsExtras
import ULID

/// Starts the run of each firing of a schedule as a new root session of the
/// session directory (card ^6vsef6f): the `ScheduleFiringStarter` seam of the
/// host.
///
/// The session starts in the folder of the schedule, with the agent and the
/// prompt of the schedule (``workingFolder(of:)``). The result of the run is
/// the last answer of the session when its first turn ends.
struct ScheduleSessionStarter: ScheduleFiringStarter {
  /// The text of the result of a run whose session was archived before its
  /// first turn ended.
  static let trashedResult = "No result: the session of the run went to the Trash before its turn ended."

  /// The text of the result of a run whose directory stopped before its
  /// first turn ended.
  static let directoryStoppedResult =
    "No result: the session directory stopped before the turn of the run ended."

  /// The text of the result of a run that ended with no answer text.
  static let emptyResult = "The run ended with no answer text."

  /// The directory that starts each session.
  let directory: any SessionDirectory

  /// The folder that holds the new empty folder of each user schedule with
  /// no `folder` key (``ProcessSchedules/emptyFoldersFolder(in:)``).
  let emptyFoldersRoot: URL

  /// Starts the run of one firing.
  ///
  /// - Parameters:
  ///   - definition: The schedule.
  ///   - number: The number of the firing on this Mac, from 1.
  /// - Returns: The run, or why no run started, as a person reads it.
  func start(_ definition: ScheduleDefinition, firing number: Int) async -> ScheduleFiringStart {
    let request: SessionStartRequest
    do {
      request = SessionStartRequest(
        agentID: definition.agent, workingDirectory: try workingFolder(of: definition),
        firstMessage: definition.prompt, title: definition.title, origin: .trigger)
    } catch {
      return .failed(
        "The folder of firing \(number) could not be made: \(error.localizedDescription)")
    }
    // The subscription comes before the start, so no state of the new
    // session goes out before the wait reads it.
    let events = directory.events()
    let summary: SessionSummary
    do {
      summary = try await directory.start(request)
    } catch {
      return .failed("The session of firing \(number) did not start: \(error.localizedDescription)")
    }
    let id = summary.id
    return .started(ScheduleFiringRun(id: id) { await Self.result(of: id, in: events) })
  }

  /// Gives the folder that a firing of `definition` starts in.
  ///
  /// - A schedule of a project layer starts in its project folder: the
  ///   folder that holds the `.agents` layer root.
  /// - A schedule of the user layer starts in its `folder` key, else in a
  ///   new empty folder of its own, `<emptyFoldersRoot>/<schedule id>/`.
  ///
  /// - Parameter definition: The schedule.
  /// - Returns: The folder.
  /// - Throws: The error of the file system when the empty folder cannot be
  ///   made.
  func workingFolder(of definition: ScheduleDefinition) throws -> URL {
    switch definition.layer {
    case .project:
      return definition.provenance.layerRoot.deletingLastPathComponent()
    case .user:
      if let folder = definition.folder {
        return folder
      }
      let empty = emptyFoldersRoot.appendingPathComponent(definition.id, isDirectory: true)
      try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
      return empty
    }
  }

  /// Waits for the end of the first turn of the session `id`, and gives its
  /// last answer.
  ///
  /// The turn ends at the first `idle` after a state with work. An archive
  /// of the session, or the end of the events of the directory, ends the
  /// wait with the reason.
  ///
  /// - Parameters:
  ///   - id: The session of the run.
  ///   - events: The events of the directory, from before the start.
  /// - Returns: The result, as a person reads it.
  static func result(
    of id: ULID, in events: AsyncStream<SessionDirectoryEvent>
  ) async -> String {
    var sawWork = false
    for await event in events {
      guard case .stateChanged(let changed, let state, let lastSummary) = event, changed == id else {
        continue
      }
      switch state {
      case .working, .needsInput:
        sawWork = true
      case .idle where sawWork:
        return lastSummary ?? emptyResult
      case .idle:
        continue
      case .trashed:
        return trashedResult
      }
    }
    return directoryStoppedResult
  }
}
