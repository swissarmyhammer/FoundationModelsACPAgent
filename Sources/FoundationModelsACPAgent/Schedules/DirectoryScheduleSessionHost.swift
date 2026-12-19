import Foundation
import FoundationModelsAgents
import FoundationModelsExtras
import ULID

/// The `ScheduleSessionHost` of the agent (cards ^mjb8t4v, ^7d5gpam): the two
/// steps of a firing that only the host can do, over the session directory.
///
/// The shared `ScheduleSessionStarter` of FoundationModelsAgents does each
/// other step of a firing: it reads the agent from the current catalog,
/// applies the folder rule, and sends the `notify` mail. This host opens the
/// new root session of the firing with `SessionDirectory.start(_:)`. In the
/// agent, the directory starts it through the launcher of the agent
/// (``AgentSessionLauncher/launchRootSession(for:)``), with no client, and
/// records it as each other session, so a person finds it later in the
/// session list.
///
/// The result of the run is the full text of the last reply of the session
/// when its first turn ends (``lastReply``).
struct DirectoryScheduleSessionHost: ScheduleSessionHost {
  /// Reads the full text of the last finished reply of a session, or `nil`
  /// when the session has no finished reply.
  typealias LastReplyReader = @Sendable (ULID) async throws -> String?

  /// The client id of the mail of the scheduler. The directory keeps it for
  /// the audit of the message: no person and no session sends the mail.
  static let mailClientID = "schedules"

  /// The text of the result of a run whose session went to the Trash before
  /// its first turn ended.
  static let trashedResult = "No result: the session of the run went to the Trash before its turn ended."

  /// The text of the result of a run whose directory stopped before its
  /// first turn ended.
  static let directoryStoppedResult =
    "No result: the session directory stopped before the turn of the run ended."

  /// The text of the result of a run that ended with no reply text.
  static let emptyResult = "The run ended with no answer text."

  /// The directory that starts each session and sends each mail.
  let directory: any SessionDirectory

  /// The folder that holds the new empty folder of each schedule whose
  /// firing has no folder (``ProcessSchedules/emptyFoldersFolder(in:)``).
  let emptyFoldersRoot: URL

  /// Reads the last reply of the session of a run. The agent gives
  /// `RouterSessionDirectory.lastReply(of:)`: the full text, where the
  /// last summary of a session is cut.
  let lastReply: LastReplyReader

  /// Opens the new root session of one firing, and starts its run: the
  /// prompt of the schedule is the first message of the session.
  ///
  /// - Parameter request: The schedule id, the title, the agent, the prompt
  ///   and the folder of the firing. The session gets the title of the
  ///   request, and a request with no agent runs the built-in default agent.
  /// - Returns: The run, or why the session did not open, as a person reads
  ///   it.
  func openRootSession(for request: ScheduleSessionRequest) async -> ScheduleFiringStart {
    let folder: URL
    do {
      folder = try workingFolder(of: request)
    } catch {
      return .failed(
        "The folder of schedule \(request.schedule) could not be made: \(error.localizedDescription)")
    }
    // The subscription comes before the start, so no state of the new
    // session goes out before the wait reads it.
    let events = directory.events()
    let summary: SessionSummary
    do {
      summary = try await directory.start(
        SessionStartRequest(
          agent: .named(request.agent?.id ?? AgentCatalog.defaultAgentID),
          workingDirectory: .folder(folder), firstMessage: request.prompt,
          title: .titled(request.title), parent: .root,
          origin: .trigger)
      ).summary
    } catch {
      return .failed(
        "The session of schedule \(request.schedule) did not start: \(error.localizedDescription)")
    }
    let id = summary.id
    let lastReply = lastReply
    return .started(
      ScheduleFiringRun(id: id) { await Self.result(of: id, in: events, lastReply: lastReply) })
  }

  /// Sends `text` to the session `session` when that session is open: live
  /// in the directory. The mail is a user message of the scheduler
  /// (``mailClientID``), so it starts a turn of that session.
  ///
  /// - Parameters:
  ///   - text: The text of the mail.
  ///   - session: The session that gets the mail.
  /// - Returns: `true` when the session was open and the directory took the
  ///   mail. `false` when the session is not open, or when the directory
  ///   refused the mail.
  func mail(_ text: String, toOpenSession session: ULID) async -> Bool {
    guard let summary = try? await directory.summary(of: session), summary.isLive else {
      return false
    }
    do {
      _ = try await directory.send(
        OutgoingSessionMessage(
          from: .user(clientID: Self.mailClientID), to: .session(session), text: text))
      return true
    } catch {
      return false
    }
  }

  /// Gives the folder that the session of a firing opens in: the folder of
  /// the request, else the new empty folder of the schedule,
  /// `<emptyFoldersRoot>/<schedule id>/`, which this call makes.
  ///
  /// - Parameter request: The request of the firing.
  /// - Returns: The folder.
  /// - Throws: The error of the file system when the empty folder cannot be
  ///   made.
  func workingFolder(of request: ScheduleSessionRequest) throws -> URL {
    switch request.folder {
    case .folder(let folder):
      return folder
    case .newFolder:
      let empty = emptyFoldersRoot.appendingPathComponent(request.schedule, isDirectory: true)
      try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
      return empty
    }
  }

  /// Waits for the end of the first turn of the session `id`, and gives its
  /// last reply.
  ///
  /// The turn ends at the first `idle` after a state with work. The session
  /// writes its reply before it goes idle, thus the read at `idle` gives the
  /// reply of this turn. An archive of the session, or the end of the
  /// events of the directory, ends the wait with the reason.
  ///
  /// - Parameters:
  ///   - id: The session of the run.
  ///   - events: The events of the directory, from before the start.
  ///   - lastReply: Reads the last reply of the session.
  /// - Returns: The result, as a person reads it.
  static func result(
    of id: ULID, in events: AsyncStream<SessionDirectoryEvent>, lastReply: LastReplyReader
  ) async -> String {
    var sawWork = false
    for await event in events {
      guard case .stateChanged(let changed, let state, _) = event, changed == id else {
        continue
      }
      switch state {
      case .working, .needsInput:
        sawWork = true
      case .idle where sawWork:
        return await reply(of: id, lastReply: lastReply)
      case .idle:
        continue
      case .trashed:
        return trashedResult
      }
    }
    return directoryStoppedResult
  }

  /// Reads the last reply of the session `id` at the end of its turn.
  ///
  /// - Parameters:
  ///   - id: The session of the run.
  ///   - lastReply: Reads the last reply of the session.
  /// - Returns: The reply, ``emptyResult`` when the session has no reply,
  ///   or the reason that the read failed.
  private static func reply(of id: ULID, lastReply: LastReplyReader) async -> String {
    do {
      return try await lastReply(id) ?? emptyResult
    } catch {
      return "The reply of the run could not be read: \(error.localizedDescription)"
    }
  }
}
