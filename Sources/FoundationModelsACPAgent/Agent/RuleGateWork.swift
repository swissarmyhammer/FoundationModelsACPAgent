import Foundation
import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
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
  /// (`tools.shell.execute`). Rules gets the command of such a call as a
  /// shell command, so the `commands` hint and the hard check read it.
  static let shellExecutePath = "shell.execute"

  /// The path of the nested `runCode` inside a snippet, and the name of the
  /// top-level `runCode` tool, as Multitool names them.
  static let runCodePath = "runCode"

  /// The key of the command in the arguments of a shell call.
  private static let commandKey = "command"

  /// The key of the code in the arguments of a `runCode` call.
  private static let codeKey = "code"

  /// The key of the operation in the arguments of an operation tool.
  private static let opKey = "op"

  // MARK: - A call inside a snippet

  /// The work of one call inside a running snippet.
  ///
  /// - A shell command is ``RuleWork/shell(command:)`` with the command
  ///   that the call runs. When the command is not text, the whole
  ///   arguments are the command: no step can read them, so no hint drops
  ///   the rule.
  /// - The nested `runCode` is a snippet (``snippet(code:)``).
  /// - Each other call is a tool call with the arguments that it runs with
  ///   and the facts that Multitool gives. Its tool is the first part of
  ///   its path.
  ///
  /// - Parameter call: The call, as the check of Multitool gives it.
  /// - Returns: The work.
  static func work(of call: InnerCall) -> RuleWork {
    switch call.path {
    case shellExecutePath:
      .shell(command: text(at: commandKey, in: call.argumentsJSON) ?? call.argumentsJSON)
    case runCodePath:
      snippet(code: code(inArguments: call.argumentsJSON))
    default:
      .toolCall(
        tool: tool(ofPath: call.path), op: call.op, argumentsJSON: call.argumentsJSON,
        isReadOnly: call.isReadOnly, facts: facts(of: call.facts))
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
  /// - Parameter gate: The rule gate of the session.
  /// - Returns: The check. A denial has the code `RULE_DENIED` and the
  ///   message of the denial, which names each rule.
  static func innerCallCheck(gate: RuleGate) -> InnerCallCheck {
    { call in
      guard let denial = await gate.check(work(of: call)).denial else {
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
  /// - An operation tool gives the operation that its call resolves to:
  ///   its op, its facts, its read-only mark and its app parameters. A
  ///   tool that cannot resolve the op gives the `op` text of the call, and
  ///   the call counts as one that changes something.
  /// - Each other tool is a call that changes something.
  ///
  /// - Parameters:
  ///   - name: The name of the tool.
  ///   - argumentsJSON: The arguments of the call, as JSON text.
  ///   - tools: The top-level tools of the session.
  /// - Returns: The work.
  static func work(
    ofToolCall name: String, argumentsJSON: String, among tools: [any FoundationModels.Tool]
  ) -> RuleWork {
    let tool = tools.first { $0.name == name }
    switch tool {
    case is MultiTool:
      return snippet(code: code(inArguments: argumentsJSON))
    case is SearchToolsTool:
      return .toolCall(tool: name, op: nil, argumentsJSON: argumentsJSON, isReadOnly: true)
    default:
      let descriptor = tool.flatMap { descriptor(of: $0, argumentsJSON: argumentsJSON) }
      return .toolCall(
        tool: name, op: descriptor?.opString ?? text(at: opKey, in: argumentsJSON),
        argumentsJSON: argumentsJSON, isReadOnly: descriptor?.isReadOnly ?? false,
        facts: facts(of: descriptor?.facts ?? []), appParameters: descriptor?.appParameters)
    }
  }

  /// The descriptor of the operation that a call of `tool` runs.
  ///
  /// - Parameters:
  ///   - tool: The tool.
  ///   - argumentsJSON: The arguments of the call.
  /// - Returns: The descriptor that the resolver of the tool gives; for an
  ///   `OperationDescribing` tool with no resolver, the descriptor whose op
  ///   is the `op` text of the call; else `nil`.
  private static func descriptor(of tool: any FoundationModels.Tool, argumentsJSON: String)
    -> OperationDescriptor?
  {
    guard let arguments = try? GeneratedContent(json: argumentsJSON) else {
      return nil
    }
    if let resolving = tool as? any RuleGateOperationResolving {
      return resolving.ruleGateDescriptor(for: arguments)
    }
    guard let describing = tool as? any OperationDescribing,
      let op = text(at: opKey, in: argumentsJSON)
    else {
      return nil
    }
    return describing.operationDescriptors.first { $0.opString == op }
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
  private static func code(inArguments argumentsJSON: String) -> String {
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

/// A tool that tells the operation that a payload runs, as its own call
/// resolves the payload: with the aliases of the verbs and the nouns.
///
/// Extras gives the resolution only on the generic `OperationTool`, so the
/// agent opens it here for the rule gate.
protocol RuleGateOperationResolving {
  /// The descriptor of the operation that `arguments` runs.
  ///
  /// - Parameter arguments: The payload of the call.
  /// - Returns: The descriptor, or `nil` when the payload names no
  ///   operation of the tool.
  func ruleGateDescriptor(for arguments: GeneratedContent) -> OperationDescriptor?
}

extension OperationTool: RuleGateOperationResolving {
  /// The descriptor of the operation that `operation(for:)` finds.
  ///
  /// - Parameter arguments: The payload of the call.
  /// - Returns: The descriptor, or `nil` for an unknown operation.
  func ruleGateDescriptor(for arguments: GeneratedContent) -> OperationDescriptor? {
    guard let operation = try? operation(for: arguments) else {
      return nil
    }
    return operationDescriptors.first { $0.opString == operation.opString }
  }
}

extension RulesTool: RuleGateOperationResolving {
  /// The descriptor of the operation of the tool, for example `edit rule`
  /// for the alias `change rule`: Rules then gives a change of a rule only
  /// the hard check.
  ///
  /// - Parameter arguments: The payload of the call.
  /// - Returns: The descriptor, or `nil` for an unknown operation.
  func ruleGateDescriptor(for arguments: GeneratedContent) -> OperationDescriptor? {
    operationTool.ruleGateDescriptor(for: arguments)
  }
}
