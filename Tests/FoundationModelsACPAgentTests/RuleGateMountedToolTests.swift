import Foundation
import FoundationModels
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule gate checks a call of a tool of the one Multitool mount once (card ^3q2q8t8).
///
/// Multitool asks no `InnerCallCheck` for a direct call of a direct tool, because that would give
/// two events for one call. The gate of the agent checks each mounted tool call one time, at
/// `PreToolUse`, and finds the operation of the call with the lookup of the session. The tests
/// run a real session over the scripted model and read the check records of its gate.
@Suite(.closesHarnesses) struct RuleGateMountedToolTests {
  /// The prompt that makes the model call the `skills` tool directly.
  private static let directPrompt = "Load the skill with the skills tool."

  /// The prompt that makes the model call the `skills` tool in a snippet.
  private static let snippetPrompt = "Load the skill with a snippet."

  /// The operation of both calls.
  private static let operation = SkillOutputProtection.useSkillOperation

  /// The arguments of the direct call.
  private static let directArguments = #"{"op":"use skill","id":"no-such-skill"}"#

  /// The arguments of the snippet call: the verb `useSkill` of the noun `skills`.
  private static let snippetArguments =
    #"{"code":"await tools.skills.useSkill({ id: \"no-such-skill\" });"}"#

  /// A direct call of the mounted `skills` tool gets exactly one rule check, with the operation
  /// that the same call has in a snippet.
  @Test func aDirectCallOfAMountedToolGetsOneCheckWithTheOperationOfTheSnippetCall() async throws {
    let fixture = try await RuleGateFixture.make(
      script: Self.script(), label: "RuleGateMountedToolTests-once", judge: .never)
    let session = try #require(await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    let gate = try #require(session.surface.ruleGate)
    let toolNames = session.surface.tools.map(\.name)
    #expect(toolNames.contains(SkillOutputProtection.skillsToolName), "\(toolNames)")

    let direct = try await Self.records(of: gate, during: {
      _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.directPrompt)
    })
    let snippet = try await Self.records(of: gate, during: {
      _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.snippetPrompt)
    })
    await fixture.prompts.close()

    // A direct call is one check, at `PreToolUse`, of the tool and the operation of the call.
    let directChecks = direct.filter { $0.event == .preToolUse }
    #expect(directChecks.count == 1, "\(direct)")
    #expect(directChecks.first?.calls.first?.tool == SkillOutputProtection.skillsToolName, "\(direct)")
    #expect(directChecks.first?.calls.first?.op == Self.operation, "\(direct)")
    // The agent sets no `InnerCallCheck`: a snippet is one check of the `runCode` call, so a call
    // of the same tool in a snippet is not a second event of the direct call, and it is not checked
    // twice either.
    let snippetChecks = snippet.filter { $0.event == .preToolUse }
    #expect(snippetChecks.count == 1, "\(snippet)")
    #expect(snippetChecks.first?.calls.first?.tool == NoOpToolCall.runCodeToolName, "\(snippet)")
    // The one lookup of the session resolves the direct call and the verb of the snippet to one
    // declared operation.
    let lookup = RuleGateWork.operationLookup(of: session.surface.tools)
    let directOperation = RuleGateWork.declaredOperation(
      of: SkillOutputProtection.skillsToolName,
      arguments: try GeneratedContent(json: Self.directArguments), in: lookup)
    let snippetOperation = lookup.operation(tool: SkillOutputProtection.skillsToolName, op: "use skill")
      .descriptor
    #expect(directOperation?.opString == Self.operation)
    #expect(snippetOperation?.opString == directOperation?.opString)
  }

  /// A direct call of the direct-only `agents` tool gets exactly one rule check, with its
  /// operation.
  @Test func aDirectCallOfTheAgentsToolGetsOneCheck() async throws {
    let fixture = try await RuleGateFixture.make(
      script: [
        .onPrompt(
          containing: Self.agentsPrompt,
          play: [
            .toolCall(name: ToolCatalog.agentsToolName, argumentsJSON: Self.agentsArguments),
            .endPass,
          ]),
        .textDelta("done"), .endPass,
      ],
      label: "RuleGateMountedToolTests-agents", judge: .never)
    let session = try #require(await fixture.prompts.harness.agent.sessions[fixture.prompts.sessionId])
    let gate = try #require(session.surface.ruleGate)

    let records = try await Self.records(of: gate, during: {
      _ = try await ScriptedPromptFixture.runPrompt(on: fixture.prompts, text: Self.agentsPrompt)
    })
    await fixture.prompts.close()

    let checks = records.filter { $0.event == .preToolUse }
    #expect(checks.count == 1, "\(records)")
    #expect(checks.first?.calls.first?.tool == ToolCatalog.agentsToolName, "\(records)")
    #expect(checks.first?.calls.first?.op == "list agents", "\(records)")
  }

  /// The prompt that makes the model call the `agents` tool.
  private static let agentsPrompt = "List the agents with the agents tool."

  /// The arguments of the `agents` call.
  private static let agentsArguments = #"{"op":"list agents"}"#

  /// The tool of the check that ends a read of records.
  private static let endMarkTool = "end-of-records"

  /// Reads the check records that `action` makes. After the action, the helper makes one more
  /// check of a marker tool and reads up to its record: each check gives one record, in the
  /// order of the checks, so the helper needs no wait and no count.
  ///
  /// - Parameters:
  ///   - gate: The gate of the session.
  ///   - action: The work that makes the checks.
  /// - Returns: The records of the checks that were made during the action.
  /// - Throws: The error of the action.
  private static func records(
    of gate: RuleGate, during action: () async throws -> Void
  ) async throws -> [RuleCheckRecord] {
    var iterator = gate.records.makeAsyncIterator()
    try await action()
    _ = await gate.check(
      .toolCall(
        tool: endMarkTool, op: nil, argumentsJSON: "{}", isReadOnly: true, facts: []))
    var records: [RuleCheckRecord] = []
    while let record = await iterator.nextWithDeadline("the next element of iterator"),
      record.calls.first?.tool != endMarkTool
    {
      records.append(record)
    }
    return records
  }

  /// The script: each prompt plays its call, and each other pass plays the reply.
  ///
  /// - Returns: The script.
  private static func script() -> [ScriptedPassStep] {
    [
      .onPrompt(
        containing: directPrompt,
        play: [.toolCall(name: SkillOutputProtection.skillsToolName, argumentsJSON: directArguments), .endPass]),
      .onPrompt(
        containing: snippetPrompt,
        play: [.toolCall(name: NoOpToolCall.runCodeToolName, argumentsJSON: snippetArguments), .endPass]),
      .textDelta("done"), .endPass,
    ]
  }
}
