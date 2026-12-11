import FoundationModels
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsMultitool
import FoundationModelsRules

/// The hook visitor of the rule gate (card ^bvb4ck3, D1): each tool call of
/// the model goes through the rule gate of its session before the tool runs.
///
/// The agent registers one visitor on its dispatcher. For each
/// `PreToolUse`, the visitor finds the gate and the tools of the session of
/// the event (``RoutedACPAgent/ruleGateScope(of:)``), makes the work of the
/// call (``RuleGateWork/work(ofToolCall:argumentsJSON:among:)``) and checks
/// it. A denial blocks the call: Router gives the message of the denial,
/// which names each rule and its reason, to the model as the output of the
/// call.
///
/// The visitor holds the agent weakly: the agent holds the dispatcher, and
/// the dispatcher holds the visitor. When the agent is gone, each call is
/// blocked, because no gate can check it.
final class RuleGateHook: HookVisitor, @unchecked Sendable {
  /// The reason of a call that comes when the agent is gone.
  static let agentGoneReason = "The rule check cannot run, because the agent stopped. The call did not run."

  /// The reason of a call whose arguments give no content. Router refuses such a call before the
  /// hook (the arguments of an event are the raw JSON of the call itself); the hook refuses it
  /// too, so that a rule never decides on a call that it cannot read.
  static let noArgumentsReason =
    "NO_ARGUMENTS: The call has no arguments, so no rule can check it. The call did not run. "
    + "Send the arguments as a JSON object."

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
  ///   message of the denial, or with the refusal of the arguments
  ///   (``ModelJSONText``) or of a GraphQL document (``OverlappingFields``).
  func pre(_ context: HookContext<PreToolUse>) async -> PreDecision<PreToolUse> {
    guard let agent else {
      return .block(reason: Self.agentGoneReason)
    }
    guard !context.event.argumentsJSON.allSatisfy(\.isWhitespace) else {
      return .block(reason: Self.noArgumentsReason)
    }
    if let refusal = ModelJSONText.refusal(of: context.event.argumentsJSON) {
      return .block(reason: "\(refusal.code): \(refusal.message)")
    }
    let scope = await agent.ruleGateScope(of: context.session)
    if let refusal = await documentRefusal(of: context.event, in: scope) {
      return .block(reason: "\(refusal.code): \(refusal.message)")
    }
    let work = RuleGateWork.work(
      ofToolCall: context.event.toolName, argumentsJSON: context.event.argumentsJSON,
      among: scope.tools, lookup: scope.lookup)
    let run = RuleGateWork.shellRun(
      ofToolCall: context.event.toolName, argumentsJSON: context.event.argumentsJSON,
      among: scope.tools, lookup: scope.lookup)
    let verdict = await RuleGateWork.check(work, run: run, with: scope.gate, lookup: scope.lookup)
    guard let denial = verdict.denial else {
      return .proceed
    }
    return .block(reason: denial.message)
  }

  /// The refusal of the GraphQL document of a call. A call of the name
  /// `graphql` is checked also when the scope has no tool of that name. When
  /// the scope has no schema for it, for example for an event of no session of
  /// the agent, the call is refused.
  ///
  /// - Parameters:
  ///   - event: The event of the call.
  ///   - scope: The scope of the session of the event.
  /// - Returns: The refusal, or `nil`.
  private func documentRefusal(of event: PreToolUse, in scope: RuleGateScope) async
    -> GraphQLFieldDenial?
  {
    let tool = scope.tools.first(where: { $0.name == event.toolName })
    if let tool, !(tool is UnifiedGraphQLTool) {
      return await OverlappingFields.refusal(ofCallOf: tool, argumentsJSON: event.argumentsJSON)
    }
    guard tool != nil || event.toolName == ToolCatalog.graphQLToolName else {
      return nil
    }
    return await OverlappingFields.refusal(
      ofGraphQLCall: event.argumentsJSON, on: scope.composedDocuments?.endpoint)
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

  /// The composed schema of the `graphql` tool that runs the call, or `nil`
  /// when the agent does not know it.
  var composedDocuments: ComposedDocumentSchema? = nil

  /// The lookup of the operations of ``tools`` (``RuleGateWork/operationLookup(of:)``).
  var lookup: OperationLookup {
    RuleGateWork.operationLookup(of: tools)
  }
}
