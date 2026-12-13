import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsDecision
import FoundationModelsHooks
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsRules

/// The progress line before the rule judge is asked (card ^1xkhe7j, item F): one live `notice`
/// of the session, sent before the judge call and not after it.
@Suite(.closesHarnesses) struct RuleJudgingNoticeTests {
  /// A judge whose each call waits on a gate, then answers that each rule applies. It tells when
  /// a call arrives, so no test waits for a time.
  private struct HeldJudge: DecisionModel {
    /// The gate that holds each call.
    let gate: ScriptedHold

    /// The name of the type.
    var modelID: String { "HeldJudge" }

    /// No limits.
    var capabilities: DecisionCapabilities { DecisionCapabilities() }

    /// Makes the executor of one session.
    func makeExecutor() -> any DecisionModelExecutor {
      HeldJudgeExecutor(gate: gate)
    }
  }

  /// The executor of ``HeldJudge``.
  private struct HeldJudgeExecutor: DecisionModelExecutor {
    /// The gate of the judge.
    let gate: ScriptedHold

    /// Waits on the gate, then answers "yes" to each question.
    func decide(_ questions: [Question], about state: DecisionState) async throws
      -> DecisionSession.Response
    {
      try await gate.waitForRelease()
      return DecisionSession.Response(
        modelID: "HeldJudge", answers: questions.map { _ in .binary(probability: 1) })
    }
  }

  /// The rule of the tests: it selects a call of an operation that is not declared.
  private static let rule = "---\nactions: [delete]\n---\nNever delete anything.\n"

  /// The rule id of the file of the rule, as the notice shows it.
  private static let ruleFileName = "delete-rule"

  /// The notice of a call of the judge: its title names each rule, and its description says that
  /// the model loads only when it must.
  @Test func theNoticeNamesTheRulesAndSaysWhenTheModelLoads() {
    let id = RuleID(layer: .project, name: Self.ruleFileName)
    let loaded = RuleJudging(checkId: "c1", event: .preToolUse, ruleIDs: [id], modelMustLoad: false)
    let loading = RuleJudging(checkId: "c2", event: .preToolUse, ruleIDs: [id, id], modelMustLoad: true)

    let loadedNotice = RuleJudgingNotice.notice(of: loaded)
    let loadingNotice = RuleJudgingNotice.notice(of: loading)

    #expect(loadedNotice.title == "Checking rule \(id)")
    #expect(loadedNotice.description == nil)
    #expect(loadingNotice.title == "Checking rules \(id), \(id)")
    #expect(loadingNotice.description == RuleJudgingNotice.loadingDescription)
    #expect(loadingNotice.severity == .info)
  }

  /// The flag of the judge is false until the judge asks, then true.
  @Test func theModelIsLoadedAfterTheJudgeAskedOnce() {
    let flag = RuleJudgingNotice.AskedFlag()

    let before = flag.hasAsked
    flag.markAsked()

    #expect(!before)
    #expect(flag.hasAsked)
  }

  /// A check that reaches a held judge shows its line first: the notice is on the client while the
  /// judge waits, and the verdict comes after the release.
  @Test func theLineIsShownBeforeTheHeldJudgeAnswers() async throws {
    let gate = ScriptedHold()
    let cwd = makeResolvedDirectory(label: "RuleJudgingNoticeTests-held-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try Self.rule.write(
      to: rules.appendingPathComponent("\(Self.ruleFileName).md"), atomically: true, encoding: .utf8)
    let prompts = try await ScriptedPromptFixture.make(
      script: [.endPass], label: "RuleJudgingNoticeTests-held", workingDirectory: cwd,
      ruleJudgeModel: HeldJudge(gate: gate))
    await prompts.harness.agent.hooks.dispatcher.drain()
    let hook = RuleGateHook(agent: prompts.harness.agent)
    let session = HookSession(
      sessionID: prompts.sessionId.rawValue, sessionKey: prompts.sessionId.rawValue,
      parentSessionID: nil, workingDirectory: prompts.cwd, dataDirectory: prompts.cwd)
    let event = PreToolUse(
      toolCallID: "held-1", toolName: "sessions", argumentsJSON: #"{"op":"no such operation"}"#)

    let decision = Task { await hook.pre(HookContext(session: session, event: event)) }
    let updates = try await ScriptedPromptFixture.waitForUpdates(
      of: prompts.collector, toReach: "the notice of the judge call"
    ) { updates in
      updates.contains { if case .notice = $0.update { return true } else { return false } }
    }
    gate.release()
    let verdict = await decision.value
    await prompts.close()

    let notice = try #require(
      updates.compactMap { notification -> Notice? in
        if case .notice(let notice) = notification.update { return notice }
        return nil
      }.first)
    #expect(notice.title.hasPrefix("Checking rule"), "\(notice.title)")
    #expect(notice.title.contains(Self.ruleFileName), "\(notice.title)")
    guard case .block = verdict else {
      Issue.record("The held judge said yes, so the call must be blocked: \(verdict)")
      return
    }
  }
}
