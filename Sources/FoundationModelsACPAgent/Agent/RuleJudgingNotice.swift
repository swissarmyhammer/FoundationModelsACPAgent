import FoundationModelsACP
import FoundationModelsHooks
import FoundationModelsRules
import Synchronization

/// The progress line before the rule judge is asked (card ^1xkhe7j, item F).
///
/// A rule check that reaches the judge can take long: the decision model answers, and at the
/// first question it can first load. The tool call waits, and the person sees only a waiting
/// call. Rules gives a notice before each call of the judge
/// (``FoundationModelsRules/RuleChecker/onJudging``). The agent shows it as one live session
/// notice (`session/update` of the kind `notice`, severity `info`): "Checking rule `<id>`", and,
/// when the model must load, a description that says that the judge model is loading. A notice
/// is the update that the agent already uses to tell the person about a thing that happens to a
/// session (the notices of model changes and of refused questions). The line is not a plan (no
/// step list exists), not a tool call update (the hook has no call id), and not a message of the
/// model (the model did not say it). It is live only: the history of the session does not keep it,
/// because it tells about a wait that is over when the call ends. No timer is involved: the line
/// goes out before the call, and the verdict ends the wait.
enum RuleJudgingNotice {
  /// The `kind` of the notice in its `_meta`.
  static let kind = "ruleJudging"

  /// The description of the notice when the decision model must load first.
  static let loadingDescription = "The judge model is loading. The check waits for it."

  /// Where the notice of the check that runs on this task goes. The rule gate hook sets it around
  /// each check; the one checker of the agent reads it. A task with no value (a check outside a
  /// hook, such as a `rules` tool call) shows no line.
  @TaskLocal static var sink: (@Sendable (RuleJudging) -> Void)?

  /// The notice of one call of the judge.
  ///
  /// - Parameter judging: The notice of Rules.
  /// - Returns: The session notice.
  static func notice(of judging: RuleJudging) -> Notice {
    let ids = judging.ruleIDs.map(\.description).joined(separator: ", ")
    let noun = judging.ruleIDs.count == 1 ? "rule" : "rules"
    return Notice(
      severity: .info, title: "Checking \(noun) \(ids)",
      description: judging.modelMustLoad ? loadingDescription : nil,
      meta: .object([
        "kind": .string(kind), "checkId": .string(judging.checkId),
        "modelMustLoad": .bool(judging.modelMustLoad),
      ]))
  }

  /// A flag that tells whether the judge has asked its decision model before in this process.
  ///
  /// Router has no query of the residency of a decision model, thus the agent keeps its own
  /// fact: the decision model loads at the first question, so a judge that never asked must wait
  /// for the load. A judge that asked once finds the model loaded. This is the
  /// ``RuleJudge/isModelLoaded`` of the agent.
  final class AskedFlag: Sendable {
    /// `true` after the first call of ``markAsked()``.
    private let asked = Mutex(false)

    /// Whether the judge asked before.
    var hasAsked: Bool { asked.withLock { $0 } }

    /// Records that the judge asks now.
    func markAsked() {
      asked.withLock { $0 = true }
    }
  }
}

extension RoutedACPAgent {
  /// Shows the progress line of one call of the judge in a session, live only.
  ///
  /// - Parameters:
  ///   - judging: The notice of Rules.
  ///   - sessionId: The session whose person sees the line (the root session of the check).
  func showRuleJudging(_ judging: RuleJudging, in sessionId: SessionId) async {
    await connections.path(forSession: sessionId)?.connection.post(
      .notice(RuleJudgingNotice.notice(of: judging)), in: sessionId)
  }

  /// The sink of the progress lines of the checks of one hook event: it starts a task for each
  /// line, because Rules calls it on the task of the check and the call must return at once.
  ///
  /// - Parameter session: The session of the hook event.
  /// - Returns: The sink.
  func judgingSink(of session: HookSession) -> @Sendable (RuleJudging) -> Void {
    let sessionId = SessionId(rawValue: session.rootSessionID)
    return { [weak self] judging in
      Task { await self?.showRuleJudging(judging, in: sessionId) }
    }
  }
}
