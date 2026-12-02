import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The projector puts the token count of each part of the context on the
/// `usage_update` of a prompt and of a run (Testudo D228), under
/// `_meta.sah.contextBreakdown`. The `usage_update` of a compaction has no
/// breakdown.
@Suite struct ContextBreakdownProjectionTests {
  // MARK: - Constants

  /// The context window of the session, in tokens.
  private static let windowTokens = 1_000

  /// The fed tokens of the one generation call.
  private static let callTokensIn = 300

  /// The generated tokens of the one generation call.
  private static let callTokensOut = 50

  /// The text of the one prompt of the measured transcript.
  private static let promptText = "MEASURED-PROMPT"

  /// The context before the fold of the compaction, in tokens.
  private static let tokensBeforeFold = 900

  /// The context after the fold of the compaction, in tokens.
  private static let tokensAfterFold = 200

  // MARK: - Fixtures

  /// The context that the one call leaves: the `used` of the meter.
  private static var usedTokens: Int {
    callTokensIn + callTokensOut
  }

  /// The known count of each part of the breakdown of ``measure``, in the
  /// order of the wire: systemPrompt, toolDefinitions, agentInstructions,
  /// messages, toolCalls, toolOutput, other.
  ///
  /// The measured transcript holds only the one prompt. Thus `messages` is
  /// the length of the prompt text, each other measured part is zero, and
  /// `other` is `used` minus `messages`. `other` is the remainder, so a
  /// check of the sum alone is always true: a test must also check these
  /// counts.
  private static var expectedTokens: [Double] {
    let messages = Double(promptText.count)
    return [0, 0, 0, messages, 0, 0, Double(usedTokens) - messages]
  }

  /// The events of one submission: the report of its one generation call
  /// and its end.
  private static var submission: [SessionEvent] {
    let fill = Double(usedTokens) / Double(windowTokens)
    return [
      .generationCall(
        GenerationCallUsage(
          tokensIn: callTokensIn, tokensOut: callTokensOut, finishReason: .completed,
          entryKind: .text, contextFill: fill)),
      makeSubmissionEnded(
        TokenUsage(tokensIn: callTokensIn, tokensOut: callTokensOut, contextFill: fill)),
    ]
  }

  /// The measure of a transcript of one prompt, with one token for each
  /// character.
  private static let measure: @Sendable () async -> ContextBreakdown? = {
    let transcript = Transcript(entries: [
      .prompt(
        Transcript.Prompt(segments: [.text(Transcript.TextSegment(content: promptText))]))
    ])
    return try? ContextBreakdown(
      measuring: transcript, agentSections: [], with: CharacterCountTokenCounter())
  }

  /// Drives one prompt of `events` through a projector with `measure`.
  ///
  /// - Parameters:
  ///   - events: The events of the prompt, in order.
  ///   - measure: The measure of the parts of the context.
  /// - Returns: The usage updates that the prompt sent, in order.
  private static func usageUpdates(
    of events: [SessionEvent],
    measure: @escaping @Sendable () async -> ContextBreakdown? = measure
  ) async -> [UsageUpdate] {
    let (execution, recorder) = makeSinkedExecution()
    var measured = execution
    measured.contextBreakdown = measure
    await measured.drive(events: makeEventStream(events))
    return await recorder.updates.compactMap(usageReport(of:))
  }

  /// Runs a session that has no prompt, as the run of a child does, and
  /// ends it as the end of a run does.
  ///
  /// - Parameter events: The events of the session, in order.
  /// - Returns: The usage updates that the run sent, in order.
  private static func usageUpdatesOfARun(_ events: [SessionEvent]) async -> [UsageUpdate] {
    let recorder = SinkRecorder()
    let projector = SessionProjector(
      sessionId: SessionId(rawValue: syntheticSessionIdValue), modelName: syntheticModelName,
      send: { update in await recorder.append(update) }, relay: nil,
      runCallJoins: RunCallJoinTable(), contextBreakdown: measure)
    let (outputs, input) = AsyncStream.makeStream(of: SessionOutput.self)
    let source = SessionProjector.Source(id: ULID.generate(), session: nil)
    await projector.attach(outputs, from: source)
    let origin = Origin.mail([MailID()])
    for event in events {
      input.yield(SessionOutput(origin: origin, event: event))
    }
    input.finish()
    await projector.end(with: IdleStateUpdate(stopReason: .endTurn))
    await projector.stop(after: [source.id])
    return await recorder.updates.compactMap(usageReport(of:))
  }

  /// The `tokens` of each item of the breakdown of `usage`.
  ///
  /// - Parameter usage: The usage update.
  /// - Returns: The tokens in order, or `nil` when the update has no
  ///   breakdown.
  private static func breakdownTokens(of usage: UsageUpdate) -> [Double]? {
    let namespace = jsonObject(of: usage.meta)?[ContextBreakdown.namespaceKey]
    guard case .array(let items) = jsonObject(of: namespace)?[ContextBreakdown.fieldKey] else {
      return nil
    }
    return items.compactMap { item in
      guard case .number(let tokens) = jsonObject(of: item)?["tokens"] else { return nil }
      return tokens
    }
  }

  // MARK: - The prompt

  /// The breakdown of a prompt gives each part its known count
  /// (``expectedTokens``), and the parts add up to its `used`.
  @Test func thePartsOfThePromptBreakdownHaveTheirCountsAndAddUpToUsed() async throws {
    let usage = try #require(await Self.usageUpdates(of: Self.submission).first)
    let tokens = try #require(Self.breakdownTokens(of: usage))

    #expect(tokens == Self.expectedTokens)
    #expect(tokens.reduce(0, +) == Double(usage.used))
  }

  /// A measure that gives no breakdown, as a count that throws, leaves the
  /// usage update of the prompt with no `_meta`.
  @Test func noBreakdownLeavesThePromptUsageUpdateWithNoMeta() async throws {
    let usage = try #require(
      await Self.usageUpdates(of: Self.submission, measure: { nil }).first)

    #expect(usage.meta == nil)
  }

  // MARK: - The compaction

  /// The usage update of a compaction has no breakdown.
  @Test func theCompactionUsageUpdateHasNoBreakdown() async throws {
    let fold = CompactionResult(
      summary: nil, tokensBefore: Self.tokensBeforeFold, tokensAfter: Self.tokensAfterFold,
      stagesApplied: ["fold"])
    let usage = try #require(await Self.usageUpdates(of: [.compaction(fold)]).first)

    #expect(usage.meta == nil)
  }

  // MARK: - The run

  /// The breakdown of a run with no prompt gives each part its known
  /// count, and the parts add up to its `used`.
  @Test func thePartsOfTheRunBreakdownHaveTheirCountsAndAddUpToUsed() async throws {
    let usage = try #require(await Self.usageUpdatesOfARun(Self.submission).first)
    let tokens = try #require(Self.breakdownTokens(of: usage))

    #expect(tokens == Self.expectedTokens)
    #expect(tokens.reduce(0, +) == Double(usage.used))
  }
}
