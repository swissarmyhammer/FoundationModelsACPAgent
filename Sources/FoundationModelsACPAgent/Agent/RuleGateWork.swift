import Foundation
import FoundationModels
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import FoundationModelsSkills
import GraphQL
import Operations

/// The rule work of the tool call that the rule gate of a session checks at `PreToolUse`
/// (card ^bvb4ck3): one call is one event, with its tool, its operation, its arguments and its
/// facts.
///
/// Rules decides the verdict. This type only tells Rules what the call is. It reads no shell
/// command, no document and no path of the arguments: the judge reads the text of the call.
enum RuleGateWork {
  /// The key of the code in the arguments of a `runCode` call.
  private static let codeKey = "code"

  /// The key of the operation in the arguments of an operation tool.
  private static let opKey = "op"

  // MARK: - A tool call of the model

  /// The work of one tool call of the model: a tool call with the raw `op` text of the call.
  /// The gate resolves it with the lookup of the session (``check(_:with:lookup:)``). The facts,
  /// the read-only mark and the app parameters come from the declared operation that the call
  /// resolves to (``declaredOperation(of:arguments:in:)``). A call that does not resolve, for
  /// example a call of a tool with no `op`, a `runCode` snippet or a GraphQL document, has each
  /// fact (`RuleWork.unknownFacts`, `read` too): each `actions` hint of a rule then keeps the
  /// rule, and the judge reads the call and decides (the decision of the user of 2026-12-07).
  /// The gate does not refuse the call when no rule applies.
  ///
  /// - Parameters:
  ///   - name: The name of the tool.
  ///   - argumentsJSON: The arguments of the call, as JSON text.
  ///   - tools: The top-level tools of the session.
  ///   - lookup: The lookup of the operations of `tools`
  ///     (``operationLookup(of:)``).
  /// - Returns: The work.
  static func work(
    ofToolCall name: String, argumentsJSON: String, among tools: [any FoundationModels.Tool],
    lookup: OperationLookup
  ) -> RuleWork {
    let op = text(at: opKey, in: argumentsJSON)
    guard
      let descriptor = (try? GeneratedContent(json: argumentsJSON)).flatMap({
        declaredOperation(of: name, arguments: $0, in: lookup)
      })
    else {
      return .toolCall(
        tool: name, op: op, argumentsJSON: argumentsJSON, isReadOnly: false,
        facts: RuleWork.unknownFacts)
    }
    return .toolCall(
      tool: name, op: op, argumentsJSON: argumentsJSON, isReadOnly: descriptor.isReadOnly,
      facts: facts(of: descriptor.facts), appParameters: descriptor.appParameters)
  }

  // MARK: - The resolution of an operation

  /// The lookup of the operations of `tools`: the one resolution of the agent
  /// for the rule gate and for the protection of a skill load (card
  /// ^z8700f2), the shared `OperationLookup` of Extras.
  ///
  /// A tool that wraps an operation tool and is not `OperationDescribing`
  /// itself (`models`), or that gives only the exact match of the default
  /// (`skills`), goes in as its operation tool, so the lookup
  /// resolves with the resolver of that tool: the model form, the long form,
  /// and the aliases of the verbs and the nouns. A tool that resolves its own
  /// calls (`agents`, `OperationDescribing`) goes in as it is.
  ///
  /// - Parameter tools: The tools.
  /// - Returns: The lookup.
  static func operationLookup(of tools: [any FoundationModels.Tool]) -> OperationLookup {
    OperationLookup(tools: tools.map(resolvingTool(of:)))
  }

  /// The tool that resolves the calls of `tool`: its operation tool when
  /// `tool` wraps one, else `tool`.
  ///
  /// - Parameter tool: The tool.
  /// - Returns: The tool for the lookup.
  static func resolvingTool(of tool: any FoundationModels.Tool)
    -> any FoundationModels.Tool
  {
    switch tool {
    case let skills as SkillsCatalogTool: skills.operationTool
    case let models as ModelsTool: models.operationTool
    default: tool
    }
  }

  /// The declared operation that a call of the tool `tool` runs.
  ///
  /// - Parameters:
  ///   - tool: The name of the tool.
  ///   - arguments: The payload of the call.
  ///   - lookup: The lookup of the tools of the session.
  /// - Returns: The descriptor of the operation, or `nil` when the tool is
  ///   not an operation tool or the call does not resolve. A caller then
  ///   fails closed: it gives no operation words.
  static func declaredOperation(
    of tool: String, arguments: GeneratedContent, in lookup: OperationLookup
  ) -> OperationDescriptor? {
    lookup.operation(tool: tool, arguments: arguments).descriptor
  }

  /// Checks one work with the gate of a session and the lookup of the
  /// operations of the session: the one place where the agent gives the gate
  /// a work.
  ///
  /// Rules resolves the `op` of a call with the lookup, so a short form, a
  /// verb synonym or an alias of an operation cannot miss the hint of a rule
  /// (card ^z8700f2).
  ///
  /// - Parameters:
  ///   - work: The work.
  ///   - gate: The gate of the session.
  ///   - lookup: The lookup of the operations of the session.
  /// - Returns: The verdict.
  static func check(_ work: RuleWork, with gate: RuleGate, lookup: OperationLookup) async
    -> RuleVerdict
  {
    await gate.check(work, lookup: lookup)
  }

  // MARK: - The values of the arguments

  /// The code of the arguments of a `runCode` call: the text of the JSON,
  /// or its `code` text, else the arguments as they are.
  ///
  /// - Parameter argumentsJSON: The arguments, as JSON text.
  /// - Returns: The code.
  static func code(inArguments argumentsJSON: String) -> String {
    let value = jsonValue(of: argumentsJSON)
    return value as? String ?? text(at: codeKey, in: argumentsJSON) ?? argumentsJSON
  }

  /// The text at `key` of a JSON object.
  ///
  /// - Parameters:
  ///   - key: The key.
  ///   - argumentsJSON: The JSON text.
  /// - Returns: The text, or `nil` when the JSON is not an object or the
  ///   value is not text.
  private static func text(at key: String, in argumentsJSON: String) -> String? {
    (jsonValue(of: argumentsJSON) as? [String: Any])?[key] as? String
  }

  /// The value of JSON text, or `nil` when the text is not JSON.
  ///
  /// - Parameter json: The JSON text.
  /// - Returns: The value.
  private static func jsonValue(of json: String) -> Any? {
    try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])
  }

  /// The facts of Rules for the facts of Extras. The names are the same.
  ///
  /// - Parameter facts: The facts of an operation or of a call.
  /// - Returns: The facts.
  private static func facts(of facts: [OperationFact]) -> Set<ActionFact> {
    Set(facts.compactMap { ActionFact(rawValue: $0.rawValue) })
  }
}
