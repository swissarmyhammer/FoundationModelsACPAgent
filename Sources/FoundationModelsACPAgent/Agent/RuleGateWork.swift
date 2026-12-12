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

  /// The operation of the top-level `shell` tool of Multitool (`ShellTool`)
  /// that runs a command, as the tool declares it.
  private static let runShellOperation = "run shell"

  /// The key of the command in the arguments of a shell call.
  private static let commandKey = "command"

  /// The key of the directory of a run in the arguments of a shell call.
  private static let workingDirectoryKey = "workingDirectory"

  /// The key that a caller can put a whole payload into
  /// (`{"arguments": {…}}`), as `ParameterReader.payload(of:)` of Extras
  /// opens it. Compared in the normalized form of a key.
  private static let argumentsWrapperKey = "arguments"

  /// The separator of the parts of a path.
  private static let pathSeparator = "/"

  /// The start of a relative path that names the current folder.
  private static let currentFolderPrefix = "./"

  /// The key of the code in the arguments of a `runCode` call.
  private static let codeKey = "code"

  /// The key of the operation in the arguments of an operation tool.
  private static let opKey = "op"

  /// The key of the document in the arguments of a call of `graphql`.
  private static let queryKey = "query"

  /// The name of the `sessions` tool of Multitool.
  private static let sessionsToolName = "sessions"

  /// The key that Multitool gives a check for a session that a call names by
  /// a short id or a slug (`InnerCall.argumentsJSON`). The check then gets
  /// no session id.
  private static let sessionReferenceKey = "sessionReference"

  /// The key of the text that tells the judge about such a session.
  private static let unprovedSessionKey = "sessionNotProved"

  /// The text that tells the judge about such a session.
  private static let unprovedSessionText =
    "The call names a session by a short id or a name, so its session id is not known. "
    + "It can be any session: each rule about one session applies to this call."

  // MARK: - A shell command

  /// What one shell command can run with: each value that the arguments of
  /// its call give.
  ///
  /// The gate does not choose one value as the tool does. The tool has its
  /// own rules for two spellings of one parameter, for a null beside an
  /// alias and for an `arguments` wrapper, and a gate that copies them can
  /// differ from the tool. Thus the gate takes each value (fail closed).
  struct ShellRun: Equatable, Sendable {
    /// The arguments of the call, as JSON text.
    let argumentsJSON: String

    /// Each text that a spelling of the command gives.
    let commands: [String]

    /// `true` when a spelling of the command gives a value that is not
    /// text and not null.
    let hasCommandThatIsNotText: Bool

    /// Each text that a spelling of the working directory gives.
    let workingDirectories: [String]

    /// The rule work of the run: its first command, or the whole arguments
    /// when no command is text.
    var work: RuleWork {
      .shell(command: commands.first ?? argumentsJSON)
    }

    /// The text of the action for the judge: the arguments as the call gave
    /// them, with sorted keys, so that the order of the keys does not change
    /// the fingerprint.
    var actionText: String {
      guard let value = RuleGateWork.jsonValue(of: argumentsJSON),
        let data = try? JSONSerialization.data(
          withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
      else {
        return argumentsJSON
      }
      return String(decoding: data, as: UTF8.self)
    }
  }

  // MARK: - A call inside a snippet

  /// The work of one call inside a running snippet.
  ///
  /// - A shell command is ``RuleWork/shell(command:)``. When the command is
  ///   not text, the whole arguments are the command. The check gives each
  ///   shell command each fact, and each value that it can run with
  ///   (``shellRun(of:runShell:)``, ``check(_:run:with:lookup:)``).
  /// - The nested `runCode` is a snippet (``snippet(code:)``).
  /// - Each other call is a tool call with the declared name of the
  ///   operation that Multitool resolved (`InnerCall.operation`, for example
  ///   `edit file` for `tools.files.edit`), else the raw `op` of the binding,
  ///   the arguments that it runs with and the facts that Multitool gives. A
  ///   call that Multitool cannot resolve (`InnerCall.isUnresolved`) has each
  ///   fact of Rules (`RuleWork.unknownFacts`), also `first-read`, which no
  ///   fact of Multitool names (fail closed).
  ///   Its tool is the first part of its path. The gate resolves the `op`
  ///   with the lookup of the session (``check(_:run:with:lookup:)``), so a
  ///   short form or a synonym in it cannot miss the `commands` hint of a
  ///   rule (card ^z8700f2).
  /// - A `tools.graphql` call has the facts of its document
  ///   (``graphQLCall(tool:argumentsJSON:declaredFacts:)``), with the facts
  ///   that Multitool gives for a document that reads only.
  /// - A sandbox global of the snippet (`status`, `cancel`, `notify`,
  ///   `progress`, `fullText`) is such a tool call: its path is its name,
  ///   and it has the facts that Multitool gives.
  ///
  /// The arguments of the call have no secret value: Multitool removes each
  /// one before the check (`SecretArgumentPaths`, card ^ydpf5mm), and keeps
  /// each text of a built-in verb, so that a rule reads the whole command.
  /// The work does not redact them again.
  ///
  /// - Parameter call: The call, as the check of Multitool gives it.
  /// - Returns: The work.
  static func work(of call: InnerCall) -> RuleWork {
    switch call.path {
    case shellRunPath:
      shellRun(argumentsJSON: call.argumentsJSON, declaration: nil).work
    case runCodePath:
      snippet(code: code(inArguments: call.argumentsJSON))
    case ToolCatalog.graphQLToolName:
      graphQLCall(
        tool: tool(ofPath: call.path), argumentsJSON: call.argumentsJSON,
        declaredFacts: facts(of: call.facts))
    default:
      .toolCall(
        tool: tool(ofPath: call.path), op: call.operation?.opString ?? call.op,
        argumentsJSON: sessionArguments(of: call), isReadOnly: call.isReadOnly,
        facts: call.isUnresolved ? RuleWork.unknownFacts : facts(of: call.facts))
    }
  }

  /// The arguments of a call inside a snippet, or of a read of content of a
  /// direct call, as the judge gets them (card ^76zvw0j).
  ///
  /// A call of `sessions` that names a session by a short id or a slug has
  /// no session id. No step can prove that such a call is about another
  /// session than the session of a rule, so the arguments also say that the
  /// session can be any session (fail closed). Rules has no hint on a
  /// session: only the judge reads the session of a rule.
  ///
  /// Arguments that cannot be read prove no session too, so the judge gets
  /// the same text after them.
  ///
  /// - Parameter call: The call, as the check of Multitool gives it.
  /// - Returns: The arguments.
  private static func sessionArguments(of call: InnerCall) -> String {
    guard tool(ofPath: call.path) == sessionsToolName else {
      return call.argumentsJSON
    }
    guard var arguments = jsonValue(of: call.argumentsJSON) as? [String: Any] else {
      return "\(call.argumentsJSON) \(unprovedSessionText)"
    }
    guard arguments[sessionReferenceKey] != nil else {
      return call.argumentsJSON
    }
    arguments[unprovedSessionKey] = unprovedSessionText
    guard
      let data = try? JSONSerialization.data(
        withJSONObject: arguments, options: [.sortedKeys, .withoutEscapingSlashes])
    else {
      return "\(call.argumentsJSON) \(unprovedSessionText)"
    }
    return String(decoding: data, as: UTF8.self)
  }

  /// The inner call check of Multitool over the gate of a session: each
  /// call inside a snippet goes through the gate before it runs. A call
  /// whose arguments ``ModelJSONText`` refuses does not reach the gate. A
  /// `tools.graphql` call whose document names two fields with one response
  /// key does not reach the gate and does not run (``OverlappingFields``).
  ///
  /// The check of a call does not know the verdict of its snippet: the
  /// call runs from a callback of the interpreter, outside the task of
  /// the tool call. So each call goes through all the steps of the gate,
  /// also a rule that the check of the snippet judged.
  ///
  /// - Parameters:
  ///   - gate: The rule gate of the session.
  ///   - lookup: The lookup of the operations of the session.
  ///   - runShell: The declaration of `run shell`
  ///     (``runShellDeclaration(of:)``), whose aliases the check of a shell
  ///     command reads, or `nil` when the session has no shell.
  /// - Returns: The check. A denial of a rule has the code `RULE_DENIED`
  ///   and the message of the denial, which names each rule. A call whose
  ///   arguments hold a mark that hides a text (`InnerCall.hidesText`) is
  ///   denied with ``UnreadableSecretCallError`` before each rule
  ///   (card ^s8gz3tc). A refusal of a document has the code of
  ///   ``OverlappingFields``.
  static func innerCallCheck(
    gate: RuleGate, lookup: OperationLookup, runShell: OperationDescriptor?
  ) -> InnerCallCheck {
    { call in
      if call.hidesText {
        let refusal = UnreadableSecretCallError()
        return .deny(code: refusal.code, message: refusal.fullText)
      }
      if let refusal = ModelJSONText.refusal(of: call.argumentsJSON) {
        return .deny(code: refusal.code, message: refusal.message)
      }
      if call.path == ToolCatalog.graphQLToolName,
        let refusal = OverlappingFields.refusal(inArguments: call.argumentsJSON)
      {
        return .deny(code: refusal.code, message: refusal.message)
      }
      let run = shellRun(of: call, runShell: runShell)
      let verdict = await check(run?.work ?? work(of: call), run: run, with: gate, lookup: lookup)
      guard let denial = verdict.denial else {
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
  /// - `graphql` has the facts of its document
  ///   (``graphQLCall(tool:argumentsJSON:declaredFacts:)``).
  /// - A call of the `shell` tool that runs a command, or that names no
  ///   operation, is a shell command, as a command inside a snippet is, so
  ///   the `commands` hint and the hard check read its words
  ///   (``shellRun(ofToolCall:argumentsJSON:among:lookup:)``).
  /// - Each other call has the raw `op` text of the call. The gate resolves
  ///   it with the lookup of the session (``check(_:run:with:lookup:)``). The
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
      if let run = shellRun(
        ofToolCall: name, argumentsJSON: argumentsJSON, among: tools, lookup: lookup)
      {
        return run.work
      }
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

  // MARK: - What a shell command can run with

  /// The declaration of `run shell` of the `shell` tool: the one declaration
  /// of the parameters of a shell command and of their aliases.
  ///
  /// - Parameter tool: The `shell` tool.
  /// - Returns: The declaration, or `nil` when the tool declares no such
  ///   operation.
  static func runShellDeclaration(of tool: ShellTool) -> OperationDescriptor? {
    tool.operationDescriptors.first { $0.opString == runShellOperation }
  }

  /// What a call of `tools.shell.run` inside a snippet can run with.
  ///
  /// - Parameters:
  ///   - call: The call, as the check of Multitool gives it.
  ///   - runShell: The declaration of `run shell`, or `nil`.
  /// - Returns: The run, or `nil` for a call that runs no shell command.
  static func shellRun(of call: InnerCall, runShell: OperationDescriptor?) -> ShellRun? {
    guard call.path == shellRunPath else {
      return nil
    }
    return shellRun(argumentsJSON: call.argumentsJSON, declaration: runShell)
  }

  /// What a tool call of the model can run with, when it is a call of the
  /// top-level `shell` tool that runs a command, or that names no operation:
  /// the gate cannot know that such a call runs nothing.
  ///
  /// - Parameters:
  ///   - name: The name of the tool.
  ///   - argumentsJSON: The arguments of the call.
  ///   - tools: The top-level tools of the session.
  ///   - lookup: The lookup of the operations of `tools`.
  /// - Returns: The run, or `nil` for a call that runs no shell command.
  static func shellRun(
    ofToolCall name: String, argumentsJSON: String, among tools: [any FoundationModels.Tool],
    lookup: OperationLookup
  ) -> ShellRun? {
    guard let tool = tools.first(where: { $0.name == name }) as? ShellTool else {
      return nil
    }
    let called = (try? GeneratedContent(json: argumentsJSON)).flatMap {
      declaredOperation(of: name, arguments: $0, in: lookup)
    }
    guard called == nil || called?.opString == runShellOperation else {
      return nil
    }
    return shellRun(argumentsJSON: argumentsJSON, declaration: runShellDeclaration(of: tool))
  }

  /// Reads each value that the arguments give for the command and for the
  /// working directory: under the name and each alias, in each letter case,
  /// at the top level and in an `arguments` wrapper.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments of the call.
  ///   - declaration: The declaration of `run shell`, or `nil` for the
  ///     names of the parameters with no alias.
  /// - Returns: The run.
  private static func shellRun(argumentsJSON: String, declaration: OperationDescriptor?)
    -> ShellRun
  {
    let payloads = (try? GeneratedContent(json: argumentsJSON)).map(payloads(in:)) ?? []
    let commands = values(of: commandKey, declaredBy: declaration, in: payloads)
    return ShellRun(
      argumentsJSON: argumentsJSON, commands: commands.compactMap(text(of:)),
      hasCommandThatIsNotText: commands.contains { text(of: $0) == nil && $0.kind != .null },
      workingDirectories: values(of: workingDirectoryKey, declaredBy: declaration, in: payloads)
        .compactMap(text(of:)))
  }

  /// The fields of a payload, and of each payload in an `arguments` wrapper
  /// in it. A payload is an object, or a JSON text of one.
  ///
  /// - Parameter content: The payload.
  /// - Returns: The fields of each payload, the outer one first.
  private static func payloads(in content: GeneratedContent) -> [[String: GeneratedContent]] {
    var object = content
    if let text = text(of: content), let parsed = try? GeneratedContent(json: text) {
      object = parsed
    }
    guard case .structure(let fields, _) = object.kind else {
      return []
    }
    let wrapped = fields.filter { OperationKeys.normalized($0.key) == argumentsWrapperKey }
    return [fields] + wrapped.values.flatMap(payloads(in:))
  }

  /// Each value of one parameter in the payloads, under its name and under
  /// each alias that the declaration gives.
  ///
  /// - Parameters:
  ///   - parameter: The name of the parameter.
  ///   - declaration: The declaration of the operation, or `nil`.
  ///   - payloads: The fields of each payload.
  /// - Returns: The values, in the order of the payloads; in one payload,
  ///   the value under the name first.
  private static func values(
    of parameter: String, declaredBy declaration: OperationDescriptor?,
    in payloads: [[String: GeneratedContent]]
  ) -> [GeneratedContent] {
    let aliases = declaration?.parameters.first { $0.name == parameter }?.aliases ?? []
    let spellings = Set(([parameter] + aliases).map(OperationKeys.normalized))
    return payloads.flatMap { fields in
      fields.keys
        .filter { spellings.contains(OperationKeys.normalized($0)) }
        .sorted { ($0 == parameter ? 0 : 1, $0) < ($1 == parameter ? 0 : 1, $1) }
        .compactMap { fields[$0] }
    }
  }

  /// The text of a value.
  ///
  /// - Parameter value: The value.
  /// - Returns: The text, or `nil` for a value that is not text.
  private static func text(of value: GeneratedContent) -> String? {
    if case .string(let text) = value.kind {
      return text
    }
    return nil
  }

  /// Each folder that the working directory `value` of a shell call can
  /// mean, as the shell runner of Multitool reads it
  /// (`ShellRunner.effectiveWorkingDirectory` and `namesRootItself`):
  ///
  /// - A value that starts with `/` is that path.
  /// - Each other value is a path inside the session folder. The runner
  ///   expands no `~`.
  /// - A value that is the name of the session folder, with no leading `./`
  ///   and no trailing `/`, means the session folder when it has no folder of
  ///   that name. The gate gives both, so that it does not read the disk
  ///   before the runner does.
  ///
  /// - Parameters:
  ///   - value: The working directory of the call.
  ///   - sessionFolder: The folder of the session, where the runner starts.
  /// - Returns: The folders.
  private static func folders(named value: String, in sessionFolder: URL) -> [URL] {
    guard !value.hasPrefix(pathSeparator) else {
      return [URL(filePath: value)]
    }
    let inside = URL(filePath: (sessionFolder.path as NSString).appendingPathComponent(value))
    var name = Substring(value)
    while name.hasPrefix(currentFolderPrefix) {
      name = name.dropFirst(currentFolderPrefix.count)
    }
    while name.hasSuffix(pathSeparator) {
      name = name.dropLast(pathSeparator.count)
    }
    return name == sessionFolder.lastPathComponent ? [inside, sessionFolder] : [inside]
  }

  // MARK: - A GraphQL document

  /// The work of a call of `graphql`: a tool call with no operation. The
  /// rule gate also checks each marked field on its own, with the facts of
  /// its mark, through the field checks of the registry. The facts of the
  /// call follow the kinds of the operations of its document:
  ///
  /// - Only queries: the call reads only. It has `read` and the declared
  ///   facts.
  /// - A mutation and no subscription: the call changes something. The field
  ///   checks give each `actions` hint the facts of each field, so the call
  ///   itself does not get each fact: else each rule with an `actions` hint
  ///   would be a candidate of a change of a rule, and could deny its own
  ///   removal.
  /// - A subscription, or no document that parses: each fact
  ///   (`RuleWork.unknownFacts`). A subscription is not a read, and no field
  ///   check of this call gives its facts (fail closed).
  ///
  /// - Parameters:
  ///   - tool: The name of the tool.
  ///   - argumentsJSON: The arguments of the call.
  ///   - declaredFacts: The facts that Multitool gives for a call inside a
  ///     snippet. None for a call of the model.
  /// - Returns: The work.
  private static func graphQLCall(
    tool: String, argumentsJSON: String, declaredFacts: Set<ActionFact> = []
  ) -> RuleWork {
    let kinds = graphQLOperationKinds(argumentsJSON: argumentsJSON)
    let readsOnly = !kinds.isEmpty && kinds.allSatisfy { $0 == .query }
    let facts: Set<ActionFact> =
      if readsOnly {
        declaredFacts.union([.read])
      } else if kinds.isEmpty || kinds.contains(.subscription) {
        RuleWork.unknownFacts
      } else {
        // No declared fact: Rules gives the call `change`.
        []
      }
    return .toolCall(
      tool: tool, op: nil, argumentsJSON: argumentsJSON, isReadOnly: readsOnly, facts: facts)
  }

  /// The kind of each operation of the GraphQL document of a call.
  ///
  /// - Parameter argumentsJSON: The arguments of the call, with the document
  ///   at `query`.
  /// - Returns: The kinds, or none when the arguments have no document or
  ///   the document does not parse.
  private static func graphQLOperationKinds(argumentsJSON: String) -> [GraphQL.OperationType] {
    guard let query = text(at: queryKey, in: argumentsJSON),
      let document = try? parse(source: query)
    else {
      return []
    }
    return document.definitions.compactMap { ($0 as? GraphQL.OperationDefinition)?.operation }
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
  /// a work. A tool call gets there with its files, each symbolic link of
  /// a path resolved (``RuleFileArguments``).
  ///
  /// Rules resolves the `op` of a call and the words of a `commands` hint
  /// with the lookup, so a short form, a verb synonym or an alias of an
  /// operation cannot miss the hint of a rule (card ^z8700f2).
  ///
  /// A shell command goes to the checker with the subject that the gate
  /// completes (``shellSubject(of:run:with:lookup:)``): `RuleWork.shell`
  /// holds only the command.
  ///
  /// - Parameters:
  ///   - work: The work.
  ///   - run: What a shell command runs with, or `nil` for other work.
  ///   - gate: The gate of the session.
  ///   - lookup: The lookup of the operations of the session.
  /// - Returns: The verdict.
  static func check(
    _ work: RuleWork, run: ShellRun? = nil, with gate: RuleGate, lookup: OperationLookup
  ) async -> RuleVerdict {
    guard case .shell = work else {
      return await gate.check(
        withFiles(work, in: gate.book.context.workingFolder), lookup: lookup)
    }
    return await gate.checker.check(
      shellSubject(of: work, run: run, with: gate, lookup: lookup), in: gate.book)
  }

  /// A tool call with the files of its arguments added to them
  /// (``RuleFileArguments``). A call of the files tool, and a call with each
  /// fact, which is not resolved, can name a file with each of the keys. A
  /// call whose files cannot be read has each fact (fail closed).
  ///
  /// - Parameters:
  ///   - work: The work.
  ///   - sessionFolder: The folder of the session.
  /// - Returns: The work that Rules reads. Other work than a tool call stays
  ///   as it is.
  private static func withFiles(_ work: RuleWork, in sessionFolder: URL) -> RuleWork {
    guard
      case .toolCall(let tool, let op, let argumentsJSON, let isReadOnly, let facts, let apps) =
        work
    else {
      return work
    }
    let reading = RuleFileArguments.reading(
      of: argumentsJSON,
      isFileTool: tool == RuleFileArguments.filesName,
      isUnresolved: facts == RuleWork.unknownFacts,
      in: sessionFolder)
    return .toolCall(
      tool: tool, op: op, argumentsJSON: reading.argumentsJSON, isReadOnly: isReadOnly,
      facts: reading.isUnreadable ? RuleWork.unknownFacts : facts, appParameters: apps)
  }

  /// The subject of a shell command: the subject that Rules makes from the
  /// work, which has each fact (`RuleWork.unknownFacts`), with these changes
  /// (card ^1rs9t06):
  ///
  /// - Each command that the call can run is a shell command of the action,
  ///   for the `commands` hint and the hard check: a match of one counts.
  /// - A call with no command text, or with a command that is not text,
  ///   leaves `commands` unseen: no `commands` hint takes a rule out.
  /// - The text of the action is the arguments as the call gave them
  ///   (``ShellRun/actionText``), because the directory and the variables
  ///   can change what a command does. The judge reads this text, and the
  ///   fingerprint of the check is made from it.
  /// - Each directory that the call can run in is a path of the action, as
  ///   the call names it and with each symbolic link resolved. The
  ///   `folders` hint stays unseen: a command reaches paths that its
  ///   directory does not name.
  ///
  /// - Parameters:
  ///   - work: The shell work.
  ///   - run: What the command can run with, or `nil` for the command alone.
  ///   - gate: The gate of the session.
  ///   - lookup: The lookup of the operations of the session.
  /// - Returns: The subject.
  private static func shellSubject(
    of work: RuleWork, run: ShellRun?, with gate: RuleGate, lookup: OperationLookup
  ) -> ActionSubject {
    var subject = work.subject(home: gate.checker.home, lookup: lookup)
    guard let run else {
      return subject
    }
    // What Rules cannot see of one command, it cannot see of the action.
    for command in run.commands {
      subject.unseen.formUnion(
        RuleWork.shell(command: command).subject(home: gate.checker.home).unseen)
    }
    if run.commands.isEmpty || run.hasCommandThatIsNotText {
      subject.unseen.insert(.commands)
    }
    subject.shellCommands = run.commands
    subject.code = run.actionText
    let directories = run.workingDirectories.flatMap {
      folders(named: $0, in: gate.book.context.workingFolder)
    }
    // A directory that cannot be resolved adds no path: `folders` is unseen
    // for each shell command, so the rule of a folder is already a candidate.
    subject.paths +=
      directories
      + directories.compactMap {
        RuleFileArguments.resolvedPath(of: $0.path).map { URL(filePath: $0) }
      }
    return subject
  }

  // MARK: - A snippet

  /// The work of a snippet: its code, with no call.
  ///
  /// The hard check reads the code. The host gives Rules no call of the
  /// code, so the snippet has no fact and goes to no judge: each call
  /// inside the snippet goes through the inner call check with the values
  /// that it runs with (``innerCallCheck(gate:lookup:runShell:)``). A call that the host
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
