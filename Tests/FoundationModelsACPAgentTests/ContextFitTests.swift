import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The measure of whether the window of a model holds the agent of a session (``ContextFit``),
/// and the texts that tell the person.
@Suite struct ContextFitTests {
  // MARK: - Constants

  /// A window of 32K tokens: under the minimum of the default agent.
  private static let smallWindow = 32_768

  /// A window of 128K tokens: over the minimum of the default agent.
  private static let largeWindow = 131_072

  /// The instructions text of the measured transcript.
  private static let instructionsText = String(repeating: "Do the task. ", count: 40)

  /// The model of each measured session.
  private static let model = "mlx-community/A-Model-4bit"

  /// The default compaction settings: a target of half of the window.
  private static let compaction = CompactionConfiguration()

  // MARK: - Fixtures

  /// An instructions entry with `text`.
  private static func instructions(_ text: String) -> Transcript.Entry {
    .instructions(
      Transcript.Instructions(
        segments: [.text(Transcript.TextSegment(content: text))], toolDefinitions: []))
  }

  /// A prompt entry with `text`.
  private static func prompt(_ text: String) -> Transcript.Entry {
    .prompt(Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: text))]))
  }

  /// A fit with a fixed cost of `fixedTokens` in a window of `windowTokens`, with the default
  /// target.
  private static func fit(
    window windowTokens: Int, fixed fixedTokens: Int, defaultAgent: Bool = true, model: String = model
  ) -> ContextFit {
    ContextFit(
      model: model, windowTokens: windowTokens, fixedTokens: fixedTokens,
      targetTokens: windowTokens / 2, usesDefaultAgent: defaultAgent)
  }

  /// A counter that refuses a transcript with no prompt, as the chat template of a model does
  /// ("No user query found in messages"), and else counts one token for each character.
  private struct PromptRequiringCounter: TokenCounter {
    /// The error of a transcript with no prompt.
    struct NoPrompt: Error {}

    func count(_ text: String) -> Int { text.count }

    func count(_ transcript: Transcript) throws -> Int {
      let hasPrompt = transcript.contains { entry in
        if case .prompt = entry { return true }
        return false
      }
      guard hasPrompt else { throw NoPrompt() }
      return try CharacterCountTokenCounter().count(transcript)
    }

    func prefix(of text: String, tokens limit: Int) -> String { String(text.prefix(max(limit, 0))) }
  }

  // MARK: - The measure

  /// The fixed cost is the count of the instructions entry, and the messages of the session are
  /// not in it.
  @Test func theFixedCostIsTheInstructionsEntry() throws {
    let transcript = Transcript(entries: [
      Self.instructions(Self.instructionsText), Self.prompt("A long prompt of the user."),
    ])

    let fit = try ContextFit(
      measuring: transcript, with: CharacterCountTokenCounter(), model: Self.model, windowTokens: Self.largeWindow,
      compaction: Self.compaction, usesDefaultAgent: true)

    #expect(fit.fixedTokens == Self.instructionsText.count)
    #expect(fit.windowTokens == Self.largeWindow)
    #expect(fit.targetTokens == Self.largeWindow / 2)
  }

  /// The target follows the compaction settings of the session.
  @Test func theTargetFollowsTheCompactionSettings() throws {
    var compaction = CompactionConfiguration()
    compaction.target = 0.25

    let fit = try ContextFit(
      measuring: Transcript(entries: [Self.instructions(Self.instructionsText)]),
      with: CharacterCountTokenCounter(), model: Self.model, windowTokens: Self.largeWindow, compaction: compaction,
      usesDefaultAgent: true)

    #expect(fit.targetTokens == Self.largeWindow / 4)
  }

  /// A session whose tools changed has more than one instructions entry. The last one holds the
  /// instructions of now.
  @Test func theLastInstructionsEntryIsMeasured() throws {
    let transcript = Transcript(entries: [
      Self.instructions("old"), Self.prompt("A prompt."), Self.instructions(Self.instructionsText),
    ])

    let fit = try ContextFit(
      measuring: transcript, with: CharacterCountTokenCounter(), model: Self.model, windowTokens: Self.largeWindow,
      compaction: Self.compaction, usesDefaultAgent: true)

    #expect(fit.fixedTokens == Self.instructionsText.count)
  }

  /// A transcript with no instructions entry has no fixed cost.
  @Test func aTranscriptWithNoInstructionsHasNoFixedCost() throws {
    let fit = try ContextFit(
      measuring: Transcript(entries: [Self.prompt("A prompt.")]), with: CharacterCountTokenCounter(),
      model: Self.model, windowTokens: Self.largeWindow, compaction: Self.compaction, usesDefaultAgent: true)

    #expect(fit.fixedTokens == 0)
    #expect(fit.notice == nil)
  }

  /// A chat template can refuse a transcript with no user message. The measure of a new session,
  /// which has no prompt yet, still gives the count of the instructions.
  @Test func theMeasureCountsANewSessionWithACounterThatNeedsAPrompt() throws {
    let fit = try ContextFit(
      measuring: Transcript(entries: [Self.instructions(Self.instructionsText)]),
      with: PromptRequiringCounter(), model: Self.model, windowTokens: Self.largeWindow, compaction: Self.compaction,
      usesDefaultAgent: true)

    #expect(fit.fixedTokens == Self.instructionsText.count)
  }

  // MARK: - The two conditions

  /// A large window that holds the agent needs no change, and gives no notice.
  @Test func aLargeWindowGivesNoNotice() {
    let fit = Self.fit(window: Self.largeWindow, fixed: 19_400)

    #expect(!fit.needsAChange)
    #expect(fit.notice == nil)
  }

  /// A fixed cost of the target or more leaves no room to compact, in a window of each size and
  /// for each agent.
  @Test(arguments: [true, false])
  func aFixedCostOfTheTargetLeavesNoRoomToCompact(defaultAgent: Bool) {
    let atTheTarget = Self.fit(window: Self.largeWindow, fixed: Self.largeWindow / 2, defaultAgent: defaultAgent)
    let underTheTarget = Self.fit(
      window: Self.largeWindow, fixed: Self.largeWindow / 2 - 1, defaultAgent: defaultAgent)

    #expect(atTheTarget.leavesNoRoomToCompact)
    #expect(atTheTarget.notice != nil)
    #expect(!underTheTarget.leavesNoRoomToCompact)
    #expect(underTheTarget.notice == nil)
  }

  /// The default agent needs a window of 64,000 tokens: a window of one token less gives the
  /// notice, also when the agent fits the target.
  @Test func theDefaultAgentNeedsTheMinimumWindow() {
    let minimum = ContextFit.minimumDefaultAgentWindowTokens
    let under = Self.fit(window: minimum - 1, fixed: 1_000)
    let atTheMinimum = Self.fit(window: minimum, fixed: 1_000)

    #expect(minimum == 64_000)
    #expect(under.windowIsUnderTheMinimum)
    #expect(under.notice != nil)
    #expect(!atTheMinimum.windowIsUnderTheMinimum)
    #expect(atTheMinimum.notice == nil)
  }

  /// The minimum window is the rule of the default agent only. An agent of the user in a small
  /// window gets the notice only when it leaves no room to compact.
  @Test func anotherAgentInASmallWindowGivesNoNoticeWhenItFits() {
    let fit = Self.fit(window: Self.smallWindow, fixed: 1_000, defaultAgent: false)

    #expect(!fit.windowIsUnderTheMinimum)
    #expect(fit.notice == nil)
  }

  // MARK: - The texts

  /// The notice of an agent that leaves no room to compact states the window, what the agent
  /// needs, the target, the consequence and what to change.
  @Test func theNoticeOfNoRoomStatesTheNumbersAndTheAdvice() throws {
    let notice = try #require(Self.fit(window: Self.smallWindow, fixed: 19_400).notice)

    #expect(notice.severity == .warning)
    #expect(notice.title == "The context window of this model is too small for this agent.")
    #expect(
      notice.description
        == "The model has a context window of 32,768 tokens. "
        + "The agent needs 19,400 tokens before your first word, "
        + "for its instructions, its skills and its tools. "
        + "A compaction must bring the context down to 16,384 tokens, and the agent alone needs more. "
        + "So the session cannot compact, and a long task stops when the window is full. "
        + "Choose a model with a context window of 64,000 tokens or more, "
        + "or use an agent with fewer skills and tools.")
  }

  /// The notice of a window under the minimum, with an agent that fits the target, states the
  /// window, what the agent needs, the minimum and what to change. It does not say that the
  /// session cannot compact.
  @Test func theNoticeOfASmallWindowStatesTheMinimum() throws {
    let notice = try #require(Self.fit(window: Self.smallWindow, fixed: 8_800).notice)

    #expect(
      notice.description
        == "The model has a context window of 32,768 tokens. "
        + "The agent needs 8,800 tokens before your first word, "
        + "for its instructions, its skills and its tools. "
        + "This agent is made for a window of 64,000 tokens or more. A long task has little room. "
        + "Choose a model with a context window of 64,000 tokens or more, "
        + "or use an agent with fewer skills and tools.")
  }

  /// The `_meta` of the notice names its kind and holds each number, so a client can show them
  /// in its own words.
  @Test func theMetaOfTheNoticeHoldsTheNumbers() throws {
    let notice = try #require(Self.fit(window: Self.smallWindow, fixed: 19_400).notice)

    #expect(
      notice.meta
        == .object([
          "kind": .string("contextWindow"), "model": .string(Self.model), "windowTokens": .number(32_768),
          "fixedTokens": .number(19_400), "targetTokens": .number(16_384),
          "minimumWindowTokens": .number(64_000),
        ]))
  }

  // MARK: - One notice for each model

  /// The key of a notice is its model and its window: the same model in the same window gives
  /// the same key, whatever the agent needs, and another model or another window gives another.
  @Test func theKeyOfANoticeIsItsModelAndItsWindow() {
    let fit = Self.fit(window: Self.smallWindow, fixed: 19_400)

    #expect(fit.noticeKey == Self.fit(window: Self.smallWindow, fixed: 8_800).noticeKey)
    #expect(fit.noticeKey != Self.fit(window: Self.smallWindow, fixed: 19_400, model: "another/Model").noticeKey)
    #expect(fit.noticeKey != Self.fit(window: Self.smallWindow - 1, fixed: 19_400).noticeKey)
  }

  /// The key of a notice that a history holds is the key of the fit that made the notice. No
  /// other update has a key.
  @Test func theKeyOfAKeptNoticeIsTheKeyOfItsFit() throws {
    let fit = Self.fit(window: Self.smallWindow, fixed: 19_400)
    let notice = try #require(fit.notice)
    let other = Notice(severity: .info, title: "Another notice.", meta: .object(["kind": .string("other")]))

    #expect(ContextFit.noticeKey(in: .notice(notice)) == fit.noticeKey)
    #expect(ContextFit.noticeKey(in: .notice(other)) == nil)
    #expect(ContextFit.noticeKey(in: .usageUpdate(UsageUpdate(size: 10, used: 1))) == nil)
  }

  // MARK: - The error of a compaction that cannot make room

  /// The result of a compaction whose target left no room, with the negative room that Router
  /// gives.
  private static let noRoomResult = CompactionResult(
    id: "compaction", summary: nil, tokensBefore: 29_289, tokensAfter: 29_289, stagesApplied: [],
    shortfall: .targetLeavesNoRoomForSummary(allowedSummaryTokens: -12_644))

  /// With the measure of the window, the error states the same numbers and the same advice as
  /// the notice of the start, and not the negative room.
  @Test func theErrorOfNoRoomStatesTheNumbersAndTheAdvice() {
    let text = CompactionReporter.shortfallText(
      of: Self.noRoomResult, fit: Self.fit(window: Self.smallWindow, fixed: 19_400))

    #expect(
      text
        == "The session was not compacted. "
        + "The model has a context window of 32,768 tokens. "
        + "The agent needs 19,400 tokens before your first word, "
        + "for its instructions, its skills and its tools. "
        + "A compaction must bring the context down to 16,384 tokens, and the agent alone needs more. "
        + "So the session cannot compact, and a long task stops when the window is full. "
        + "Choose a model with a context window of 64,000 tokens or more, "
        + "or use an agent with fewer skills and tools.\ntokens: 29289")
  }

  /// An agent that fits the target can still leave no room, when the tool results that the
  /// compaction keeps fill the rest. The error says so, with the numbers and the advice.
  @Test func theErrorOfKeptToolResultsNamesThem() {
    let text = CompactionReporter.shortfallText(
      of: Self.noRoomResult, fit: Self.fit(window: Self.largeWindow, fixed: 19_400))

    #expect(
      text
        == "The session was not compacted. "
        + "The model has a context window of 131,072 tokens. "
        + "The agent needs 19,400 tokens before your first word, "
        + "for its instructions, its skills and its tools. "
        + "A compaction must bring the context down to 65,536 tokens, "
        + "and the tool results that the session keeps fill the rest. "
        + "Choose a model with a context window of 64,000 tokens or more, "
        + "or use an agent with fewer skills and tools.\ntokens: 29289")
  }

  /// With no measure of the window, the error states what fills the target and what to change,
  /// and no token count but the size of the context.
  @Test func theErrorWithNoMeasureStatesNoNegativeCount() {
    let text = CompactionReporter.shortfallText(of: Self.noRoomResult)

    #expect(
      text
        == "The session was not compacted. "
        + "The instructions, the tools and the tool results that the session keeps fill the size "
        + "that a compaction leaves. "
        + "Choose a model with a context window of 64,000 tokens or more, "
        + "or use an agent with fewer skills and tools.\ntokens: 29289")
  }

  /// No form of the error of a target that left no room states the negative room.
  @Test func noErrorOfNoRoomStatesTheNegativeRoom() {
    let fits: [ContextFit?] = [
      nil, Self.fit(window: Self.smallWindow, fixed: 19_400), Self.fit(window: Self.largeWindow, fixed: 19_400),
    ]

    for fit in fits {
      let text = CompactionReporter.shortfallText(of: Self.noRoomResult, fit: fit)
      #expect(!text.contains("-"))
      #expect(!text.contains("12644"))
      #expect(!text.contains("12,644"))
    }
  }

  /// Each other shortfall keeps its text: one sentence after a colon.
  @Test func theOtherShortfallsKeepTheirText() {
    let result = CompactionResult(
      id: "compaction", summary: nil, tokensBefore: 900, tokensAfter: 900, stagesApplied: [],
      shortfall: .inputFillsSummarizerWindow(inputTokens: 5_000, windowTokens: 4_000))

    #expect(
      CompactionReporter.shortfallText(of: result, fit: Self.fit(window: Self.smallWindow, fixed: 19_400))
        == "The session was not compacted: the text to summarize (5000 tokens) does not fit the window "
        + "of any summarizer (4000 tokens).\ntokens: 900")
  }
}
