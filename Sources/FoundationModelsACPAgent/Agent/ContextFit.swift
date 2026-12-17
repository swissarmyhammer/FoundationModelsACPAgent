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
/// the agent needs and what to change (``notice``). A session that moves to a smaller model, by
/// a model slot switch or by a resume, says so one time for that model. A compaction that cannot
/// make room says the same (``CompactionReporter``).
///
/// The measure uses the token counter of the model, so the fixed cost is the count that the
/// model itself reads.
struct ContextFit: Sendable, Equatable {
  /// The smallest context window of the default agent, in tokens: 64K. It is 64,000 and not
  /// 65,536, so a model whose window is stated in either way is large enough.
  static let minimumDefaultAgentWindowTokens = 64_000

  /// The model of the session, as its reference states it, for example
  /// `mlx-community/Qwen3.8-27B-8bit`.
  let model: String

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
  ///   - model: The model of the session.
  ///   - windowTokens: The context window of the model, in tokens.
  ///   - fixedTokens: The tokens that the agent needs before the first word of the user.
  ///   - targetTokens: The size that a compaction brings the context down to, in tokens.
  ///   - usesDefaultAgent: Whether the session runs the default agent.
  init(model: String, windowTokens: Int, fixedTokens: Int, targetTokens: Int, usesDefaultAgent: Bool) {
    self.model = model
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
  ///   - model: The model of the session.
  ///   - windowTokens: The context window of the model, in tokens.
  ///   - compaction: The compaction settings of the session, whose target the fit reads.
  ///   - usesDefaultAgent: Whether the session runs the default agent.
  /// - Throws: What `counter` throws when it cannot render a transcript.
  init(
    measuring transcript: Transcript, with counter: any TokenCounter, model: String, windowTokens: Int,
    compaction: CompactionConfiguration, usesDefaultAgent: Bool
  ) throws {
    let probe = Transcript.Entry.prompt(
      Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: Self.probeText))]))
    let instructions = transcript.last(where: Self.isInstructions)
    let withInstructions = try counter.count(Transcript(entries: [instructions, probe].compactMap { $0 }))
    let alone = try counter.count(Transcript(entries: [probe]))
    self.init(
      model: model,
      windowTokens: windowTokens,
      fixedTokens: max(withInstructions - alone, 0),
      targetTokens: TokenBudget(
        limit: windowTokens, trigger: compaction.trigger, target: compaction.target
      ).targetTokens,
      usesDefaultAgent: usesDefaultAgent)
  }

  /// Whether `entry` is an instructions entry.
  ///
  /// - Parameter entry: An entry of a transcript.
  /// - Returns: `true` for an instructions entry.
  static func isInstructions(_ entry: Transcript.Entry) -> Bool {
    if case .instructions = entry { return true }
    return false
  }

  /// The instructions entry that a model call sends for `text` and `tools`: the text as its one
  /// segment, and the definition of each tool.
  ///
  /// - Parameters:
  ///   - text: The instructions text of a session.
  ///   - tools: The tools of the session.
  /// - Returns: The entry.
  static func instructionsEntry(text: String, tools: [any FoundationModels.Tool]) -> Transcript.Entry {
    .instructions(
      Transcript.Instructions(
        segments: [.text(Transcript.TextSegment(content: text))],
        toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) }))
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
        Self.modelMetaKey: .string(model),
        Self.windowMetaKey: .number(Double(windowTokens)),
        "fixedTokens": .number(Double(fixedTokens)),
        "targetTokens": .number(Double(targetTokens)),
        "minimumWindowTokens": .number(Double(Self.minimumDefaultAgentWindowTokens)),
      ]))
  }

  /// The member of the `_meta` of the notice that holds the model.
  private static let modelMetaKey = "model"

  /// The member of the `_meta` of the notice that holds the window of the model.
  private static let windowMetaKey = "windowTokens"

  /// What a notice of this fit is for: the model and its window. A session shows one notice for
  /// each key, so a model that stays gives no second notice.
  var noticeKey: String {
    Self.noticeKey(model: model, windowTokens: windowTokens)
  }

  /// The key of a model and its window (``noticeKey``).
  ///
  /// - Parameters:
  ///   - model: The model.
  ///   - windowTokens: The context window of the model, in tokens.
  /// - Returns: The key.
  private static func noticeKey(model: String, windowTokens: Int) -> String {
    "\(model) \(windowTokens)"
  }

  /// The key of a notice of a too small window that a history holds (``noticeKey``), read from
  /// its `_meta`.
  ///
  /// - Parameter update: An update of a history.
  /// - Returns: The key, or `nil` for each other update.
  static func noticeKey(in update: SessionUpdate) -> String? {
    guard case .notice(let notice) = update, case .object(let meta)? = notice.meta,
      case .string(noticeKind)? = meta["kind"], case .string(let model)? = meta[modelMetaKey],
      case .number(let window)? = meta[windowMetaKey]
    else { return nil }
    return noticeKey(model: model, windowTokens: Int(window))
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
  /// token counter of its slot.
  ///
  /// It reads the entry at the time of the call. So after a model slot switch it measures against
  /// the window and the counter of the new slot.
  ///
  /// The measure counts the instructions and the tools that the entry holds, which each model
  /// call of the session sends (``ContextFit/instructionsEntry(text:tools:)``). It does not read
  /// the transcript of the Router session: the transcript of a session that a restore made can
  /// hold an instructions entry with no text before its next model call (measured on 2026-12-16:
  /// a model slot switch of a new session gave a fixed cost of 0 from its transcript).
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The fit, or `nil` when the session is not in the table or the counter cannot
  ///   render its instructions. The failure of the counter goes to the log.
  func contextFit(of sessionId: SessionId) -> ContextFit? {
    guard let entry = sessions[sessionId] else { return nil }
    let handle = ConfigOptions.handle(for: entry.selectedSlot, of: residentProfile)
    let usesDefaultAgent =
      entry.parentSessionId == nil && entry.agentOption?.current == ConfigOptions.defaultAgentValue
    let transcript = Transcript(entries: [
      ContextFit.instructionsEntry(text: entry.instructions, tools: entry.surface.tools)
    ])
    do {
      return try ContextFit(
        measuring: transcript, with: handle.tokenCounter, model: handle.chosen.stringValue,
        windowTokens: handle.contextTokens, compaction: entry.configuration.compaction,
        usesDefaultAgent: usesDefaultAgent)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The token counter did not render the instructions. The session has no context fit.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId))
      return nil
    }
  }

  /// The notice of a too small window that the root session `sessionId` must show now
  /// (``ContextFit/notice``), or `nil`.
  ///
  /// A session shows the notice one time for each model that is too small
  /// (``ActiveSession/contextFitNoticeKey``):
  ///
  /// - a window that holds the agent gives no notice, and the session forgets its last notice;
  /// - the model of the last notice gives no second notice;
  /// - another model that is too small gives the notice again, because the person chose it.
  ///
  /// The call records the model of the notice that it returns, so the caller must show it.
  ///
  /// - Parameter sessionId: The session.
  /// - Returns: The notice, or `nil` when there is nothing new to tell, or for a nested session.
  func contextFitNoticeToShow(of sessionId: SessionId) -> Notice? {
    guard sessions[sessionId]?.parentSessionId == nil, let fit = contextFit(of: sessionId),
      let entry = sessions[sessionId]
    else { return nil }
    guard let notice = fit.notice else {
      sessions[sessionId]?.contextFitNoticeKey = nil
      return nil
    }
    guard entry.contextFitNoticeKey != fit.noticeKey else { return nil }
    sessions[sessionId]?.contextFitNoticeKey = fit.noticeKey
    return notice
  }

  /// Keeps a notice of a too small window in the history of a session, and writes the history
  /// file, as the history keeps the notice of a model change (``ModelChangeNoticeRecord``). So a
  /// `session/resume` replays the notice at its place.
  ///
  /// - Parameters:
  ///   - notice: The notice.
  ///   - sessionId: The session.
  private func keepContextFitNotice(_ notice: Notice, in sessionId: SessionId) {
    guard let record = ModelChangeNoticeRecord.record(of: notice), let entry = sessions[sessionId]
    else { return }
    entry.retainedHistory.apply(record)
    writeHistory(of: sessionId, indexesSearch: false)
  }

  /// Tells the person one time, at the start of a new root session, that the window of the model
  /// is too small for the agent (``ContextFit/notice``). A window that holds the agent gives no
  /// notice.
  ///
  /// The live notice goes out after the response of the request, because the client learns the
  /// id of the session from that response.
  ///
  /// - Parameter sessionId: The new session.
  func announceContextFit(of sessionId: SessionId) {
    guard let notice = contextFitNoticeToShow(of: sessionId) else { return }
    keepContextFitNotice(notice, in: sessionId)
    guard let connection = connections.path(forSession: sessionId)?.connection else { return }
    connection.afterRespondingInCurrentInstrumentationContext(
      { [weak connection] in await connection?.post(.notice(notice), in: sessionId) },
      onDiscard: {})
  }

  /// Tells the person, after a model slot switch moved a session to another model, that the
  /// window of that model is too small for the agent. The person chose the model, for example
  /// in the model menu of the client, so the notice goes out at once. A model that holds the
  /// agent, and the model of the last notice, give no notice
  /// (``contextFitNoticeToShow(of:)``).
  ///
  /// - Parameter sessionId: The session that moved.
  func announceContextFitAfterModelSwitch(of sessionId: SessionId) async {
    guard let notice = contextFitNoticeToShow(of: sessionId) else { return }
    keepContextFitNotice(notice, in: sessionId)
    await connections.path(forSession: sessionId)?.connection.post(.notice(notice), in: sessionId)
  }

  /// Keeps the notice of a too small window at the end of the history of a session that a
  /// `session/resume` restored, before the replay, so the replay sends it.
  ///
  /// The history says what the person already knows: its last notice of a too small window is
  /// for one model and one window. A resume onto that model tells nothing again. A resume that
  /// moved the session to another model (`modelChanged`), and a resume onto a window that is too
  /// small now with no notice in the history, add the notice one time.
  ///
  /// - Parameters:
  ///   - sessionId: The restored root session.
  ///   - modelChanged: Whether the restore moved the session to another model of its slot. The
  ///     last notice of the history then says nothing about the model of now.
  func keepContextFitNotice(ofResumed sessionId: SessionId, modelChanged: Bool) {
    guard let entry = sessions[sessionId] else { return }
    if !modelChanged {
      sessions[sessionId]?.contextFitNoticeKey =
        entry.history.replayedTranscriptUpdates.reversed().lazy.compactMap(ContextFit.noticeKey(in:)).first
    }
    guard let notice = contextFitNoticeToShow(of: sessionId) else { return }
    keepContextFitNotice(notice, in: sessionId)
  }
}
