import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

/// The launcher that the session directory of the agent uses (ROUTER-8,
/// ACPA-9). The agent gives it to `RouterSessionDirectory.use(launcher:)`
/// in its initializer.
///
/// - ``restoreSession(id:)`` makes a recorded root session live with no
///   client (ACPA-9 Step 2). It uses the same composition and restore as a
///   `session/resume` of a session that is not live
///   (``RoutedACPAgent/restoreColdRoot(_:sessionId:context:workingDirectory:additionalRoots:clientMCPServers:userPresence:)``).
///   The session goes into the session table of the agent with no owner. A
///   later `session/resume` of a client takes it with the hot resume.
/// - ``launchRootSession(for:)`` makes a new root session with no client
///   (ACPA-9 Step 7, card ^mjb8t4v): a firing of a schedule, or a start of
///   the `sessions` tool. The agent composes it as `session/new` does and
///   mounts it with no owner
///   (``RoutedACPAgent/launchRootSession(for:)``).
/// - ``forkSession(_:)`` builds each fork of the directory with a surface of
///   the agent, and puts it in the session table before the directory
///   registers it (D205,
///   ``RoutedACPAgent/launchFork(_:for:)``). So the first prompt of a fork runs
///   on the surface of the agent, and the agent holds the fork from its start.
/// - ``importTarget(for:)`` gives the model handle and the configuration of a new root session
///   in the folder of an import (D209, ``RoutedACPAgent/importTarget(for:)``). The directory
///   writes the recording of the imported session with them. No session is live.
///
/// The launcher holds the agent weakly: the agent holds the directory, and
/// the directory holds the launcher. When the agent is gone, each call
/// throws `noLauncher`.
final class AgentSessionLauncher: SessionLauncher, @unchecked Sendable {
  /// The agent whose sessions the launcher makes. Weak, to break the cycle
  /// agent → directory → launcher → agent. It is set one time, in the
  /// initializer, and never changes.
  private weak var agent: RoutedACPAgent?

  /// Makes the launcher of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  /// Makes a new root session for a start request of the directory, with no client
  /// (``RoutedACPAgent/launchRootSession(for:)``).
  ///
  /// - Parameter request: The start request, exactly as the directory got it.
  /// - Returns: The new session, in the session table of the agent.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone, or the error of
  ///   ``RoutedACPAgent/launchRootSession(for:)``.
  func launchRootSession(for request: SessionStartRequest) async throws -> any RoutedSession {
    try await liveAgent().launchRootSession(for: request)
  }

  /// Starts a sub-agent of the caller of `request`, through the one start of a sub-agent
  /// (``RoutedACPAgent/launchSubagent(for:)``). The session directory calls this for each start
  /// that a session asks for, and never makes a root session for it.
  ///
  /// - Parameter request: The start request of the session directory.
  /// - Returns: The session of the new child run.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone, or the error of
  ///   ``RoutedACPAgent/launchSubagent(for:)``.
  func launchSubagent(for request: SubagentStartRequest) async throws -> any RoutedSession {
    try await liveAgent().launchSubagent(for: request)
  }

  /// Makes the recorded root session `id` live with no client, or gives
  /// the live session when it is live already. A fork is a root session
  /// in the folder of its source, and it restores by its own id.
  ///
  /// - Parameter id: The id of the recorded root session or fork.
  /// - Returns: The live session.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone,
  ///   `SessionDirectoryError.unknownSession(_:)` when the directory has no
  ///   root session or fork with this id, or the error of the restore.
  func restoreSession(id: ULID) async throws -> any RoutedSession {
    try await liveAgent().restoreSessionForDirectory(id: id)
  }

  /// Builds the fork of `request` with a surface of the agent, and gives it
  /// to the session directory (``RoutedACPAgent/launchFork(_:for:)``).
  ///
  /// The session directory calls this method in the task of the caller of
  /// `RouterSessionDirectory.fork(_:)`. So the id of a `session/fork`
  /// request of the agent (``ForkLaunchID/current``) is set here when that
  /// request is the caller, and the fork gets the surface of that request.
  ///
  /// - Parameter request: The fork request of the session directory.
  /// - Returns: The fork that the request built, in the session table of
  ///   the agent.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone, or
  ///   the error of the build. The directory then refuses the fork.
  func forkSession(_ request: SessionLaunchForkRequest) async throws -> any RoutedSession {
    try await liveAgent().launchFork(request, for: ForkLaunchID.current)
  }

  /// Gives the model handle and the configuration that the session directory writes an
  /// imported session with (``RoutedACPAgent/importTarget(for:)``).
  ///
  /// - Parameter request: The import request of the session directory.
  /// - Returns: The model handle and the configuration of a new root session in the folder of
  ///   the request.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone,
  ///   `SessionDirectoryError.notADirectory(_:)` when the folder is not a folder, or the error
  ///   of the composition.
  func importTarget(for request: SessionImportRequest) async throws -> SessionImportTarget {
    try await liveAgent().importTarget(for: request)
  }

  /// The agent of the launcher.
  ///
  /// - Returns: The agent.
  /// - Throws: `SessionDirectoryError.noLauncher` when the agent is gone.
  private func liveAgent() throws -> RoutedACPAgent {
    guard let agent else {
      throw SessionDirectoryError.noLauncher
    }
    return agent
  }
}

extension RoutedACPAgent {
  /// The work of ``AgentSessionLauncher/restoreSession(id:)``.
  ///
  /// The restore uses the recorded working directory of the session, no
  /// additional root and no MCP server of a client. The user presence is
  /// `interactive`, as for a session that a client of the user opens: a
  /// client of the user can take the session later.
  ///
  /// A fork restores by its own id, as each other root session: the restore
  /// of its source does not restore it, and a run of the fork is claimed only
  /// by the restore of the fork (``claimedRuns(of:in:)``).
  ///
  /// - Parameter id: The id of the recorded root session or fork.
  /// - Returns: The live session.
  /// - Throws: `SessionDirectoryError.unknownSession(_:)` when the
  ///   directory has no root session or fork with this id, or the error of
  ///   the restore.
  func restoreSessionForDirectory(id: ULID) async throws -> any RoutedSession {
    let sessionId = SessionId(rawValue: id.description)
    if let live = liveRoot(sessionId) {
      return live.session
    }
    guard let summary = try await sessionDirectory.summary(of: id),
      summary.parentID == nil || summary.kind == .fork
    else {
      throw SessionDirectoryError.unknownSession(id)
    }
    let workingDirectory = summary.workingDirectory
    let context = try await loadSessionContext(workingDirectory: workingDirectory)
    let cold = try await restoreColdRoot(
      id, sessionId: sessionId, context: context, workingDirectory: workingDirectory,
      additionalRoots: [], clientMCPServers: [], userPresence: .interactive)
    // No client replays the session, so no restored run waits for a re-drive.
    await holdRestoredWork(of: sessionId)
    await syncCurrentState(of: sessionId)
    await releaseRestoredWork(of: sessionId)
    return cold.restored.session
  }
}
