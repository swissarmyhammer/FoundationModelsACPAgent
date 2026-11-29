import Foundation
import FoundationModelsACP
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The generation facts of one turn (task ^kv57f15): the sums of the
/// `generationCall` reports of the turn, and the `_meta` value
/// `"sah/turnUsage"` that the end of the turn sends.
///
/// The numbers come from the contract of the client: two calls that give
/// 1834 input tokens, 1200 cached tokens, 412 output tokens, a first token at
/// 640 ms, 9120 ms of decode, and a turn of 10380 ms.
@Suite struct TurnUsageTests {
  // MARK: - Constants

  /// The model repo of the slot in use.
  private static let modelRepo = "mlx-community/Qwen3.8-27B-8bit"

  /// The slot name of the turn.
  private static let slotName = "standard"

  /// The reasoning effort level of the session.
  private static let effortLevel = "xhigh"

  /// The wall time of the turn, in milliseconds.
  private static let turnMilliseconds = 10_380

  /// The time to the first token of the streamed call, in milliseconds.
  private static let firstTokenMilliseconds = 640

  /// The time to the first token of a later streamed call, in milliseconds.
  private static let laterFirstTokenMilliseconds = 55

  /// The decode time of the streamed call, in milliseconds.
  private static let decodeMilliseconds = 9_120

  /// The fed tokens of the buffered call.
  private static let bufferedTokensIn = 1_400

  /// The cached part of the fed tokens of the buffered call.
  private static let bufferedTokensCached = 1_200

  /// The generated tokens of the buffered call.
  private static let bufferedTokensOut = 12

  /// The whole time of the buffered call, in milliseconds.
  private static let bufferedMilliseconds = 300

  /// The fed tokens of a streamed call.
  private static let streamedTokensIn = 434

  /// The generated tokens of a streamed call.
  private static let streamedTokensOut = 400

  /// The context fill of each call. The sums of the turn do not read it.
  private static let callFill = 0.1

  /// The contract JSON of the `_meta` of the end of the turn.
  private static let contractJSON = """
    {"sah/turnUsage": {"model": "mlx-community/Qwen3.8-27B-8bit", "slot": "standard", \
    "effort": "xhigh", "inputTokens": 1834, "cachedTokens": 1200, "outputTokens": 412, \
    "firstTokenMs": 640, "decodeMs": 9120, "durationMs": 10380}}
    """

  // MARK: - Fixtures

  /// The facts of the model of the contract.
  private static let contractModel = TurnModel(
    model: modelRepo, slot: slotName, effort: effortLevel)

  /// A buffered call: a cache count, and no first token, because the call
  /// sent its output as one event.
  private static let bufferedCall = GenerationCallUsage(
    tokensIn: bufferedTokensIn, tokensOut: bufferedTokensOut, finishReason: .completed,
    entryKind: .toolCall, contextFill: callFill, tokensCached: bufferedTokensCached,
    outputBuffered: true, callDuration: .milliseconds(bufferedMilliseconds))

  /// Makes a streamed call with no cache count.
  ///
  /// - Parameter firstToken: The time to the first token of the call, in
  ///   milliseconds.
  /// - Returns: The usage of the call.
  private static func makeStreamedCall(firstToken: Int = firstTokenMilliseconds)
    -> GenerationCallUsage
  {
    GenerationCallUsage(
      tokensIn: streamedTokensIn, tokensOut: streamedTokensOut, finishReason: .completed,
      entryKind: .text, contextFill: callFill, timeToFirstToken: .milliseconds(firstToken),
      decodeTime: .milliseconds(decodeMilliseconds),
      callDuration: .milliseconds(firstToken + decodeMilliseconds))
  }

  /// Sums `calls` in order.
  ///
  /// - Parameter calls: The usage reports of the turn.
  /// - Returns: The sums of the turn.
  private static func makeUsage(_ calls: [GenerationCallUsage]) -> TurnUsage {
    var usage = TurnUsage()
    for call in calls {
      usage.record(call)
    }
    return usage
  }

  /// The members of the inner `"sah/turnUsage"` object of `usage`.
  ///
  /// - Parameters:
  ///   - usage: The sums of the turn.
  ///   - model: The facts of the model of the turn.
  /// - Returns: The members of the object.
  /// - Throws: When the value is not an object with the key.
  private static func members(
    of usage: TurnUsage, model: TurnModel = contractModel
  ) throws -> [String: FoundationModelsACP.JSONValue] {
    let meta = usage.meta(of: model, duration: .milliseconds(turnMilliseconds))
    return try #require(jsonObject(of: jsonObject(of: meta)?[TurnUsage.metaKey]))
  }

  // MARK: - The sums

  /// The sums of a buffered call and a streamed call decode back to the
  /// contract JSON.
  @Test func theSumsOfTwoCallsDecodeToTheContractJSON() throws {
    let usage = Self.makeUsage([Self.bufferedCall, Self.makeStreamedCall()])
    let encoded = try JSONEncoder().encode(
      usage.meta(of: Self.contractModel, duration: .milliseconds(Self.turnMilliseconds)))
    let contract = try JSONDecoder().decode(
      FoundationModelsACP.JSONValue.self, from: Data(Self.contractJSON.utf8))

    #expect(try JSONDecoder().decode(FoundationModelsACP.JSONValue.self, from: encoded) == contract)
  }

  /// The first token time is that of the first call that has one, not a
  /// sum and not that of a later call.
  @Test func theFirstTokenTimeIsThatOfTheFirstCallThatHasOne() throws {
    let usage = Self.makeUsage([
      Self.bufferedCall, Self.makeStreamedCall(),
      Self.makeStreamedCall(firstToken: Self.laterFirstTokenMilliseconds),
    ])

    #expect(
      try Self.members(of: usage)["firstTokenMs"]
        == .number(Double(Self.firstTokenMilliseconds)))
  }

  // MARK: - The unknown fields

  /// A turn whose calls report no cache count has no `cachedTokens`.
  @Test func aTurnWithNoCacheCountHasNoCachedTokens() throws {
    let usage = Self.makeUsage([Self.makeStreamedCall()])

    #expect(try Self.members(of: usage)["cachedTokens"] == nil)
  }

  /// A turn whose calls are all buffered has no first token time and no
  /// decode time.
  @Test func aBufferedTurnHasNoTimesOfTheCalls() throws {
    let usage = Self.makeUsage([Self.bufferedCall])
    let members = try Self.members(of: usage)

    #expect(members["firstTokenMs"] == nil && members["decodeMs"] == nil)
  }

  /// A turn with no call report and no model facts has only its wall time.
  @Test func aTurnWithNoCallAndNoModelHasOnlyItsDuration() throws {
    let members = try Self.members(of: TurnUsage(), model: TurnModel())

    #expect(Set(members.keys) == ["durationMs"])
  }

  /// A model with no reasoning effort levels gives no `effort`.
  @Test func aModelWithNoLevelsHasNoEffort() throws {
    let model = TurnModel(model: Self.modelRepo, slot: Self.slotName, effort: nil)
    let usage = Self.makeUsage([Self.makeStreamedCall()])

    #expect(try Self.members(of: usage, model: model)["effort"] == nil)
  }

  /// A turn with no known wall time has no `durationMs`.
  @Test func aTurnWithNoDurationHasNoDurationMs() throws {
    let meta = TurnUsage().meta(of: Self.contractModel, duration: nil)
    let members = try #require(jsonObject(of: jsonObject(of: meta)?[TurnUsage.metaKey]))

    #expect(members["durationMs"] == nil)
  }
}
