import FoundationModels
import FoundationModelsExtras
import FoundationModelsRouter

/// The compaction rule that keeps each loaded skill in the transcript.
///
/// A `use skill` call of the standalone `skills` tool returns the body of a
/// skill: the procedure that the model must follow for the rest of the
/// session. Router's compaction elides old tool outputs and drops old
/// transcript entries, so without this rule a fold removes the procedure,
/// and the model goes on with no procedure and no visible error. The Agent
/// Skills standard calls skill instructions "durable behavioral guidance"
/// and asks a host to exempt them from pruning.
///
/// The rule reads the call, not the output text: a loaded skill carries no
/// marker, and none is added. A call is protected when its tool is `skills`
/// and the `skills` tool of the session resolves it to the `use skill`
/// operation, with the one resolution that runs the call: the model form
/// (`use`), the long form (`use skill`), and each alias of the resolver of
/// the tool (card ^z8700f2), through the shared `OperationLookup` of Extras.
/// Every other output of the `skills` tool, such as a search result, is not
/// protected, and a session with no `skills` tool protects nothing.
///
/// The output of the `agents` tool is not protected either (task ^c4a6mwy).
/// A skill is a procedure that controls the rest of the session, thus a
/// fold must not remove it. The final message of an agent run is a result:
/// the model acts on it one time, in the answer after it arrives, and the
/// changes that the model makes are in the files after that answer. A
/// session that starts many runs would also fill its context with results
/// that a fold can never remove. Thus a compaction treats a `start agent`
/// output, and the injected result of a run, as each other tool result.
enum SkillOutputProtection {
  /// The name of the standalone skills tool.
  static let skillsToolName = "skills"

  /// The declared operation that loads a skill.
  static let useSkillOperation = "use skill"

  /// The rule Router applies to each tool output at a compaction, over the
  /// tools of one session.
  ///
  /// - Parameter tools: The tools of the session.
  /// - Returns: The rule: it protects each skill load of the `skills` tool of
  ///   `tools`.
  static func rule(among tools: [any FoundationModels.Tool]) -> ToolOutputProtection {
    let lookup = RuleGateWork.operationLookup(of: tools)
    return { call, _ in
      isSkillLoad(call, in: lookup)
    }
  }

  /// Whether `call` loads a skill.
  ///
  /// - Parameters:
  ///   - call: The tool call that made an output.
  ///   - lookup: The lookup of the operations of the tools of the session
  ///     (``RuleGateWork/operationLookup(of:)``).
  /// - Returns: `true` for a `skills` call that the `skills` tool of the
  ///   session resolves to ``useSkillOperation``.
  static func isSkillLoad(_ call: Transcript.ToolCall, in lookup: OperationLookup) -> Bool {
    call.toolName == skillsToolName
      && RuleGateWork.declaredOperation(
        of: call.toolName, arguments: call.arguments, in: lookup)?.opString == useSkillOperation
  }
}
