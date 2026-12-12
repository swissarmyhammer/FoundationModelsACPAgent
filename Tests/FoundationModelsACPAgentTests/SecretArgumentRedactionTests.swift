import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
import FoundationModelsMultitool
import FoundationModelsRules
import Operations
import Synchronization
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// A secret value that a model types never reaches a log, a hook, telemetry, a notice or the audit
/// (D100 (d), card ^ydpf5mm). The `headerSecrets` and `envSecrets` inputs of the MCP servers take
/// a secret value from a person only. A model that types one gets `SECRET_VALUE_REFUSED` from
/// Multitool. Before that door, the rule gate of the agent gets the raw call (``RuleGateHook``,
/// the inner call check, the field check of a GraphQL call), and Router puts the arguments into
/// the payload of each tool hook. Each of them reads the call through
/// ``SecretArgumentRedaction``, which puts the mark of Multitool in the place of each secret value.
///
/// A GraphQL document with the value, and a snippet that names the field, hold a text under a
/// mark, so the rule gate refuses each one before that door with `SECRET_FIELD_UNREADABLE`
/// (card ^s8gz3tc). The arguments of the `mcpServers` tool hold the value as the secret setting
/// of a key of that name, which no rule needs: the call goes to the rules, and Multitool then
/// refuses it with `SECRET_VALUE_REFUSED` and asks the person nothing.
///
/// The transcript is the model's own text and keeps the value, so no test reads it.
@Suite(.closesHarnesses) struct SecretArgumentRedactionTests {
  /// The secret value that each call types. No output of the agent may hold it.
  private static let marker = "marker-ydpf5mm-7c41"

  /// The code of the refusal of a secret value of a model by Multitool.
  private static let secretValueRefusedCode = "SECRET_VALUE_REFUSED"

  /// The prompt that makes the scripted model make its call.
  private static let prompt = "Add the remote MCP server."

  /// The answer of the model after its call.
  private static let reply = "done"

  /// The input object of an add of an http server with the marker as a secret header value.
  private static let secretAddInput =
    #"{id: "remote", url: "https://example.com/mcp", "#
    + #"headerSecrets: [{name: "Authorization", value: "\#(marker)"}]}"#

  /// The mutation of the group `mcpServers` of the composed endpoint that adds the server.
  private static let secretAddMutation =
    "mutation { mcpServers { add(input: \(secretAddInput)) { id } } }"

  /// One door of a model to the MCP servers, with the call that gives the marker.
  enum Door: CaseIterable, CustomTestStringConvertible {
    /// The `mcpServers` tool.
    case mcpServersTool

    /// The model tool `graphql`.
    case graphQLTool

    /// `tools.graphql` in a `runCode` snippet.
    case runCodeGraphQL

    /// The doors that run a GraphQL document, which refuse a secret value of a model.
    static let graphQLDoors: [Door] = [.graphQLTool, .runCodeGraphQL]

    /// The code of the refusal that the model gets at this door.
    var refusalCode: String {
      switch self {
      case .mcpServersTool: SecretArgumentRedactionTests.secretValueRefusedCode
      case .graphQLTool, .runCodeGraphQL: UnreadableSecretCallError.errorCode
      }
    }

    /// The tool hooks that give a payload for the call of this door. The rule gate blocks a
    /// call that it cannot read at `PreToolUse`: then no later visitor gets that event, the
    /// tool gives no result, and only `PostToolUse` has a payload, with the refusal.
    fileprivate var hookEvents: Set<ToolHookPayload.Event> {
      switch self {
      case .mcpServersTool: Set(ToolHookPayload.Event.allCases)
      case .graphQLTool, .runCodeGraphQL: [.postToolUse]
      }
    }

    /// The name of the case in the test report.
    var testDescription: String {
      switch self {
      case .mcpServersTool: "the mcpServers tool"
      case .graphQLTool: "the graphql tool"
      case .runCodeGraphQL: "tools.graphql in a snippet"
      }
    }

    /// The tool-call step of the scripted model.
    ///
    /// - Returns: The step.
    /// - Throws: The error of an encode.
    func call() throws -> ScriptedPassStep {
      switch self {
      case .mcpServersTool:
        .toolCall(
          name: ToolCatalog.mcpServersToolName,
          argumentsJSON: #"{"op":"add mcp server","id":"remote","url":"https://example.com/mcp","#
            + #""headerSecrets":[{"name":"Authorization","value":"\#(marker)"}]}"#)
      case .graphQLTool:
        .toolCall(
          name: ToolCatalog.graphQLToolName,
          argumentsJSON: String(
            decoding: try JSONEncoder().encode(["query": secretAddMutation]), as: UTF8.self))
      case .runCodeGraphQL:
        try ScriptedPromptFixture.makeRunCodeCall(
          code: "try { return await tools.graphql(`\(secretAddMutation)`, {}); } "
            + "catch (error) { return String(error); }")
      }
    }
  }

  /// What one call left behind: the output of the tool, each judge prompt, the text of each
  /// notice of the session and of each question to the client, each audit record of the rule
  /// checker, and each tool hook payload.
  private struct Outcome {
    /// The output of the tool call, as the model got it.
    let output: String

    /// The prompts of the judge of the rules.
    let judgePrompts: [String]

    /// The text of each notice of the session.
    let notices: [String]

    /// The text of each question that the agent asked the client: each elicitation and each
    /// permission request.
    let questions: [String]

    /// The title of each tool call update. The agent makes it; the `rawInput` of the update is
    /// the transcript, and is not here.
    let titles: [String]

    /// The audit records of the rule checker, as JSON text.
    let audit: String

    /// The payloads of the tool hooks, in the order of delivery.
    let hookPayloads: [ToolHookPayload]
  }

  /// Runs the call of `door` in a session, inside a telemetry capture that records an issue for
  /// each log record, span and metric that holds the marker.
  ///
  /// - Parameter door: The door.
  /// - Returns: The outcome.
  /// - Throws: Whatever the fixture, the wire or an encode throws.
  private static func outcome(of door: Door) async throws -> Outcome {
    try await TelemetryCapture.run(forbidding: [marker]) { context in
      let counter = RuleJudgeCallCounter()
      let hooks = PayloadRecordingVisitor()
      // The loader with the tool layers of the live model loader: each tool call then goes
      // through the tool hooks, where the rule gate and the recording visitor see it.
      let fixture = try await ScriptedPromptFixture.make(
        loader: makeHookLayeredModelLoader(script: [
          .onPrompt(containing: prompt, play: [try door.call(), .endPass]), .textDelta(reply),
          .endPass,
        ]),
        label: "SecretArgumentRedactionTests", tracer: context.tracer, hookVisitors: [hooks],
        ruleJudgeModel: CountingRuleJudgeModel(counter: counter))
      let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt) {
        try await ElicitationWait.declineEachQuestionUntilIdle(
          of: fixture.session, in: fixture.collector)
      }
      let recorder = try #require(fixture.harness.elicitations)
      let elicitations = await recorder.creates.map { String(describing: $0) }
      let permissions = await recorder.permissions.map { String(describing: $0) }
      let titles = run.updates.compactMap { notification -> String? in
        guard case .toolCallUpdate(let update) = notification.update else {
          return nil
        }
        return String(describing: update.title)
      }
      let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
      let notices = run.updates.compactMap { notification -> String? in
        guard case .notice(let notice) = notification.update else {
          return nil
        }
        return String(describing: notice)
      }
      let audit = String(
        decoding: try JSONEncoder().encode(fixture.harness.agent.ruleChecker.auditRecords),
        as: UTF8.self)
      await fixture.close()
      return Outcome(
        output: output, judgePrompts: counter.prompts, notices: notices,
        questions: elicitations + permissions, titles: titles, audit: audit,
        hookPayloads: hooks.payloads)
    }
  }

  // MARK: - A model's call

  /// The call of a model with a secret value in a GraphQL document is refused: by Multitool for
  /// the `graphql` tool, and by the rule gate for a snippet.
  @Test(arguments: Door.graphQLDoors)
  func aModelsSecretValueIsRefusedAtAGraphQLDoor(door: Door) async throws {
    let output = try await Self.outcome(of: door).output

    #expect(output.contains(door.refusalCode), "\(output)")
  }

  /// The judge of the rules, each notice, each question to the client, each tool call title, the
  /// output of the tool and the audit hold no secret value. The telemetry capture records an
  /// issue for each log record, span and metric with the value.
  @Test(arguments: Door.allCases)
  func aModelsSecretValueReachesNoOutputOfTheAgent(door: Door) async throws {
    let outcome = try await Self.outcome(of: door)

    #expect(!outcome.judgePrompts.contains { $0.contains(Self.marker) }, "\(outcome.judgePrompts)")
    #expect(!outcome.notices.contains { $0.contains(Self.marker) }, "\(outcome.notices)")
    #expect(!outcome.questions.contains { $0.contains(Self.marker) }, "\(outcome.questions)")
    #expect(!outcome.titles.contains { $0.contains(Self.marker) }, "\(outcome.titles)")
    #expect(!outcome.output.contains(Self.marker), "\(outcome.output)")
    #expect(!outcome.audit.contains(Self.marker))
  }

  /// The call of the `mcpServers` tool goes to the judge of the rules, so the absence of the
  /// value in the judge prompts has a meaning.
  @Test func theCallOfTheMCPServersToolGoesToTheJudge() async throws {
    let outcome = try await Self.outcome(of: .mcpServersTool)

    #expect(!outcome.judgePrompts.isEmpty, "\(outcome.output)")
  }

  /// Each tool hook that gets a payload for a model's call gets one with no secret value.
  @Test(arguments: Door.allCases)
  func aModelsSecretValueIsInNoToolHookPayload(door: Door) async throws {
    let payloads = try await Self.outcome(of: door).hookPayloads

    #expect(Set(payloads.map(\.event)) == door.hookEvents, "\(payloads)")
    #expect(!payloads.contains { $0.text.contains(Self.marker) }, "\(payloads)")
  }

  /// The `mcpServers` tool refuses a secret value of a model, and asks the person nothing:
  /// the call changes nothing that the person could approve.
  @Test func theMCPServersToolRefusesTheSecretValueAndAsksNothing() async throws {
    let outcome = try await Self.outcome(of: .mcpServersTool)

    #expect(outcome.output.contains(Door.mcpServersTool.refusalCode), "\(outcome.output)")
    #expect(outcome.questions.isEmpty, "\(outcome.questions)")
  }

  // MARK: - The redaction

  /// The redaction puts the mark in the place of a secret value of the arguments of the
  /// `mcpServers` tool.
  @Test func theRedactionRemovesASecretValueOfToolArguments() {
    let arguments =
      #"{"op":"add mcp server","id":"remote","#
      + #""headerSecrets":[{"name":"Authorization","value":"\#(Self.marker)"}]}"#

    let redacted = SecretArgumentRedaction.redacted(arguments)

    #expect(
      !redacted.contains(Self.marker) && redacted.contains(SecretArgumentPaths.mark), "\(redacted)")
  }

  /// The redaction puts the mark in the place of a secret value of a GraphQL document.
  @Test func theRedactionRemovesASecretValueOfADocument() throws {
    let arguments = String(
      decoding: try JSONEncoder().encode(["query": Self.secretAddMutation]), as: UTF8.self)

    let redacted = SecretArgumentRedaction.redacted(arguments)

    #expect(!redacted.contains(Self.marker) && redacted.contains("remote"), "\(redacted)")
  }

  /// The arguments of a call with no secret value stay as they are.
  @Test func theRedactionKeepsArgumentsWithNoSecretValue() {
    let arguments = #"{"op":"add mcp server","id":"remote","headerSecrets":[]}"#

    #expect(SecretArgumentRedaction.redacted(arguments) == arguments)
  }

  /// The field check of the rule gate gets the arguments of a field with no secret value, also
  /// the arguments of the root field of a nested field.
  @Test func theFieldCheckGetsNoSecretValue() async {
    let recorder = RecordingFieldCheck()
    let check = SecretArgumentRedaction.FieldCheck(wrapping: recorder)
    let arguments =
      #"{"headerSecrets":[{"name":"Authorization","value":"\#(Self.marker)"}],"id":"remote"}"#

    _ = await check.check(Self.serverWork(fieldArgumentsJSON: "{}", rootArgumentsJSON: arguments))
    _ = await check.checkUnresolved(
      GraphQLUnresolvedFieldWork(
        endpoint: ToolCatalog.mcpServersToolName, field: "addMCPServer", argumentsJSON: arguments,
        viewer: nil))

    #expect(recorder.arguments.count == 3)
    #expect(!recorder.arguments.contains { $0.contains(Self.marker) }, "\(recorder.arguments)")
  }

  /// A nested field whose root arguments hide a text from the rules is refused, although its own
  /// arguments hide nothing.
  @Test func aHiddenTextInTheRootArgumentsRefusesANestedField() async {
    let recorder = RecordingFieldCheck()
    let check = SecretArgumentRedaction.FieldCheck(wrapping: recorder)
    let hidden = #"{"id":"headerSecrets: [{value: \"\#(Self.marker)"}"#

    let denial = await check.check(
      Self.serverWork(fieldArgumentsJSON: "{}", rootArgumentsJSON: hidden))

    #expect(denial?.code == UnreadableSecretCallError.errorCode)
    #expect(recorder.arguments.isEmpty, "\(recorder.arguments)")
  }

  /// The work of one field of the MCP servers, with an operation and no viewer.
  ///
  /// - Parameters:
  ///   - fieldArgumentsJSON: The arguments of the field.
  ///   - rootArgumentsJSON: The arguments of its root field.
  /// - Returns: The work.
  private static func serverWork(fieldArgumentsJSON: String, rootArgumentsJSON: String)
    -> GraphQLFieldWork
  {
    GraphQLFieldWork(
      endpoint: ToolCatalog.mcpServersToolName, field: "addMCPServer",
      operation: GraphQLFieldOperation(
        tool: ToolCatalog.mcpServersToolName,
        descriptor: OperationDescriptor(
          verb: "add", noun: "mcp server", opString: "add mcp server",
          description: "Adds a server.", parameters: [], isReadOnly: false, facts: [])),
      fieldArgumentsJSON: fieldArgumentsJSON, rootArgumentsJSON: rootArgumentsJSON, viewer: nil)
  }
}

/// A field check that records the arguments of each field that it gets, and lets each field run.
private final class RecordingFieldCheck: GraphQLFieldCheck, Sendable {
  /// The arguments of each field, in the order of the checks.
  private let recorded = Mutex<[String]>([])

  /// The arguments of each field, in the order of the checks.
  var arguments: [String] {
    recorded.withLock { $0 }
  }

  /// Records the field arguments and the root arguments of a field with an operation.
  ///
  /// - Parameter work: The field.
  /// - Returns: `nil`: the field runs.
  func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    recorded.withLock { $0 += [work.fieldArgumentsJSON, work.rootArgumentsJSON] }
    return nil
  }

  /// Records the arguments of a field with no operation.
  ///
  /// - Parameter work: The field.
  /// - Returns: `nil`: the field runs.
  func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
    recorded.withLock { $0.append(work.argumentsJSON) }
    return nil
  }
}

/// The text of one tool hook event: its arguments, and the output of the tool when it has one.
private struct ToolHookPayload: Sendable {
  /// The three tool hook events.
  enum Event: CaseIterable {
    case preToolUse, preToolResult, postToolUse
  }

  /// The event of the payload.
  let event: Event

  /// The texts of the payload.
  let text: String
}

/// A hook visitor that records the payload of each tool event, and changes nothing.
private final class PayloadRecordingVisitor: HookVisitor, Sendable {
  /// The payloads, in the order of delivery.
  private let recorded = Mutex<[ToolHookPayload]>([])

  /// The payloads, in the order of delivery.
  var payloads: [ToolHookPayload] {
    recorded.withLock { $0 }
  }

  /// Records a `PreToolUse`.
  ///
  /// - Parameter context: The session and the event.
  /// - Returns: `.proceed`.
  func pre(_ context: HookContext<PreToolUse>) async -> PreDecision<PreToolUse> {
    record(.preToolUse, context.event.argumentsJSON)
    return .proceed
  }

  /// Records a `PreToolResult`.
  ///
  /// - Parameter context: The session and the event.
  /// - Returns: `.proceed`.
  func pre(_ context: HookContext<PreToolResult>) async -> PreDecision<PreToolResult> {
    record(.preToolResult, context.event.argumentsJSON + context.event.output)
    return .proceed
  }

  /// Records a `PostToolUse`.
  ///
  /// - Parameter context: The session and the event.
  func post(_ context: HookContext<PostToolUse>) async {
    record(.postToolUse, context.event.argumentsJSON + context.event.output)
  }

  /// Records one payload.
  ///
  /// - Parameters:
  ///   - event: The event.
  ///   - text: The texts of the payload.
  private func record(_ event: ToolHookPayload.Event, _ text: String) {
    recorded.withLock { $0.append(ToolHookPayload(event: event, text: text)) }
  }
}
