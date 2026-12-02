import FoundationModelsACP
import FoundationModelsRouter

/// What the measure of the context of one session reads (Testudo D228): its
/// Router session, the token counter of its slot and the agent sections of
/// its instructions.
///
/// The agent takes these parts from the entry of the session, and the
/// measure runs after, away from the agent actor. A count of a whole
/// transcript renders the chat template more than one time, so it must not
/// hold the agent.
struct SessionContextSource: Sendable {
  /// The ACP session, for the log record of a count that failed.
  let sessionId: SessionId

  /// The Router session whose transcript the measure reads.
  let session: any RoutedSession

  /// The token counter of the model of the slot of the session.
  let counter: any TokenCounter

  /// The agent sections of the instructions of the session.
  let agentSections: [String]

  /// Measures the parts of the current transcript of the session.
  ///
  /// - Returns: The breakdown, or `nil` when the counter cannot render the
  ///   transcript. The failure goes to the log, and the `usage_update` then
  ///   has no breakdown.
  func measure() async -> ContextBreakdown? {
    let transcript = await session.transcript
    do {
      return try ContextBreakdown(
        measuring: transcript, agentSections: agentSections, with: counter)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The token counter did not render the transcript. The usage update has no context breakdown.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId))
      return nil
    }
  }
}

extension RoutedACPAgent {
  /// The token count of each part of the context of `sessionId` (Testudo
  /// D228), with the transcript of its Router session and the token counter
  /// of its slot.
  ///
  /// The projector of the session calls it at the end of a prompt and at the
  /// end of a run (``SessionProjector``). It reads the entry at the time of
  /// the call, so after a model slot switch it reads the restored session
  /// and the counter of the new slot.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The breakdown, or `nil` when the session is not in the table
  ///   or the counter cannot render its transcript.
  nonisolated func contextBreakdown(of sessionId: SessionId) async -> ContextBreakdown? {
    await contextSource(of: sessionId)?.measure()
  }

  /// The parts that the measure of the context of `sessionId` reads.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The parts, or `nil` when the session is not in the table.
  private func contextSource(of sessionId: SessionId) -> SessionContextSource? {
    guard let entry = sessions[sessionId] else { return nil }
    return SessionContextSource(
      sessionId: sessionId, session: entry.session,
      counter: ConfigOptions.handle(for: entry.selectedSlot, of: residentProfile).tokenCounter,
      agentSections: entry.agentInstructionSections)
  }
}
