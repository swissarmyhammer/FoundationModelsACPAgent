import FoundationModelsACP
import FoundationModelsMultitool
import ULID

/// The host of the reasoning effort of the sessions of an agent, for the `sessions` tool and the
/// `sessions` endpoint (card ^cy1n4v1).
///
/// A model that calls `edit session` with a `reasoningEffort` changes the level of that session
/// here. The agent checks the level against the levels of the model of the session, gives it to the
/// Router session, and sends the owner of the session one `config_option_update`
/// (``RoutedACPAgent/setReasoningEffort(byHost:of:)``). The read gives the live level, and the
/// package of the tool keeps no copy.
///
/// The host holds the agent weakly, as ``AgentTranscriptMessageSource`` does, to break the cycle
/// agent → directory → endpoint → host → agent.
final class AgentReasoningEffortHost: SessionReasoningEffortHost, Sendable {
  /// The agent whose sessions the host reads and sets.
  private weak let agent: RoutedACPAgent?

  /// Makes the host of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  /// The reasoning effort of a session of this agent now.
  ///
  /// - Parameter session: The id of the session.
  /// - Returns: The level, or `nil` when the agent is gone, holds no such session, or the model of
  ///   the session has no levels.
  func reasoningEffort(of session: ULID) async throws -> String? {
    await agent?.currentReasoningEffort(of: SessionId(rawValue: session.description))
  }

  /// Sets the reasoning effort of a session of this agent.
  ///
  /// - Parameters:
  ///   - effort: The level.
  ///   - session: The id of the session.
  /// - Returns: The level that the session has after the set.
  /// - Throws: ``RequestError/unknownSession(id:)`` when the agent is gone or holds no such
  ///   session, or the error of ``RoutedACPAgent/setReasoningEffort(byHost:of:)``.
  func setReasoningEffort(_ effort: String, of session: ULID) async throws -> String {
    let sessionId = SessionId(rawValue: session.description)
    guard let agent else {
      throw RequestError.unknownSession(id: sessionId)
    }
    return try await agent.setReasoningEffort(byHost: effort, of: sessionId)
  }
}
