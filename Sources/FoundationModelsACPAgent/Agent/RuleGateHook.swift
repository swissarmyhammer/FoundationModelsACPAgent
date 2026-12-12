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
  ///   message of the denial, or with the error of a call that no rule can
  ///   check, or with the refusal of a GraphQL document
  ///   (``OverlappingFields``).
  func pre(_ context: HookContext<PreToolUse>) async -> PreDecision<PreToolUse> {
    guard let agent else {
      return .block(reason: Self.agentGoneReason)
    }
    if let refusal = ModelJSONText.refusal(of: context.event.argumentsJSON) {
      return .block(reason: "\(refusal.code): \(refusal.message)")
    }
    if let refusal = SecretArgumentRedaction.refusal(ofCallWith: context.event.argumentsJSON) {
      return .block(reason: refusal.toolAnswer)
    }
    let scope = await agent.ruleGateScope(of: context.session)
    if let tool = scope.tools.first(where: { $0.name == context.event.toolName }),
      let refusal = OverlappingFields.refusal(
        ofCallOf: tool, argumentsJSON: context.event.argumentsJSON)
    {
      return .block(reason: "\(refusal.code): \(refusal.message)")
    }
    let argumentsJSON = SecretArgumentRedaction.redacted(context.event.argumentsJSON)
    let work = RuleGateWork.work(
      ofToolCall: context.event.toolName, argumentsJSON: argumentsJSON, among: scope.tools,
      lookup: scope.lookup)
    let run = RuleGateWork.shellRun(
      ofToolCall: context.event.toolName, argumentsJSON: argumentsJSON, among: scope.tools,
      lookup: scope.lookup)
    let verdict = await RuleGateWork.check(work, run: run, with: scope.gate, lookup: scope.lookup)
    guard let denial = verdict.denial else {
      return .proceed
    }
    if context.event.toolName == ToolCatalog.askToolName {
      await agent.showAskRefusal(ofGate: scope.gate)
    }
    return .block(reason: RuleRefusalText.message(of: denial))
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
