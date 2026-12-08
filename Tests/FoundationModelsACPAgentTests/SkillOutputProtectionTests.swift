import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills
import Operations
import Testing

@testable import FoundationModelsACPAgent

/// The compaction rule that keeps each loaded skill (task ^2zb9s07): the
/// rule selects only a call that the `skills` tool resolves to `use skill`
/// (card ^z8700f2), and a session that the agent vends keeps the body of that
/// call through a compaction that folds the other old tool outputs.
@Suite struct SkillOutputProtectionTests {
  /// The body the stub `skills` tool gives for every load. It is long
  /// enough that elision would change it, and unique enough to count.
  static let skillBody =
    "SKILL BODY: explore the code with tools.code_context before you change it."

  /// The text the stub `notes` tool gives, an ordinary tool output.
  static let notesText = "NOTES: an ordinary tool output that compaction may elide."

  /// The budget of the forced fold, in the tokens of the stub counter (one
  /// token per character).
  ///
  /// The target must leave room for a summary beside the protected skill
  /// bodies, or Router gives a shortfall and folds nothing; and it must be
  /// under the size of the six requests, or there is nothing to fold.
  /// Measured on 2026-09-23: a limit of 2,048 left -520 tokens for the
  /// summary and 4,096 left -315, both shortfalls; 8,192 folds.
  static let foldBudget = TokenBudget(limit: 8192, trigger: 0.1, target: 0.1)

  /// The arguments of the stub `skills` tool: the fused `op` and the id.
  @Generable
  struct SkillsArguments {
    /// The operation, such as `use skill`.
    var op: String

    /// The skill id.
    var id: String
  }

  /// A stub of the standalone `skills` tool that gives ``skillBody``. It
  /// decorates a real operation tool that has the one operation
  /// `use skill`, so the shared lookup resolves each call with it, as it
  /// resolves the calls of the `skills` tool.
  struct StubSkillsTool: Tool, ToolDecorator {
    let name = SkillOutputProtection.skillsToolName
    let description = "Load a skill."

    /// The operation tool that resolves each call.
    let wrapped: OperationTool<StubSkillsContext>

    /// Makes the stub.
    ///
    /// - Throws: The error of the schema of the operation tool.
    init() throws {
      wrapped = try OperationTool(
        name: SkillOutputProtection.skillsToolName, description: "Load a skill.",
        context: StubSkillsContext(), operations: [AnyOperation(UseStubSkill.self)])
    }

    func call(arguments: SkillsArguments) async throws -> String {
      skillBody
    }

  }

  /// The arguments of the stub `notes` tool.
  @Generable
  struct NotesArguments {
    /// A topic, which the tool ignores.
    var topic: String
  }

  /// A stub tool whose output is not protected.
  struct StubNotesTool: Tool {
    let name = "notes"
    let description = "Give notes."

    func call(arguments: NotesArguments) async throws -> String {
      notesText
    }
  }

  /// Makes a tool call with the given tool name and arguments JSON.
  private static func call(_ toolName: String, _ argumentsJSON: String) throws
    -> Transcript.ToolCall
  {
    Transcript.ToolCall(
      id: UUID().uuidString, toolName: toolName,
      arguments: try GeneratedContent(json: argumentsJSON))
  }

  /// The text of a tool output: a text segment as it is, and a
  /// structured segment as the string it holds. An attachment segment
  /// has no text, so it adds nothing.
  private static func text(of output: Transcript.ToolOutput) -> String {
    output.segments.compactMap { segment -> String? in
      switch segment {
      case .text(let text): text.content
      case .structure(let structure): try? structure.content.value(String.self)
      case .attachment: nil
      @unknown default: nil
      }
    }.joined()
  }

  /// The result of a completed compaction.
  ///
  /// - Parameter event: The terminal event of the compaction.
  /// - Returns: The result, or `nil` when the event is not a compaction.
  private static func compactionResult(of event: SessionEvent) -> CompactionResult? {
    if case .compaction(let result) = event {
      return result
    }
    return nil
  }

  /// The lookup of the tools of a session, whose `skills` tool the rule
  /// reads. The surface is shut down before the return; the resolution needs
  /// no live part.
  ///
  /// - Returns: The lookup.
  /// - Throws: Whatever the context or the surface throws, or an
  ///   expectation failure for no `skills` tool.
  private static func sessionLookup() async throws -> OperationLookup {
    var configuration = AgentConfiguration.withoutMarketplaces
    configuration.tools.shell = .disabled
    configuration.tools.codeContext = .disabled
    let context = try await CatalogRegistryFixture.makeContext(
      workingDirectory: makeResolvedDirectory(label: "SkillOutputProtectionTests-skills"),
      configuration: configuration)
    let surface = try await ToolCatalog.sessionSurface(context: context)
    await surface.shutdown()
    try #require(surface.tools.contains { $0 is SkillsCatalogTool })
    return RuleGateWork.operationLookup(of: surface.tools)
  }

  // MARK: The rule

  /// Each form of the skill load that the `skills` tool resolves to
  /// `use skill` is protected: the model form, the long form, a case and a
  /// style of the long form, the family forms `run skill` and `start skill`,
  /// and each verb alias of the tool.
  @Test(arguments: [
    "use", "use skill", "Use Skill", "use_skill", "run skill", "start skill", "call skill",
    "invoke skill",
  ])
  func aSkillLoadIsProtected(operation: String) async throws {
    let call = try Self.call("skills", #"{"op": "\#(operation)", "id": "explore"}"#)
    let lookup = try await Self.sessionLookup()

    #expect(SkillOutputProtection.isSkillLoad(call, in: lookup))
  }

  /// One word `run` is the declared verb of `run script`, so the tool runs a
  /// script and loads no skill: the output is not protected.
  @Test func oneWordRunIsRunScriptAndNotASkillLoad() async throws {
    let call = try Self.call("skills", #"{"op": "run", "id": "explore"}"#)
    let lookup = try await Self.sessionLookup()

    #expect(RuleGateWork.declaredOperation(
      of: call.toolName, arguments: call.arguments, in: lookup)?.opString == "run script")
    #expect(!SkillOutputProtection.isSkillLoad(call, in: lookup))
  }

  /// One word `start` names `use skill` and `run script` both, so the tool
  /// resolves it to no operation and refuses it: it loads nothing, and the
  /// output is not protected.
  @Test func oneWordStartResolvesToNoOperation() async throws {
    let call = try Self.call("skills", #"{"op": "start", "id": "explore"}"#)
    let lookup = try await Self.sessionLookup()

    #expect(RuleGateWork.declaredOperation(
      of: call.toolName, arguments: call.arguments, in: lookup) == nil)
    #expect(!SkillOutputProtection.isSkillLoad(call, in: lookup))
  }

  @Test(arguments: [
    #"{"op": "search skill", "query": "explore"}"#,
    #"{"op": "list skill"}"#,
    #"{"op": "read resource", "id": "explore", "path": "a.md"}"#,
    #"{"op": "use skill extra", "id": "explore"}"#,
  ])
  func anotherSkillsCallIsNotProtected(argumentsJSON: String) async throws {
    let call = try Self.call("skills", argumentsJSON)
    let lookup = try await Self.sessionLookup()

    #expect(!SkillOutputProtection.isSkillLoad(call, in: lookup))
  }

  @Test func aCallOfAnotherToolIsNotProtected() async throws {
    let call = try Self.call("runCode", #"{"op": "use skill", "id": "explore"}"#)
    let lookup = try await Self.sessionLookup()

    #expect(!SkillOutputProtection.isSkillLoad(call, in: lookup))
  }

  /// A session with no `skills` tool protects nothing: the rule does not
  /// read the words of the call by itself.
  @Test func aSkillLoadWithNoSkillsToolIsNotProtected() throws {
    let call = try Self.call("skills", #"{"op": "use skill", "id": "explore"}"#)

    #expect(!SkillOutputProtection.isSkillLoad(call, in: OperationLookup(tools: [])))
  }

  // MARK: The session the agent vends

  /// Six requests each load a skill and read notes. The compaction removes or
  /// elides the old notes outputs, and it keeps every skill body word for
  /// word.
  /// The session comes from `makeBudgetedSession`, the one door that
  /// `session/new` and the model-slot switch use, so the test proves the
  /// wiring of the agent and not only the rule.
  @Test func aCompactionKeepsEveryLoadedSkillAndFoldsTheOtherOutputs() async throws {
    let directory = TestRunFolder.temporary
      .appendingPathComponent("SkillOutputProtectionTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let loader = makeScriptedModelLoader(script: [
      .toolCall(name: "skills", argumentsJSON: #"{"op": "use skill", "id": "explore"}"#),
      .toolCall(name: "notes", argumentsJSON: #"{"topic": "admin"}"#),
      .textDelta("done"),
      .endPass,
    ])
    let profile = try await makeStubProfile(
      cacheDirectory: directory.appendingPathComponent("cache", isDirectory: true), loader: loader)
    let session = profile.standard.makeBudgetedSession(
      instructions: "Follow the skill.",
      workingDirectory: directory,
      recordingRoot: directory.appendingPathComponent("recordings", isDirectory: true),
      tools: [try StubSkillsTool(), StubNotesTool()],
      compaction: CompactionConfiguration(),
      repetition: RepetitionConfiguration(),
      inlineSettleGrace: CatalogContext.defaultInlineSettleGrace,
      transcriptReader: nil)
    let requestCount = 6
    for request in 0..<requestCount {
      _ = try await session.respond(to: "request \(request)")
    }

    let terminal = try await session.awaitTerminal(of: session.compact(budget: Self.foldBudget))
    let result = try #require(
      Self.compactionResult(of: terminal), "expected a completed compaction, got \(terminal)")
    // The fold must really fold: a shortfall leaves every output as it
    // was, and the assertions below would then prove nothing.
    #expect(result.shortfall == nil, "shortfall: \(String(describing: result.shortfall))")
    #expect(result.protectedTokens > 0)

    let outputs = await session.transcript.compactMap { entry -> Transcript.ToolOutput? in
      if case .toolOutput(let output) = entry {
        return output
      }
      return nil
    }
    let skillOutputs = outputs.filter { $0.toolName == SkillOutputProtection.skillsToolName }
      .map(Self.text(of:))
    let notesOutputs = outputs.filter { $0.toolName != SkillOutputProtection.skillsToolName }
      .map(Self.text(of:))
    #expect(skillOutputs.count == requestCount)
    #expect(skillOutputs.allSatisfy { $0 == Self.skillBody })
    // The fold removed or elided each old notes output: none keeps its
    // text. Only the protected skill bodies stay.
    #expect(notesOutputs.filter { $0 == Self.notesText }.isEmpty)
  }
}

/// The context of the operation tool of ``SkillOutputProtectionTests/StubSkillsTool``.
struct StubSkillsContext: Sendable {}

/// The one operation of the stub `skills` tool: it loads a skill.
@Generable
@Operation(verb: "use", noun: "skill", description: "Load a skill.")
struct UseStubSkill {
  @Guide(description: "The id of the skill.")
  var id: String
}

extension UseStubSkill {
  /// Gives the body of the stub skill.
  func execute(in _: StubSkillsContext) async throws -> String {
    SkillOutputProtectionTests.skillBody
  }
}
