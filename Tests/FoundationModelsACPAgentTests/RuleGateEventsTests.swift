import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The rule hook runs on all nine lifecycle events of a session, and a tool call is one of them.
///
/// A rule names its events with `events`. On the three blocking events (`PrePrompt`,
/// `PreToolUse`, `PreToolResult`) a denial blocks. On the six observe events the gate allows,
/// and its check record holds `wouldHaveDenied`. A rule with no `events` key is checked at
/// `PreToolUse` only.
///
/// The tests call the visitor of the agent with the event, as Router does. The judge is a
/// ``ScriptedRuleJudge`` for which each rule applies. No model loads.
@Suite(.closesHarnesses) struct RuleGateEventsTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "RuleGateEventsTests"

  /// The id of the rule of each test.
  private static let ruleID = "project:\(ruleName)"

  /// The name of the rule file of each test, in the project layer.
  fileprivate static let ruleName = "event-rule"

  /// The six events that only observe.
  private static let observeEvents: [RuleEvent] = RuleEvent.allCases.filter { !$0.isBlocking }

  /// A rule that names `event`.
  ///
  /// - Parameter event: The event.
  /// - Returns: The text of the rule file.
  private static func rule(naming event: RuleEvent) -> String {
    "---\nevents: [\(event.rawValue)]\n---\nNever do the thing.\n"
  }

  /// A rule with no `events` key.
  private static let ruleWithNoEvents = "Never do the thing.\n"

  // MARK: - The blocking events

  /// A rule that names `pre-prompt` blocks the prompt.
  @Test func aRuleOnPrePromptBlocksThePrompt() async throws {
    let fixture = try await EventsFixture.open(rule: Self.rule(naming: .prePrompt), name: "pre-prompt")

    let decision = await fixture.hook.pre(
      fixture.context(PrePrompt(mailID: "mail", text: "Do the thing.")))
    await fixture.close()

    #expect(EventsFixture.reason(of: decision)?.contains(Self.ruleID) == true, "\(decision)")
  }

  /// A rule that names `pre-tool-use` blocks the tool call.
  @Test func aRuleOnPreToolUseBlocksTheToolCall() async throws {
    let fixture = try await EventsFixture.open(
      rule: Self.rule(naming: .preToolUse), name: "pre-tool-use")

    let decision = await fixture.hook.pre(fixture.context(EventsFixture.toolCall))
    await fixture.close()

    #expect(EventsFixture.reason(of: decision)?.contains(Self.ruleID) == true, "\(decision)")
  }

  /// A rule that names `pre-tool-result` blocks the output of the tool.
  @Test func aRuleOnPreToolResultBlocksTheOutput() async throws {
    let fixture = try await EventsFixture.open(
      rule: Self.rule(naming: .preToolResult), name: "pre-tool-result")

    let decision = await fixture.hook.pre(
      fixture.context(
        PreToolResult(
          toolCallID: "call", toolName: EventsFixture.toolName,
          argumentsJSON: EventsFixture.toolArguments, output: "the password")))
    await fixture.close()

    #expect(EventsFixture.reason(of: decision)?.contains(Self.ruleID) == true, "\(decision)")
  }

  // MARK: - The observe events

  /// A rule that names an observe event does not block it, and the check record holds
  /// `wouldHaveDenied` for that event.
  @Test(arguments: observeEvents)
  func aRuleOnAnObserveEventRecordsWouldHaveDenied(event: RuleEvent) async throws {
    let fixture = try await EventsFixture.open(
      rule: Self.rule(naming: event), name: "observe-\(event.rawValue)")

    let record = await fixture.record(of: { await fixture.fire(event) })
    await fixture.close()

    #expect(record?.event == event, "\(String(describing: record))")
    #expect(
      record?.wouldHaveDenied.map(RuleRefusalText.message(of:))?.contains(Self.ruleID) == true,
      "\(String(describing: record))")
    #expect(record?.isDenied == false, "\(String(describing: record))")
  }

  // MARK: - A rule with no events key

  /// A rule with no `events` key blocks the tool call at `pre-tool-use`.
  @Test func aRuleWithNoEventsKeyBlocksAtPreToolUse() async throws {
    let fixture = try await EventsFixture.open(rule: Self.ruleWithNoEvents, name: "none-tool")

    let decision = await fixture.hook.pre(fixture.context(EventsFixture.toolCall))
    await fixture.close()

    #expect(EventsFixture.reason(of: decision)?.contains(Self.ruleID) == true, "\(decision)")
  }

  /// A rule with no `events` key does not block a prompt.
  @Test func aRuleWithNoEventsKeyDoesNotBlockAPrompt() async throws {
    let fixture = try await EventsFixture.open(rule: Self.ruleWithNoEvents, name: "none-prompt")

    let decision = await fixture.hook.pre(
      fixture.context(PrePrompt(mailID: "mail", text: "Do the thing.")))
    await fixture.close()

    #expect(decision == .proceed, "\(decision)")
  }

  /// A rule with no `events` key does not block the output of a tool.
  @Test func aRuleWithNoEventsKeyDoesNotBlockAToolResult() async throws {
    let fixture = try await EventsFixture.open(rule: Self.ruleWithNoEvents, name: "none-result")

    let decision = await fixture.hook.pre(
      fixture.context(
        PreToolResult(
          toolCallID: "call", toolName: EventsFixture.toolName,
          argumentsJSON: EventsFixture.toolArguments, output: "the password")))
    await fixture.close()

    #expect(decision == .proceed, "\(decision)")
  }

  /// A rule with no `events` key is not a match on an observe event: the record of the check has
  /// no `wouldHaveDenied`.
  @Test(arguments: observeEvents)
  func aRuleWithNoEventsKeyIsNoMatchOnAnObserveEvent(event: RuleEvent) async throws {
    let fixture = try await EventsFixture.open(
      rule: Self.ruleWithNoEvents, name: "none-\(event.rawValue)")

    let record = await fixture.record(of: { await fixture.fire(event) })
    await fixture.close()

    #expect(record?.event == event, "\(String(describing: record))")
    #expect(record?.wouldHaveDenied == nil, "\(String(describing: record))")
  }
}

/// One session in a folder with one rule in its project layer, and the visitor of the agent.
private struct EventsFixture {
  /// The name of the tool of each tool call.
  static let toolName = "someTool"

  /// The arguments of each tool call.
  static let toolArguments = #"{"path":"a.md"}"#

  /// The tool call of the tests.
  static let toolCall = PreToolUse(
    toolCallID: "call", toolName: toolName, argumentsJSON: toolArguments)

  /// The open session.
  let prompts: ScriptedPromptFixture

  /// The visitor of the agent.
  let hook: RuleGateHook

  /// The gate of the session.
  let gate: RuleGate

  /// Opens a session with one rule and a judge for which each rule applies. The hook events of the
  /// opening of the session are done before this returns, so the records that a test reads are the
  /// records of its own calls.
  ///
  /// - Parameters:
  ///   - rule: The text of the rule file.
  ///   - name: The name of the test, for the folders.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write or the session throws.
  static func open(rule: String, name: String) async throws -> EventsFixture {
    let label = "RuleGateEventsTests-\(name)"
    let cwd = makeResolvedDirectory(label: "\(label)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try rule.write(
      to: rules.appendingPathComponent("\(RuleGateEventsTests.ruleName).md"), atomically: true,
      encoding: .utf8)
    let prompts = try await ScriptedPromptFixture.make(
      script: [.endPass], label: label, workingDirectory: cwd, ruleJudgeModel: ScriptedRuleJudge.always)
    await prompts.harness.agent.hooks.dispatcher.drain()
    let session = try #require(await prompts.harness.agent.sessions[prompts.sessionId])
    return EventsFixture(
      prompts: prompts, hook: RuleGateHook(agent: prompts.harness.agent),
      gate: try #require(session.surface.ruleGate))
  }

  /// The hook context of the session of the fixture.
  ///
  /// - Parameter event: The event.
  /// - Returns: The context.
  func context<Event: HookEvent>(_ event: Event) -> HookContext<Event> {
    HookContext(
      session: HookSession(
        sessionID: prompts.sessionId.rawValue, sessionKey: prompts.sessionId.rawValue,
        parentSessionID: nil, workingDirectory: prompts.cwd, dataDirectory: prompts.cwd),
      event: event)
  }

  /// The message of a block.
  ///
  /// - Parameter decision: The decision.
  /// - Returns: The reason of the block, or `nil` when the decision is not a block.
  static func reason<Event: PreHookEvent>(of decision: PreDecision<Event>) -> String? {
    guard case .block(let reason) = decision else {
      return nil
    }
    return reason
  }

  /// Gives one observe event to the visitor.
  ///
  /// - Parameter event: The event, one of the six that only observe.
  func fire(_ event: RuleEvent) async {
    switch event {
    case .sessionStart: await hook.post(context(SessionStart(origin: .new)))
    case .sessionEnd: await hook.post(context(SessionEnd()))
    case .postPrompt: await hook.post(context(PostPrompt(mailID: "mail", outcome: .answered)))
    case .postToolUse:
      await hook.post(
        context(
          PostToolUse(
            toolCallID: "call", toolName: Self.toolName, argumentsJSON: Self.toolArguments,
            output: "done", result: OperationResult(outcome: .succeeded))))
    case .compactionStarted:
      await hook.post(context(CompactionStarted(compactionID: "compaction", reason: "full")))
    case .compactionEnded:
      await hook.post(
        context(
          CompactionEnded(
            compactionID: "compaction", outcome: .completed(tokensBefore: 10, tokensAfter: 5))))
    case .prePrompt, .preToolUse, .preToolResult:
      Issue.record("\(event) is a blocking event")
    }
  }

  /// The check record that `action` gives.
  ///
  /// - Parameter action: The action that makes one check.
  /// - Returns: The record of the check, or `nil` when the stream ended.
  func record(of action: () async -> Void) async -> RuleCheckRecord? {
    var records = gate.records.makeAsyncIterator()
    await action()
    return await records.nextWithDeadline("the next element of records")
  }

  /// Closes the session and the harness.
  func close() async {
    await prompts.close()
  }
}
