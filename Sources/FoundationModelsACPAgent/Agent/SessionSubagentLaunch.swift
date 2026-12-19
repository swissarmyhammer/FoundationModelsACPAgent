import Foundation
import FoundationModelsACP
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter

// The one start of a sub-agent (Router card ^zq9dm8z, Agents card ^ef3k6pe).
//
// The session directory gives each start that a session asks for to
// `AgentSessionLauncher.launchSubagent(for:)`: a `sessions.sendMessage` to an agent address, and a
// `sessions start`. The agent starts the child through `AgentRunner.startSubagent`, which runs the
// same code as `start agent` of the `agents` tool, with the own `agents` tool of the caller. So
// the child is a run of the caller, and the caller has work until the child ends, by any route.

/// Why the agent cannot start a sub-agent for a start request of the session directory.
enum SubagentLaunchError: Error, LocalizedError, Equatable {
  /// The start came from no tool call. A sub-agent is always the child of one call.
  case outsideToolCall(caller: ULID)

  /// The caller is not a live session of this agent.
  case unknownCaller(ULID)

  /// The caller session has no agent runs: its surface has no `agents` mount.
  case noAgentRuns(caller: ULID)

  /// The start names no agent. A sub-agent is always one agent of the catalog.
  case noAgent(caller: ULID)

  /// The reason, as a person reads it.
  var errorDescription: String? {
    switch self {
    case .outsideToolCall(let caller):
      "The session \(caller) asked for a sub-agent outside a tool call. Start the agent from a tool call."
    case .unknownCaller(let caller):
      "The session \(caller) is not live in this agent, so it cannot start a sub-agent."
    case .noAgentRuns(let caller):
      "The session \(caller) cannot start agents: it has no agents tool."
    case .noAgent(let caller):
      "The session \(caller) asked for a sub-agent with no agent. Name the agent to start."
    }
  }
}

extension RoutedACPAgent {
  /// The work of ``AgentSessionLauncher/launchSubagent(for:)``.
  ///
  /// The runner is the runner of the surface of the caller. A nested session shares the surface
  /// of its root (``registerNestedSession(_:parent:events:history:)``), so the runner of a root
  /// and of each run under it is the same. The runner starts the child with the own `agents`
  /// tool of the caller: the tool that the run of the caller made, or the tool of a root session
  /// that ``mountSession(_:composition:placement:history:)`` mounted. A caller with no tool, or
  /// with a messaging-only tool, gets the refusal of `start agent`.
  ///
  /// - Parameter request: The start request of the session directory.
  /// - Returns: The session of the new child run.
  /// - Throws: ``SubagentLaunchError``, or the `SubagentStartRefusal` of the runner.
  func launchSubagent(for request: SubagentStartRequest) async throws -> any RoutedSession {
    let caller = request.caller
    guard case .toolCall(let call) = request.call else {
      throw SubagentLaunchError.outsideToolCall(caller: caller)
    }
    guard let entry = sessions[SessionId(rawValue: caller.description)] else {
      throw SubagentLaunchError.unknownCaller(caller)
    }
    guard let runner = entry.surface.agents?.runner else {
      throw SubagentLaunchError.noAgentRuns(caller: caller)
    }
    guard case .named(let name) = request.start.agent else {
      throw SubagentLaunchError.noAgent(caller: caller)
    }
    let started = try await runner.startSubagent(
      of: caller, call: call, name: name, prompt: request.start.firstMessage,
      workingDirectory: request.start.workingDirectory.folderPath)
    return started.session
  }
}

extension SessionAgent {
  /// The id of a named agent, for the composition of a session: `nil` when the start leaves the
  /// agent to the folder (the `AGENT.md` of the folder, else the default agent).
  var namedID: String? {
    switch self {
    case .folderDefault: nil
    case .named(let id): id
    }
  }
}

extension SessionFolder {
  /// The path of a named folder, for the start of a run: `nil` when the start leaves the folder
  /// to the parent session.
  var folderPath: String? {
    switch self {
    case .parentFolder: nil
    case .folder(let url): url.path
    }
  }
}
