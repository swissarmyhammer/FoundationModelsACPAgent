import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsRouter

/// Whether the context window of the model of a session holds the agent of the session: its
/// instructions, its preloaded skills and its tool definitions.
///
/// The model reads these parts before the first word of the user, in each call, and no
/// compaction makes them smaller. So they are the fixed cost of the session. A compaction brings
/// the context down to the target of the session. When the fixed cost is the target or more, no
/// compaction has room for a summary, and the context only grows until the window is full.
///
/// The product decision (2026-12-16): the default agent is for a model with a window of 64K
/// tokens or more. The default agent is not made smaller for a smaller model. A session on a
/// smaller model starts, and the agent tells the person at the start what the model holds, what
/// the agent needs and what to change (``notice``). A compaction that cannot make room says the
/// same (``CompactionReporter``).
///
/// The measure uses the token counter of the model, so the fixed cost is the count that the
/// model itself reads.
struct ContextFit: Sendable, Equatable {
  /// The smallest context window of the default agent, in tokens: 64K. It is 64,000 and not
  /// 65,536, so a model whose window is stated in either way is large enough.
  static let minimumDefaultAgentWindowTokens = 64_000

  /// The context window of the model of the session, in tokens.
  let windowTokens: Int

  /// The tokens that the agent needs before the first word of the user: the instructions entry
  /// with its preloaded skills, and the tool definitions.
  let fixedTokens: Int

  /// The size that a compaction brings the context down to, in tokens.
  let targetTokens: Int

  /// Whether the session runs the default agent, which needs
  /// ``minimumDefaultAgentWindowTokens``.
  let usesDefaultAgent: Bool

  /// Makes a fit from its numbers.
  ///
  /// - Parameters:
  ///   - windowTokens: The context window of the model, in tokens.
  ///   - fixedTokens: The tokens that the agent needs before the first word of the user.
  ///   - targetTokens: The size that a compaction brings the context down to, in tokens.
  ///   - usesDefaultAgent: Whether the session runs the default agent.
  init(windowTokens: Int, fixedTokens: Int, targetTokens: Int, usesDefaultAgent: Bool) {
    self.windowTokens = windowTokens
    self.fixedTokens = fixedTokens
    self.targetTokens = targetTokens
    self.usesDefaultAgent = usesDefaultAgent
  }

  /// Measures the fit of `transcript` with `counter`.
  ///
  /// The fixed cost is the difference of two counts: the instructions entry of the transcript
  /// with one short prompt, and that prompt alone. A chat template can refuse a transcript with
  /// no user message, so the measure never counts the instructions entry alone. The frame that
  /// the template writes for the prompt is in both counts, so it is not in the difference.
  ///
  /// - Parameters:
  ///   - transcript: The transcript of the session. Its last instructions entry holds the
  ///     instructions and the tool definitions of now.
  ///   - counter: The token counter of the model of the session.
  ///   - windowTokens: The context window of the model, in tokens.
  ///   - compaction: The compaction settings of the session, whose target the fit reads.
  ///   - usesDefaultAgent: Whether the session runs the default agent.
  /// - Throws: What `counter` throws when it cannot render a transcript.
  init(
    measuring transcript: Transcript, with counter: any TokenCounter, windowTokens: Int,
    compaction: CompactionConfiguration, usesDefaultAgent: Bool
  ) throws {
    let probe = Transcript.Entry.prompt(
      Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: Self.probeText))]))
    let instructions = transcript.last { entry in
      if case .instructions = entry { return true }
      return false
    }
    let withInstructions = try counter.count(Transcript(entries: [instructions, probe].compactMap { $0 }))
    let alone = try counter.count(Transcript(entries: [probe]))
    self.init(
      windowTokens: windowTokens,
      fixedTokens: max(withInstructions - alone, 0),
      targetTokens: TokenBudget(
        limit: windowTokens, trigger: compaction.trigger, target: compaction.target
      ).targetTokens,
      usesDefaultAgent: usesDefaultAgent)
  }

  /// The text of the prompt that the measure counts beside the instructions entry.
  private static let probeText = "x"

  /// Whether no compaction of the session has room for a summary: the fixed cost is the target
  /// or more.
  var leavesNoRoomToCompact: Bool {
    fixedTokens >= targetTokens
  }

  /// Whether the window is smaller than the default agent needs.
  var windowIsUnderTheMinimum: Bool {
    usesDefaultAgent && windowTokens < Self.minimumDefaultAgentWindowTokens
  }

  /// Whether the person must change the model or the agent: one of the two conditions holds.
  var needsAChange: Bool {
    leavesNoRoomToCompact || windowIsUnderTheMinimum
  }

  // MARK: - The texts for the person

  /// The title of the notice at the start of a session.
  static let noticeTitle = "The context window of this model is too small for this agent."

  /// The `kind` of the notice in its `_meta`.
  static let noticeKind = "contextWindow"

  /// What the person can change, in one sentence. The notice of the start and the error of a
  /// compaction that cannot make room both end with it.
  static var advice: String {
    "Choose a model with a context window of \(text(of: minimumDefaultAgentWindowTokens)) tokens or more, "
      + "or use an agent with fewer skills and tools."
  }

  /// The two numbers that each text for the person starts with: the window of the model, and
  /// what the agent needs before the first word.
  var numbersText: String {
    "The model has a context window of \(Self.text(of: windowTokens)) tokens. "
      + "The agent needs \(Self.text(of: fixedTokens)) tokens before your first word, "
      + "for its instructions, its skills and its tools."
  }

  /// Why the session cannot compact, in one sentence with the target.
  var noRoomText: String {
    "A compaction must bring the context down to \(Self.text(of: targetTokens)) tokens, "
      + "and the agent alone needs more. So the session cannot compact, "
      + "and a long task stops when the window is full."
  }

  /// The description of the notice at the start of a session: the numbers, what follows from
  /// them, and what to change.
  var noticeDescription: String {
    let consequence =
      leavesNoRoomToCompact
      ? noRoomText
      : "This agent is made for a window of \(Self.text(of: Self.minimumDefaultAgentWindowTokens)) "
        + "tokens or more. A long task has little room."
    return "\(numbersText) \(consequence) \(Self.advice)"
  }

  /// The notice that tells the person at the start of the session, or `nil` when the window
  /// holds the agent. It is a warning that the client can show. It refuses nothing: the session
  /// starts.
  var notice: Notice? {
    guard needsAChange else { return nil }
    return Notice(
      severity: .warning, title: Self.noticeTitle, description: noticeDescription,
      meta: .object([
        "kind": .string(Self.noticeKind),
        "windowTokens": .number(Double(windowTokens)),
        "fixedTokens": .number(Double(fixedTokens)),
        "targetTokens": .number(Double(targetTokens)),
        "minimumWindowTokens": .number(Double(Self.minimumDefaultAgentWindowTokens)),
      ]))
  }

  /// A token count as a person reads it, for example `32,768`. The texts of the agent are
  /// English, so the grouping does not follow the locale of the process.
  ///
  /// - Parameter tokens: The count.
  /// - Returns: The text.
  static func text(of tokens: Int) -> String {
    tokens.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
  }
}

extension RoutedACPAgent {
  /// The fit of the window of the model of `sessionId` and its agent (``ContextFit``), with the
  /// transcript of its Router session and the token counter of its slot.
  ///
  /// It reads the entry at the time of the call, as ``contextBreakdown(of:)`` does. So after a
  /// model slot switch it measures against the window and the counter of the new slot, and after
  /// a change of the tools it counts the tool definitions of now.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The fit, or `nil` when the session is not in the table or the counter cannot
  ///   render its instructions. The failure of the counter goes to the log.
  func contextFit(of sessionId: SessionId) async -> ContextFit? {
    guard let entry = sessions[sessionId] else { return nil }
    let handle = ConfigOptions.handle(for: entry.selectedSlot, of: residentProfile)
    let usesDefaultAgent =
      entry.parentSessionId == nil && entry.agentOption?.current == ConfigOptions.defaultAgentValue
    let transcript = await entry.session.transcript
    do {
      return try ContextFit(
        measuring: transcript, with: handle.tokenCounter, windowTokens: handle.contextTokens,
        compaction: entry.configuration.compaction, usesDefaultAgent: usesDefaultAgent)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The token counter did not render the instructions. The session has no context fit.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId))
      return nil
    }
  }

  /// Tells the person one time, at the start of a new root session, that the window of the model
  /// is too small for the agent (``ContextFit/notice``). A window that holds the agent gives no
  /// notice.
  ///
  /// The history of the session keeps the notice, as it keeps the notice of a model change
  /// (``ModelChangeNoticeRecord``). So a `session/resume` replays it at its place, and the resume
  /// measures nothing again. The live notice goes out after the response of the request, because
  /// the client learns the id of the session from that response.
  ///
  /// - Parameter sessionId: The new session.
  func announceContextFit(of sessionId: SessionId) async {
    guard let notice = await contextFit(of: sessionId)?.notice else { return }
    if let record = ModelChangeNoticeRecord.record(of: notice), let entry = sessions[sessionId] {
      entry.retainedHistory.apply(record)
      writeHistory(of: sessionId, indexesSearch: false)
    }
    guard let connection = connections.path(forSession: sessionId)?.connection else { return }
    connection.afterRespondingInCurrentInstrumentationContext(
      { [weak connection] in await connection?.post(.notice(notice), in: sessionId) },
      onDiscard: {})
  }
}
