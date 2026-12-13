import FoundationModels
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsRules

/// The hook visitor of the rule gate (card ^bvb4ck3, D1): rules hook the lifecycle events of a
/// session, and a tool call is one of them.
///
/// The agent registers one visitor on its dispatcher. The visitor has a method for each of the
/// nine events of Hooks. Each method finds the gate of the session of the event
/// (``RoutedACPAgent/ruleGateScope(of:)``), gives it the event and the real payload of the event
/// (`RuleEventPayload`), and uses the verdict:
///
/// - `PrePrompt`, `PreToolUse` and `PreToolResult` are blocking events. A denial blocks: Router
///   gives the message of the denial, which names each rule and its reason, to the model. For a
///   `PreToolUse` it is the output of the call, and for a `PreToolResult` it replaces the output.
/// - `SessionStart`, `SessionEnd`, `PostPrompt`, `PostToolUse`, `CompactionStarted` and
///   `CompactionEnded` are observe events. The gate allows them. A match is in the
///   `wouldHaveDenied` of the check record of the gate.
///
/// A rule names its events with `events`. A rule with no `events` key is checked at `PreToolUse`
/// only, so the tool gate is as it was before the other events.
///
/// The visitor holds the agent weakly: the agent holds the dispatcher, and the dispatcher holds
/// the visitor. When the agent is gone, each blocking event is blocked, because no gate can
/// check it.
final class RuleGateHook: HookVisitor, @unchecked Sendable {
  /// The reason of a blocked event that comes when the agent is gone.
  static let agentGoneReason =
    "The rule check cannot run, because the agent stopped. The call did not run."

  /// The agent whose sessions the visitor checks. Weak, to break the cycle
  /// agent → dispatcher → visitor → agent. It is set one time, in the
  /// initializer, and never changes.
  private weak var agent: RoutedACPAgent?

  /// Makes the visitor of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  // MARK: - Blocking events

  /// Checks one prompt against the rules of its session, before it goes to the model.
  ///
  /// - Parameter context: The session and the `PrePrompt` event.
  /// - Returns: `.proceed` when the prompt goes on, or `.block(reason:)` with the message of the
  ///   denial.
  func pre(_ context: HookContext<PrePrompt>) async -> PreDecision<PrePrompt> {
    let reason = await denialReason(
      of: context.session, at: .prePrompt, payload: .prompt(text: context.event.text))
    return reason.map { .block(reason: $0) } ?? .proceed
  }

  /// Checks one tool call against the rules of its session.
  ///
  /// - Parameter context: The session and the `PreToolUse` event.
  /// - Returns: `.proceed` when the call runs, or `.block(reason:)` with the
  ///   message of the denial.
  func pre(_ context: HookContext<PreToolUse>) async -> PreDecision<PreToolUse> {
    guard let agent else {
      return .block(reason: Self.agentGoneReason)
    }
    let scope = await agent.ruleGateScope(of: context.session)
    let work = RuleGateWork.work(
      ofToolCall: context.event.toolName, argumentsJSON: context.event.argumentsJSON,
      among: scope.tools, lookup: scope.lookup)
    let verdict = await RuleJudgingNotice.$sink.withValue(agent.judgingSink(of: context.session)) {
      await RuleGateWork.check(work, with: scope.gate, lookup: scope.lookup)
    }
    guard let denial = verdict.denial else {
      return .proceed
    }
    if context.event.toolName == ToolCatalog.askToolName {
      await agent.showAskRefusal(ofGate: scope.gate)
    }
    return .block(reason: RuleRefusalText.message(of: denial))
  }

  /// Checks the output of one tool against the rules of its session, before it goes to the model.
  ///
  /// - Parameter context: The session and the `PreToolResult` event.
  /// - Returns: `.proceed` when the output goes on, or `.block(reason:)` with the message of the
  ///   denial, which replaces the output.
  func pre(_ context: HookContext<PreToolResult>) async -> PreDecision<PreToolResult> {
    let event = context.event
    let payload = RuleEventPayload.toolResult(
      tool: event.toolName, op: RuleGateWork.op(ofArguments: event.argumentsJSON),
      text: event.output)
    let reason = await denialReason(of: context.session, at: .preToolResult, payload: payload)
    return reason.map { .block(reason: $0) } ?? .proceed
  }

  // MARK: - Observe events

  /// Checks the start of a session against the rules of the session.
  ///
  /// - Parameter context: The session and the `SessionStart` event.
  func post(_ context: HookContext<SessionStart>) async {
    await observe(context.session, at: .sessionStart, payload: .session(id: context.session.sessionID))
  }

  /// Checks the end of a session against the rules of the session.
  ///
  /// - Parameter context: The session and the `SessionEnd` event.
  func post(_ context: HookContext<SessionEnd>) async {
    await observe(context.session, at: .sessionEnd, payload: .session(id: context.session.sessionID))
  }

  /// Checks the end of a prompt against the rules of its session. The event has no text of the
  /// prompt, so the payload is the outcome of the prompt (``RuleGateText/describing(_:)``).
  ///
  /// - Parameter context: The session and the `PostPrompt` event.
  func post(_ context: HookContext<PostPrompt>) async {
    await observe(
      context.session, at: .postPrompt,
      payload: .prompt(text: RuleGateText.describing(context.event.outcome)))
  }

  /// Checks a tool call that ran against the rules of its session. The payload is the work of the
  /// call, as at `PreToolUse`.
  ///
  /// - Parameter context: The session and the `PostToolUse` event.
  func post(_ context: HookContext<PostToolUse>) async {
    guard let agent else {
      return
    }
    let scope = await agent.ruleGateScope(of: context.session)
    let work = RuleGateWork.work(
      ofToolCall: context.event.toolName, argumentsJSON: context.event.argumentsJSON,
      among: scope.tools, lookup: scope.lookup)
    _ = await RuleJudgingNotice.$sink.withValue(agent.judgingSink(of: context.session)) {
      await scope.gate.check(.postToolUse, payload: .tool(work), lookup: scope.lookup)
    }
  }

  /// Checks the start of a compaction against the rules of its session. The payload is the reason
  /// of the compaction.
  ///
  /// - Parameter context: The session and the `CompactionStarted` event.
  func post(_ context: HookContext<CompactionStarted>) async {
    await observe(
      context.session, at: .compactionStarted, payload: .compaction(text: context.event.reason))
  }

  /// Checks the end of a compaction against the rules of its session. The payload is the outcome
  /// of the compaction (``RuleGateText/describing(_:)``).
  ///
  /// - Parameter context: The session and the `CompactionEnded` event.
  func post(_ context: HookContext<CompactionEnded>) async {
    await observe(
      context.session, at: .compactionEnded,
      payload: .compaction(text: RuleGateText.describing(context.event.outcome)))
  }

  // MARK: - The check

  /// Checks a blocking event that is not a tool call.
  ///
  /// - Parameters:
  ///   - session: The session of the event.
  ///   - event: The event.
  ///   - payload: The payload of the event.
  /// - Returns: The message to block with, or `nil` when the event goes on.
  private func denialReason(
    of session: HookSession, at event: RuleEvent, payload: RuleEventPayload
  ) async -> String? {
    guard let agent else {
      return Self.agentGoneReason
    }
    let scope = await agent.ruleGateScope(of: session)
    let verdict = await RuleJudgingNotice.$sink.withValue(agent.judgingSink(of: session)) {
      await scope.gate.check(event, payload: payload)
    }
    return verdict.denial.map(RuleRefusalText.message(of:))
  }

  /// Checks an observe event that is not a tool call. The gate allows it, and its check record
  /// holds a match.
  ///
  /// - Parameters:
  ///   - session: The session of the event.
  ///   - event: The event.
  ///   - payload: The payload of the event.
  private func observe(
    _ session: HookSession, at event: RuleEvent, payload: RuleEventPayload
  ) async {
    guard let agent else {
      return
    }
    let scope = await agent.ruleGateScope(of: session)
    _ = await RuleJudgingNotice.$sink.withValue(agent.judgingSink(of: session)) {
      await scope.gate.check(event, payload: payload)
    }
  }
}

/// The rule gate of one session and its top-level tools, for the check of a
/// tool call of the model.
struct RuleGateScope: Sendable {
  /// The rule gate.
  let gate: RuleGate

  /// The top-level tools of the session, which give the operation of a
  /// call. Empty for a call with no session.
  let tools: [any FoundationModels.Tool]

  /// The lookup of the operations of ``tools`` (``RuleGateWork/operationLookup(of:)``).
  var lookup: OperationLookup {
    RuleGateWork.operationLookup(of: tools)
  }
}
