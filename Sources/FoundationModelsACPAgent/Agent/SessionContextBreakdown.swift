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

  /// The resolved working context of the slot of the session, in tokens: the window that the
  /// context fill of the session divides by.
  let windowTokens: Int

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

  /// The `usage_update` of the current transcript of `sessionId`, before a new prompt (card
  /// 01M8Y8QKVR0RAY59JWBKF3QE4P): `used` is the token count of the whole model transcript,
  /// `size` is the window of the slot, and the `_meta` has the context breakdown.
  ///
  /// A restored session and a fork have a transcript before their first new turn. With no
  /// update, the client shows no context use (or 0%) until that turn ends. The restore and the
  /// fork send this update at once, so the gauge shows the context that the next turn reads.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The update, or `nil` when the session is not in the table or the counter cannot
  ///   render its transcript.
  nonisolated func transcriptUsageUpdate(of sessionId: SessionId) async -> UsageUpdate? {
    guard let source = await contextSource(of: sessionId),
      let breakdown = await source.measure()
    else {
      return nil
    }
    var usage = UsageUpdate(size: source.windowTokens, used: breakdown.transcriptTokens)
    usage.meta = breakdown.meta(used: usage.used)
    return usage
  }

  /// The parts that the measure of the context of `sessionId` reads.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The parts, or `nil` when the session is not in the table.
  private func contextSource(of sessionId: SessionId) -> SessionContextSource? {
    guard let entry = sessions[sessionId] else { return nil }
    let handle = ConfigOptions.handle(for: entry.selectedSlot, of: residentProfile)
    return SessionContextSource(
      sessionId: sessionId, session: entry.session, counter: handle.tokenCounter,
      windowTokens: handle.contextTokens, agentSections: entry.agentInstructionSections)
  }
}
