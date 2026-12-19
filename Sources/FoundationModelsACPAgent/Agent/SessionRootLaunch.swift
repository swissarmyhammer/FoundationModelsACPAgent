import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

// The start of a new root session with no client (ACPA-9 Step 7, card ^mjb8t4v).
//
// `RouterSessionDirectory.start(_:)` starts each new root session through the launcher of the
// agent (`AgentSessionLauncher.launchRootSession(for:)`): a firing of a schedule, and a start of
// the `sessions` tool. The agent composes the session as `session/new` does, and mounts it with
// no owner, as the restore of the directory does. The directory then mails the first message,
// and the session runs it in this process. A client can take the session later with
// `session/resume`.

/// Why the agent cannot start a root session for a start request of the session directory.
enum RootSessionLaunchError: Error, LocalizedError, Equatable {
  /// The request names no folder and no session that started it, thus the session has no
  /// folder.
  case noFolder

  /// The reason, as a person reads it.
  var errorDescription: String? {
    switch self {
    case .noFolder:
      "The start names no folder and no session that started it, thus the session has no folder."
    }
  }
}

extension RoutedACPAgent {
  /// The work of ``AgentSessionLauncher/launchRootSession(for:)``: a new root session for a
  /// start request of the session directory, with no client.
  ///
  /// The folder of the session is the folder of the request, else the folder of the session
  /// that started it (AG-5). The agent of the request resolves as for `session/new`: with no
  /// agent id, the `AGENT.md` of the folder, else the default agent. The agent composes the
  /// session with no additional directory and no MCP server of a client
  /// (``composeSession(from:workingDirectory:additionalRoots:clientMCPServers:userPresence:requestedAgent:resuming:)``),
  /// makes it with the facts of the request (``makeRootSession(composition:workingDirectory:userPresence:start:)``),
  /// and mounts it with no owner (``activateSession(_:composition:placement:history:)``). The
  /// mount records the folder in the project store of the home, so the session list finds the
  /// session.
  ///
  /// The user presence is `headless`: no client can answer a question of the session now, so
  /// each question gets the cancel answer at once and never waits for a user who is not there.
  ///
  /// - Parameter request: The start request, exactly as the directory got it.
  /// - Returns: The new session, in the session table of the agent.
  /// - Throws: ``RootSessionLaunchError/noFolder`` when the request names no folder and no
  ///   starter, `SessionDirectoryError.notADirectory(_:)` when the folder is not a folder, the
  ///   refusal of the agent resolution for an agent id that names no agent that a user can
  ///   start, or the error of the composition or of the mount.
  func launchRootSession(for request: SessionStartRequest) async throws -> any RoutedSession {
    let workingDirectory = try await launchFolder(of: request)
    guard PathKind.of(workingDirectory) == .directory else {
      throw SessionDirectoryError.notADirectory(workingDirectory)
    }
    let placement = SessionPlacement(
      workingDirectory: workingDirectory, additionalRoots: [], userPresence: .headless,
      clientMCPServers: [])
    let composition = try await composeSession(
      from: loadSessionContext(workingDirectory: workingDirectory),
      workingDirectory: workingDirectory, additionalRoots: placement.additionalRoots,
      clientMCPServers: placement.clientMCPServers, userPresence: placement.userPresence,
      requestedAgent: request.agent.namedID)
    let session = makeRootSession(
      composition: composition, workingDirectory: workingDirectory,
      userPresence: placement.userPresence, start: request)
    _ = try await activateSession(
      session, composition: composition, placement: placement, history: TerminalOutputFiles.engine())
    return session
  }

  /// The folder of a new root session of the session directory: the folder of the request,
  /// else the folder of the session that started it (AG-5).
  ///
  /// - Parameter request: The start request.
  /// - Returns: The folder.
  /// - Throws: ``RootSessionLaunchError/noFolder`` when the request names no folder and no
  ///   starter, `SessionDirectoryError.unknownSession(_:)` when the directory has no session
  ///   with the id of the starter, or the error of the read of its summary.
  private func launchFolder(of request: SessionStartRequest) async throws -> URL {
    if case .folder(let folder) = request.workingDirectory {
      return folder
    }
    guard case .session(let starter) = request.parent else {
      throw RootSessionLaunchError.noFolder
    }
    guard let summary = try await sessionDirectory.summary(of: starter) else {
      throw SessionDirectoryError.unknownSession(starter)
    }
    return summary.workingDirectory
  }
}
