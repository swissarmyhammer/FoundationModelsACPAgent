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
/// A `runCode` snippet can load a skill too: `use skill` is a verb of the
/// snippet (`tools.skills.use(...)`) by the one-mount rule of the tools (card
/// ^1vfq9n6). The rule reads the code of the snippet in the call, and
/// protects the output when the code calls a member of `tools.skills` that the
/// `skills` tool resolves to `use skill`: the verb `use`, each alias, and the
/// camel-case form of the long form (`useSkill`). The rule reads only the
/// call, as for a direct call, so it keeps no state and it holds after a
/// restore. A known gap: the rule does not see an indirect binding, for
/// example `const f = tools.skills.use; f(...)` or `tools["skills"]`. Then
/// the output is not protected. A match in the code of a call that did not
/// run (for example in a branch that did not run) only protects a little more
/// text.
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
  ///   session resolves to ``useSkillOperation``, and for a `runCode` call
  ///   whose code calls such a member of `tools.skills`.
  static func isSkillLoad(_ call: Transcript.ToolCall, in lookup: OperationLookup) -> Bool {
    switch call.toolName {
    case skillsToolName:
      RuleGateWork.declaredOperation(
        of: call.toolName, arguments: call.arguments, in: lookup)?.opString == useSkillOperation
    case NoOpToolCall.runCodeToolName:
      snippetLoadsASkill(RuleGateWork.code(inArguments: call.arguments.jsonString), in: lookup)
    default:
      false
    }
  }

  /// A member of `tools.skills` in the code of a snippet: `tools`, a dot, `skills`, a dot and
  /// the name of the member, with optional white space around each dot.
  /// The property makes a new value at each read: a `Regex` is not `Sendable`, so a stored static
  /// value is not safe.
  private static var skillsMember: Regex<(Substring, Substring)> {
    #/\btools\s*\.\s*skills\s*\.\s*([A-Za-z_$][A-Za-z0-9_$]*)/#
  }

  /// Whether the code of a snippet calls a member of `tools.skills` that the `skills` tool
  /// resolves to ``useSkillOperation``.
  ///
  /// - Parameters:
  ///   - code: The code of the snippet.
  ///   - lookup: The lookup of the operations of the tools of the session.
  /// - Returns: `true` when one member resolves to `use skill`.
  private static func snippetLoadsASkill(_ code: String, in lookup: OperationLookup) -> Bool {
    code.matches(of: skillsMember).contains { match in
      lookup.operation(tool: skillsToolName, op: words(ofMember: String(match.output.1)))
        .descriptor?.opString == useSkillOperation
    }
  }

  /// The words of the op of a member name: each upper-case letter of a camel-case name starts
  /// a new word, for example `useSkill` gives `use skill` and `use` gives `use`.
  ///
  /// - Parameter member: The name of the member.
  /// - Returns: The words, in lower case, with one space between two words.
  private static func words(ofMember member: String) -> String {
    member.reduce(into: "") { words, character in
      if character.isUppercase, !words.isEmpty {
        words.append(" ")
      }
      words.append(contentsOf: character.lowercased())
    }
  }
}
