import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The state limit of the rule judge (card ^wkqrjmr): a decision model can cut a state at its own
/// cap with no error, and the cut can hide an action. The judge takes its limit from the decision
/// slot of the profile (`RoutedDecider.maximumStateTokens` of Router), so a check never reaches a
/// model that reads only a part of its state.
///
/// A state limit of the profile comes from the decision type of the GGUF header of the decision
/// model, through ``StubMetadata/decisionType``: Router gives 32,000 for `h2o-lightning`, 0 for
/// `lfm2-d1-omni`, and `nil` for a model with no cut. A limit of a test comes from
/// `judgeStateLimit` of ``RoutedACPAgent/makeRuleChecker(profile:judgeModel:judgeStateLimit:)``
/// together with a judge double.
@Suite struct RuleJudgeStateLimitTests {
  /// The decision type of Router with a state cap of 32,000 tokens
  /// (`NativeDecisionStateCap.h2oLightningMaximumStateTokens`).
  private static let cappedDecisionType = "h2o-lightning"

  /// The state cap of ``cappedDecisionType``.
  private static let cappedDecisionTokens = 32_000

  /// The decision type of Router with a state cap of 0: no state length is whole for each question
  /// (`NativeDecisionStateCap.lfm2D1OmniMaximumStateTokens`).
  private static let unusableDecisionType = "lfm2-d1-omni"

  /// A state limit that is smaller than the instructions of the judge alone, so that no code fits.
  private static let tinyLimit = 8

  /// A state limit with room for the instructions of the judge and some code, and less than the
  /// state of ``longCode``.
  private static let smallLimit = 8_000

  /// The code of an action that is longer than ``smallLimit``.
  private static let longCode = String(repeating: "git push origin main\n", count: 2_000)

  /// The rule of the tests: it names the tool `git`, so a call of `git` goes to the judge.
  private static let ruleText = "---\ntools: [git]\n---\nNever push to main.\n"

  /// The action of the tests: a change by the tool `git`.
  ///
  /// - Parameter code: The code of the action.
  /// - Returns: The subject.
  private static func pushSubject(code: String = "git push origin main") -> ActionSubject {
    ActionSubject(
      code: code, calls: [.init(tool: "git", op: "push")], facts: [.change])
  }

  /// A rule book with the rule ``ruleText`` in its user layer.
  ///
  /// - Returns: The book.
  /// - Throws: The error of a write or of the load of the registry.
  private static func makeBook() async throws -> RuleBook {
    let folder = makeResolvedDirectory(label: "RuleJudgeStateLimit")
    let rules = folder.appendingPathComponent("rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try ruleText.write(
      to: rules.appendingPathComponent("no-push.md"), atomically: true, encoding: .utf8)
    let registry = RuleRegistry(
      options: RuleRegistryOptions(
        watch: .off,
        stack: DotfolderStack(layers: [DotfolderStack.Layer(source: .user, root: rules)])))
    try await registry.load()
    return try await registry.ruleBook(
      for: RuleBookContext(sessionKey: "state-limit", workingFolder: folder, agent: nil))
  }

  /// A stub profile whose decision model has the decision type `decisionType`.
  ///
  /// - Parameter decisionType: The decision type of the GGUF header, or `nil` for none.
  /// - Returns: The resolved profile.
  /// - Throws: The error of the resolve.
  private static func makeProfile(decisionType: String?) async throws -> LanguageModelProfile {
    let router = Router(
      cacheDir: makeResolvedDirectory(label: "RuleJudgeStateLimit-cache"),
      probe: StubMachine(),
      metadataSource: StubMetadata(decisionType: decisionType),
      loader: StubModelLoader(),
      pool: ModelPool(),
      folderWatcher: HostFolderWatcher.shared)
    return try await resolveStubProfile(on: router)
  }

  /// A checker over a stub profile and a counting judge double with the state limit `limit`.
  ///
  /// - Parameters:
  ///   - limit: The state limit of the double.
  ///   - counter: The counter of the calls of the double.
  /// - Returns: The checker.
  /// - Throws: The error of the resolve.
  private static func makeDoubleChecker(
    limit: DecisionStateLimit, counter: RuleJudgeCallCounter
  ) async throws -> RuleChecker {
    RoutedACPAgent.makeRuleChecker(
      profile: try await makeProfile(decisionType: nil),
      judgeModel: CountingRuleJudgeModel(counter: counter), judgeStateLimit: limit)
  }

  // MARK: - The limit comes from the decision slot

  /// A decision model with a state cap gives that cap as the limit of the judge.
  @Test func aDecisionModelWithACapGivesItsCap() async throws {
    let profile = try await Self.makeProfile(decisionType: Self.cappedDecisionType)

    let checker = RoutedACPAgent.makeRuleChecker(profile: profile)

    #expect(checker.judge?.stateLimit == .tokens(Self.cappedDecisionTokens))
  }

  /// A decision model that never cuts a state gives no bound.
  @Test func aDecisionModelWithNoCutGivesNoBound() async throws {
    let profile = try await Self.makeProfile(decisionType: nil)

    let checker = RoutedACPAgent.makeRuleChecker(profile: profile)

    #expect(checker.judge?.stateLimit == .noCut)
  }

  /// A decision model with a cap of 0 gives an unusable judge.
  @Test func aDecisionModelWithACapOfZeroIsUnusable() async throws {
    let profile = try await Self.makeProfile(decisionType: Self.unusableDecisionType)

    let checker = RoutedACPAgent.makeRuleChecker(profile: profile)

    #expect(checker.judge?.stateLimit == .unusable)
  }

  /// A judge double that names no limit has no cut: the double is the source of its own limit.
  @Test func aJudgeDoubleWithNoNamedLimitHasNoCut() async throws {
    let profile = try await Self.makeProfile(decisionType: Self.unusableDecisionType)

    let checker = RoutedACPAgent.makeRuleChecker(
      profile: profile, judgeModel: NoMatchRuleJudgeModel())

    #expect(checker.judge?.stateLimit == .noCut)
  }

  // MARK: - A check with a limit

  /// With a cap of 0, each check that reaches the judge is denied with the error type
  /// `DecisionModelUnusable`, and the check asks the model nothing.
  @Test func aCapOfZeroDeniesACheckWithTheUnusableError() async throws {
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: 0), counter: RuleJudgeCallCounter())

    let verdict = await checker.check(Self.pushSubject(), in: try await Self.makeBook())

    #expect(verdict.denial?.basis == .checkFailed)
    #expect(verdict.denial?.errorType == DecisionStateLimit.unusableErrorType)
  }

  /// With a cap of 0, the model gets no question.
  @Test func aCapOfZeroAsksTheModelNothing() async throws {
    let counter = RuleJudgeCallCounter()
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: 0), counter: counter)

    _ = await checker.check(Self.pushSubject(), in: try await Self.makeBook())

    #expect(counter.count == 0, "\(counter.prompts)")
  }

  /// With a profile whose decision model has a cap of 0, a check is denied with the unusable
  /// error: the cap of the decision slot reaches the check.
  @Test func aDecisionSlotWithACapOfZeroDeniesACheck() async throws {
    let profile = try await Self.makeProfile(decisionType: Self.unusableDecisionType)
    let checker = RoutedACPAgent.makeRuleChecker(profile: profile)

    let verdict = await checker.check(Self.pushSubject(), in: try await Self.makeBook())

    #expect(verdict.denial?.errorType == DecisionStateLimit.unusableErrorType)
  }

  /// A state that has no room under a small cap is denied as too long: the model never reads a
  /// state that it would cut.
  @Test func aStateOverTheCapIsDeniedAsTooLong() async throws {
    let counter = RuleJudgeCallCounter()
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: Self.tinyLimit), counter: counter)

    let verdict = await checker.check(Self.pushSubject(), in: try await Self.makeBook())

    #expect(verdict.denial?.basis == .tooLong, "\(String(describing: verdict.denial))")
  }

  /// A state that has no room under a small cap goes to the model in no part.
  @Test func aStateOverTheCapAsksTheModelNothing() async throws {
    let counter = RuleJudgeCallCounter()
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: Self.tinyLimit), counter: counter)

    _ = await checker.check(Self.pushSubject(), in: try await Self.makeBook())

    #expect(counter.count == 0, "\(counter.prompts)")
  }

  /// A short action under the cap goes to the model, and it runs when no rule applies.
  @Test func aShortActionUnderTheCapRuns() async throws {
    let counter = RuleJudgeCallCounter()
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: Self.smallLimit), counter: counter)

    let verdict = await checker.check(Self.pushSubject(), in: try await Self.makeBook())

    #expect(!verdict.isDenied, "\(String(describing: verdict.denial))")
  }

  /// Long code over the cap goes to the model in parts, and no check is lost to a cut.
  @Test func longCodeOverTheCapGoesInParts() async throws {
    let counter = RuleJudgeCallCounter()
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: Self.smallLimit), counter: counter)

    let verdict = await checker.check(
      Self.pushSubject(code: Self.longCode), in: try await Self.makeBook())

    #expect(counter.count > 1 && !verdict.isDenied, "\(counter.count) \(String(describing: verdict.denial))")
  }

  /// A model with no cut gets the long code in one state: the host adds no bound of its own.
  @Test func aModelWithNoCutGetsTheLongCodeInOneState() async throws {
    let counter = RuleJudgeCallCounter()
    let checker = try await Self.makeDoubleChecker(
      limit: DecisionStateLimit(modelCap: nil), counter: counter)

    _ = await checker.check(
      Self.pushSubject(code: Self.longCode), in: try await Self.makeBook())

    #expect(counter.count == 1, "\(counter.count)")
  }
}
