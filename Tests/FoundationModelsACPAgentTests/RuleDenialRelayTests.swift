import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The relay of a rule denial (ACPA-2, D64): a `.ruleDenied` Router event
/// goes to the client as one `tool_call_update` of the denied call, with
/// `SAH.RuleDenial` in `_meta["sah/ruleDenial"]`. The state of the session
/// does not change.
@Suite struct RuleDenialRelayTests {
  // MARK: - Constants

  /// The completion token of the run that the rules denied. It is the
  /// `correlationID` of the event and the wire id of the call.
  private static let completionToken = "01RULEDENIEDRUNTOKEN000000"

  /// The tool of the denied run.
  private static let toolName = "codemode"

  /// The op of the denied run.
  private static let opName = "run code"

  /// The denial message for the model and the user: the `detail` of the event.
  private static let message = "The rule user:no-push-to-main denied this action."

  /// The action that did not run.
  private static let action = "git push origin main"

  /// The basis of the scripted denial, as the wire spells it.
  private static let judgedBasis = "judged"

  /// The full id of the user rule of the scripted denial.
  private static let userRuleId = "user:no-push-to-main"

  /// The sentence of the user rule.
  private static let userRuleSentence = "Never push to the main branch."

  /// The reason of the judge for the user rule.
  private static let userRuleReason = "The command pushes to main."

  /// The agent id of the scripted agent rule.
  private static let agentId = "reviewer"

  /// The full id of the scripted agent rule: `agent:<agentId>/<name>`.
  private static let agentRuleId = "agent:reviewer/no-deletes"

  /// The Extras layer name of the user layer.
  private static let userLayerName = "user"

  /// The Extras layer name of the built-in layer.
  private static let builtInLayerName = "builtin"

  /// The Extras layer name of the agent layer.
  private static let agentLayerName = "agent"

  // MARK: - Fixtures

  /// Makes a denied rule with the scripted sentence and reason.
  ///
  /// - Parameters:
  ///   - id: The full id of the rule.
  ///   - layer: The Extras layer name of the rule.
  /// - Returns: The denied rule.
  private static func makeDeniedRule(id: String, layer: String)
    -> OperationRuleDenial.DeniedRule
  {
    OperationRuleDenial.DeniedRule(
      id: id, layer: layer, sentence: userRuleSentence, reason: userRuleReason)
  }

  /// Makes the scripted denial with one rule.
  ///
  /// - Parameter rule: The rule that denied the action.
  /// - Returns: The denial.
  private static func makeDenial(rule: OperationRuleDenial.DeniedRule) -> OperationRuleDenial {
    OperationRuleDenial(action: action, basis: judgedBasis, rules: [rule])
  }

  /// The scripted denial of the user rule.
  private static let userDenial = makeDenial(
    rule: makeDeniedRule(id: userRuleId, layer: userLayerName))

  /// Makes a `.ruleDenial` event of the denied run.
  ///
  /// - Parameter denial: The payload of the event, or `nil` for an event
  ///   that breaks the upstream contract and carries none.
  /// - Returns: The event.
  private static func makeEvent(denial: OperationRuleDenial?) -> OperationEvent {
    OperationEvent(
      tool: toolName, op: opName, correlationID: completionToken, kind: .ruleDenial,
      detail: message, ruleDenial: denial)
  }

  /// The tool call updates that one prompt with the denial of `denial` sends.
  ///
  /// - Parameter denial: The payload of the event.
  /// - Returns: The tool call updates, in send order.
  private static func sentCallUpdates(denial: OperationRuleDenial?) async -> [ToolCallUpdate] {
    toolCallUpdates(
      in: await SyntheticPrompt.sentUpdates([.ruleDenied(makeEvent(denial: denial))]))
  }

  /// The wire layers of the denial of one rule.
  ///
  /// - Parameters:
  ///   - id: The full id of the rule.
  ///   - layer: The Extras layer name of the rule.
  /// - Returns: The layers of the wire entries.
  private static func mappedLayers(ofRuleId id: String, layer: String) -> [SAH.RuleDenial.Layer] {
    RuleDenialMeta.ruleDenial(
      from: makeDenial(rule: makeDeniedRule(id: id, layer: layer)), message: message
    ).rules.map(\.layer)
  }

  // MARK: - The relay

  /// A denial sends one update, and that update carries the wire denial
  /// in `_meta["sah/ruleDenial"]`.
  @Test func aDenialSendsOneUpdateWithTheDenialMeta() async {
    let expected = SAH.RuleDenial(
      rules: [
        SAH.RuleDenial.Entry(
          id: Self.userRuleId, layer: SAH.RuleDenial.Layer(kind: .user),
          sentence: Self.userRuleSentence, reason: Self.userRuleReason)
      ],
      basis: .judged, message: Self.message)

    let updates = await Self.sentCallUpdates(denial: Self.userDenial)

    #expect(updates.map { SAH.RuleDenial.extract(from: patchValue($0.meta)) } == [expected])
  }

  /// The update of a denial keys on the wire call of the denied run.
  @Test func theDenialUpdateKeysOnTheCallOfTheRun() async {
    let updates = await Self.sentCallUpdates(denial: Self.userDenial)

    #expect(updates.map(\.toolCallId.rawValue) == [Self.completionToken])
  }

  /// A denial does not change the status of the call: the result of the
  /// tool gives the status.
  @Test func theDenialUpdateLeavesTheStatusOfTheCall() async {
    let updates = await Self.sentCallUpdates(denial: Self.userDenial)

    #expect(updates.map(\.status) == [.unchanged])
  }

  /// A denial does not change the state of the session (never
  /// `needsInput`, D64): the prompt sends the denial update, the facts of
  /// the turn and its idle terminator, and no other state update.
  @Test func aDenialLeavesTheSessionState() async {
    let updates = await SyntheticPrompt.sentUpdates([
      .ruleDenied(Self.makeEvent(denial: Self.userDenial))
    ])

    #expect(updates.map(\.kind) == [.toolCallUpdate, .agentMessage, .stateUpdate])
  }

  /// An event that carries no denial payload sends no update.
  @Test func anEventWithNoDenialSendsNoUpdate() async {
    let updates = await Self.sentCallUpdates(denial: nil)

    #expect(updates.isEmpty)
  }

  // MARK: - The mapping

  /// The Extras name `builtin` of the built-in layer maps to the wire kind
  /// `builtIn`.
  @Test func theBuiltInLayerMapsToTheWireKind() {
    let layers = Self.mappedLayers(ofRuleId: "builtin:no-rm", layer: Self.builtInLayerName)

    #expect(layers == [SAH.RuleDenial.Layer(kind: .builtIn)])
  }

  /// The agent layer takes the agent id from the full id of the rule.
  @Test func theAgentLayerTakesTheAgentIdFromTheRuleId() {
    let layers = Self.mappedLayers(ofRuleId: Self.agentRuleId, layer: Self.agentLayerName)

    #expect(layers == [SAH.RuleDenial.Layer(kind: .agent, agentId: Self.agentId)])
  }

  /// An agent rule whose id has no agent id gets an agent layer with no id.
  @Test func anAgentRuleIdWithNoAgentIdGivesNoAgentId() {
    let layers = Self.mappedLayers(ofRuleId: Self.userRuleId, layer: Self.agentLayerName)

    #expect(layers == [SAH.RuleDenial.Layer(kind: .agent)])
  }

  /// A basis that the wire does not know stays as its raw text.
  @Test func anUnknownBasisKeepsItsRawText() {
    let basis = "consensus"
    let denial = RuleDenialMeta.ruleDenial(
      from: OperationRuleDenial(action: Self.action, basis: basis, rules: []),
      message: Self.message)

    #expect(denial.basis.rawValue == basis)
  }

  /// The id of the rule check record of the denial goes to `checkId`.
  @Test func theCheckIdOfTheDenialGoesToTheWire() {
    let checkID = "01RULECHECKRECORD000000000"
    let denial = RuleDenialMeta.ruleDenial(
      from: OperationRuleDenial(
        action: Self.action, basis: Self.judgedBasis, rules: [], checkID: checkID),
      message: Self.message)

    #expect(denial.checkId == checkID)
  }

  /// A denial with no check id gives no `checkId`.
  @Test func aDenialWithNoCheckIdGivesNoCheckId() {
    let denial = RuleDenialMeta.ruleDenial(
      from: OperationRuleDenial(action: Self.action, basis: Self.judgedBasis, rules: []),
      message: Self.message)

    #expect(denial.checkId == nil)
  }
}
