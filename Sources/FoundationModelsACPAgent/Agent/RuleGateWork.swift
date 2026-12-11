import Foundation
import FoundationModels
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import FoundationModelsSkills
import GraphQL
import Operations

/// The rule work of each call that the rule gate of a session checks
/// (card ^bvb4ck3): a tool call of the model (``RuleGateHook``), a call
/// inside a `runCode` snippet (the inner call check of Multitool), and the
/// code of a snippet.
///
/// Rules decides the verdict. This type only tells Rules what the call is:
/// its tool, its operation, its arguments and its facts.
enum RuleGateWork {
  /// The path of a shell command inside a snippet, as Multitool names it
  /// (`tools.shell.run`, the verb `run shell`). Rules gets the command of such a call as a
  /// shell command, so the `commands` hint and the hard check read it.
  static let shellRunPath = "shell.run"

  /// The path of the nested `runCode` inside a snippet, and the name of the
  /// top-level `runCode` tool, as Multitool names them.
  static let runCodePath = "runCode"

  /// The key of the command in the arguments of a shell call.
  private static let commandKey = "command"

  /// The key of the code in the arguments of a `runCode` call.
  private static let codeKey = "code"

  /// The key of the operation in the arguments of an operation tool.
  private static let opKey = "op"

  /// The key of the document in the arguments of a call of `graphql`.
  private static let queryKey = "query"

  // MARK: - A call inside a snippet

  /// The work of one call inside a running snippet.
  ///
  /// - A shell command is ``RuleWork/shell(command:)`` with the command
  ///   that the call runs. When the command is not text, the whole
  ///   arguments are the command: no step can read them, so no hint drops
  ///   the rule.
  /// - The nested `runCode` is a snippet (``snippet(code:)``).
  /// - Each other call is a tool call with the declared name of the
  ///   operation that Multitool resolved (`InnerCall.operation`, for example
  ///   `edit file` for `tools.files.edit`), else the raw `op` of the binding,
  ///   the arguments that it runs with and the facts that Multitool gives. A
  ///   call that Multitool cannot resolve (`InnerCall.isUnresolved`) has each
  ///   fact of Rules (`RuleWork.unknownFacts`), also `first-read`, which no
  ///   fact of Multitool names (fail closed).
  ///   Its tool is the first part of its path. The gate resolves the `op`
  ///   with the lookup of the session (``check(_:with:lookup:)``), so a
  ///   short form or a synonym in it cannot miss the `commands` hint of a
  ///   rule (card ^z8700f2).
  /// - A `tools.graphql` call reads only when its document reads only
  ///   (``graphQLDocumentReadsOnly(argumentsJSON:)``).
  ///
  /// - Parameter call: The call, as the check of Multitool gives it.
  /// - Returns: The work.
  static func work(of call: InnerCall) -> RuleWork {
    switch call.path {
    case shellRunPath:
      .shell(command: text(at: commandKey, in: call.argumentsJSON) ?? call.argumentsJSON)
    case runCodePath:
      snippet(code: code(inArguments: call.argumentsJSON))
    case ToolCatalog.graphQLToolName:
      graphQLCall(tool: tool(ofPath: call.path), argumentsJSON: call.argumentsJSON)
    default:
      .toolCall(
        tool: tool(ofPath: call.path), op: call.operation?.opString ?? call.op,
        argumentsJSON: call.argumentsJSON, isReadOnly: call.isReadOnly,
        facts: call.isUnresolved ? RuleWork.unknownFacts : facts(of: call.facts))
    }
  }

  /// The inner call check of Multitool over the gate of a session: each
  /// call inside a snippet goes through the gate before it runs.
  ///
  /// The check of a call does not know the verdict of its snippet: the
  /// call runs from a callback of the interpreter, outside the task of
  /// the tool call. So each call goes through all the steps of the gate,
  /// also a rule that the check of the snippet judged.
  ///
  /// - Parameters:
  ///   - gate: The rule gate of the session.
  ///   - lookup: The lookup of the operations of the session.
  /// - Returns: The check. A denial has the code `RULE_DENIED` and the
  ///   message of the denial, which names each rule.
  static func innerCallCheck(gate: RuleGate, lookup: OperationLookup) -> InnerCallCheck {
    { call in
      guard let denial = await check(work(of: call), with: gate, lookup: lookup).denial else {
        return .allow
      }
      return .deny(code: RuleDeniedError.errorCode, message: denial.message)
    }
  }

  // MARK: - A tool call of the model

  /// The work of one tool call of the model.
  ///
  /// - `runCode` is a snippet (``snippet(code:)``).
  /// - `searchTools` only reads the catalog.
  /// - `graphql` reads only when its document reads only
  ///   (``graphQLDocumentReadsOnly(argumentsJSON:)``).
  /// - Each other call has the raw `op` text of the call. The gate resolves
  ///   it with the lookup of the session (``check(_:with:lookup:)``). The
  ///   facts, the read-only mark and the app parameters come from the
  ///   declared operation that the call resolves to
  ///   (``declaredOperation(of:arguments:in:)``). A call that does not
  ///   resolve, for example a call of a tool with no `op`, changes something
  ///   and has each fact (`RuleWork.unknownFacts`, `read` too): each
  ///   `actions` hint of a rule then keeps the rule, and the judge decides
  ///   (fail closed, the decision of the user of 2026-12-07). The gate does
  ///   not refuse the call when no rule applies.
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
    switch tools.first(where: { $0.name == name }) {
    case is MultiTool:
      return snippet(code: code(inArguments: argumentsJSON))
    case is SearchToolsTool:
      return .toolCall(tool: name, op: nil, argumentsJSON: argumentsJSON, isReadOnly: true)
    case is UnifiedGraphQLTool:
      return graphQLCall(tool: name, argumentsJSON: argumentsJSON)
    default:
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
  }

  // MARK: - A GraphQL document

  /// The work of a call of `graphql`: a tool call with no operation, which
  /// reads only when its document reads only. The rule gate checks each
  /// field of a mutation on its own, with the field checks of the registry.
  ///
  /// - Parameters:
  ///   - tool: The name of the tool.
  ///   - argumentsJSON: The arguments of the call.
  /// - Returns: The work.
  private static func graphQLCall(tool: String, argumentsJSON: String) -> RuleWork {
    .toolCall(
      tool: tool, op: nil, argumentsJSON: argumentsJSON,
      isReadOnly: graphQLDocumentReadsOnly(argumentsJSON: argumentsJSON))
  }

  /// `true` when the GraphQL document of a call reads only: it parses, it has
  /// at least one operation, and each operation is a query or a
  /// subscription. A mutation, a document that does not parse, or arguments
  /// with no document give `false`, so the gate reads the call as one that
  /// changes something (fail closed). A document with a query and a mutation
  /// gives `false`, because the operation name can choose the mutation.
  ///
  /// - Parameter argumentsJSON: The arguments of the call, with the document
  ///   at `query`.
  /// - Returns: `true` for a document that reads only.
  static func graphQLDocumentReadsOnly(argumentsJSON: String) -> Bool {
    guard let query = text(at: queryKey, in: argumentsJSON),
      let document = try? parse(source: query)
    else {
      return false
    }
    let operations = document.definitions.compactMap { $0 as? GraphQL.OperationDefinition }
    return !operations.isEmpty && operations.allSatisfy { $0.operation != .mutation }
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
  private static func resolvingTool(of tool: any FoundationModels.Tool)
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
  /// Rules resolves the `op` of a call and the words of a `commands` hint
  /// with the lookup, so a short form, a verb synonym or an alias of an
  /// operation cannot miss the hint of a rule (card ^z8700f2).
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

  // MARK: - A snippet

  /// The work of a snippet: its code, with no call.
  ///
  /// The hard check reads the code. The host gives Rules no call of the
  /// code, so the snippet has no fact and goes to no judge: each call
  /// inside the snippet goes through the inner call check with the values
  /// that it runs with (``innerCallCheck(gate:)``). A call that the host
  /// read from the code would make each built-in rule with a hint a
  /// candidate of each snippet, because Rules sees no hint value in a
  /// snippet, and thus one judge call for each snippet.
  ///
  /// - Parameter code: The code of the snippet.
  /// - Returns: The work.
  static func snippet(code: String) -> RuleWork {
    .snippet(code: code, calls: [])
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

  /// The tool of a path inside a snippet: its first part.
  ///
  /// - Parameter path: The path, for example `files.delete`.
  /// - Returns: The tool, for example `files`.
  private static func tool(ofPath path: String) -> String {
    path.split(separator: ".", maxSplits: 1).first.map(String.init) ?? path
  }

  /// The facts of Rules for the facts of Extras. The names are the same.
  ///
  /// - Parameter facts: The facts of an operation or of a call.
  /// - Returns: The facts.
  private static func facts(of facts: [OperationFact]) -> Set<ActionFact> {
    Set(facts.compactMap { ActionFact(rawValue: $0.rawValue) })
  }
}
