import FoundationModels
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsRules

/// The hook visitor of the rule gate (card ^bvb4ck3, D1): each tool call of
/// the model goes through the rule gate of its session before the tool runs.
///
/// The agent registers one visitor on its dispatcher. For each
/// `PreToolUse`, the visitor finds the gate and the tools of the session of
/// the event (``RoutedACPAgent/ruleGateScope(of:)``), makes the work of the
/// call (``RuleGateWork/work(ofToolCall:argumentsJSON:among:lookup:)``) from
/// its arguments with each secret value removed (``SecretArgumentRedaction``,
/// card ^ydpf5mm) and checks it. A denial blocks the call: Router gives the message of the denial,
/// which names each rule and its reason, to the model as the output of the
/// call. A call that no deny rule can check is blocked with
/// ``UnreadableSecretCallError`` (card ^s8gz3tc).
///
/// The visitor holds the agent weakly: the agent holds the dispatcher, and
/// the dispatcher holds the visitor. When the agent is gone, each call is
/// blocked, because no gate can check it.
final class RuleGateHook: HookVisitor, @unchecked Sendable {
  /// The reason of a call that comes when the agent is gone.
  static let agentGoneReason = "The rule check cannot run, because the agent stopped. The call did not run."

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

  /// Checks one tool call against the rules of its session.
  ///
  /// - Parameter context: The session and the `PreToolUse` event.
  /// - Returns: `.proceed` when the call runs, or `.block(reason:)` with the
  ///   message of the denial, or with the error of a call that no rule can check.
  func pre(_ context: HookContext<PreToolUse>) async -> PreDecision<PreToolUse> {
    guard let agent else {
      return .block(reason: Self.agentGoneReason)
    }
    let scope = await agent.ruleGateScope(of: context.session)
    if let refusal = SecretArgumentRedaction.refusal(
      ofCallWith: context.event.argumentsJSON, hasDenyRule: scope.gate.hasDenyRule)
    {
      return .block(reason: refusal.toolAnswer)
    }
    let work = RuleGateWork.work(
      ofToolCall: context.event.toolName,
      argumentsJSON: SecretArgumentRedaction.redacted(context.event.argumentsJSON),
      among: scope.tools, lookup: scope.lookup)
    guard let denial = await RuleGateWork.check(work, with: scope.gate, lookup: scope.lookup).denial
    else {
      return .proceed
    }
    return .block(reason: denial.message)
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
