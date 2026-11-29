import Foundation
import FoundationModelsACP
import FoundationModelsRouter
import Testing

@testable import FoundationModelsACPAgent

/// The end of a turn sends the generation facts of the turn (task
/// ^kv57f15): one whole-message `agent_message` with the id of the last
/// agent message of the turn, no `content`, and `_meta["sah/turnUsage"]`,
/// before the `usage_update` of the turn.
///
/// The content is omitted, so the patch rules of the client keep the text
/// of the message. A chunk cannot carry the facts, because the client
/// appends only the content of a chunk.
@Suite struct TurnUsageProjectionTests {
  // MARK: - Constants

  /// The text of the agent message of the turn.
  private static let messageText = "Hello"

  /// The context window of the session, in tokens.
  private static let windowTokens = 262_144

  /// The fed tokens of the one generation call of the turn.
  private static let callTokensIn = 1_834

  /// The generated tokens of the one generation call of the turn.
  private static let callTokensOut = 412

  // MARK: - Fixtures

  /// The context fill of the one call of the turn.
  private static var callFill: Double {
    Double(callTokensIn + callTokensOut) / Double(windowTokens)
  }

  /// The events of a turn with text: the text, the record of the response
  /// entry, which closes the message, one generation call and the end of
  /// the submission.
  private static var textTurn: [SessionEvent] {
    [
      .textDelta(messageText),
      .entryRecorded(id: "entry-1", kind: .response),
      .generationCall(
        GenerationCallUsage(
          tokensIn: callTokensIn, tokensOut: callTokensOut, finishReason: .completed,
          entryKind: .text, contextFill: callFill)),
      makeSubmissionEnded(
        TokenUsage(
          tokensIn: callTokensIn, tokensOut: callTokensOut, contextFill: callFill,
          finishReason: .completed)),
    ]
  }

  /// The whole-message updates of `updates` that carry the turn usage key.
  ///
  /// - Parameter updates: The sent updates.
  /// - Returns: The messages, in send order.
  private static func turnUsageMessages(in updates: [SessionUpdate]) -> [AgentMessage] {
    updates.compactMap(agentMessageReplace(of:)).filter { message in
      jsonObject(of: patchValue(message.meta))?[TurnUsage.metaKey] != nil
    }
  }

  // MARK: - Tests

  /// A turn sends exactly one turn usage message.
  @Test func aTurnSendsOneTurnUsageMessage() async {
    let updates = await SyntheticPrompt.sentUpdates(Self.textTurn)

    #expect(Self.turnUsageMessages(in: updates).count == 1)
  }

  /// The turn usage message has the id of the last agent message of the
  /// turn, also after the record of the entry closed that message.
  @Test func theTurnUsageMessageHasTheIdOfTheLastAgentMessage() async throws {
    let updates = await SyntheticPrompt.sentUpdates(Self.textTurn)
    let chunk = try #require(updates.compactMap(agentMessageChunk(of:)).last)
    let message = try #require(Self.turnUsageMessages(in: updates).first)

    #expect(message.messageId == chunk.messageId)
  }

  /// On the wire, the turn usage message has no `content`, so the client
  /// keeps the text of the message.
  @Test func theTurnUsageMessageOmitsTheContentOnTheWire() async throws {
    let updates = await SyntheticPrompt.sentUpdates(Self.textTurn)
    let message = try #require(Self.turnUsageMessages(in: updates).first)
    let wire = try #require(try wireObject(of: .agentMessage(message)))

    #expect(wire.keys.contains("content") == false)
  }

  /// On the wire, the turn usage message has the key in its `_meta`.
  @Test func theTurnUsageMessageCarriesTheKeyOnTheWire() async throws {
    let updates = await SyntheticPrompt.sentUpdates(Self.textTurn)
    let message = try #require(Self.turnUsageMessages(in: updates).first)
    let wire = try #require(try wireObject(of: .agentMessage(message)))

    #expect(jsonObject(of: wire["_meta"])?[TurnUsage.metaKey] != nil)
  }

  /// The turn usage message goes out before the `usage_update` of the
  /// turn.
  @Test func theTurnUsageMessageComesBeforeTheUsageUpdate() async throws {
    let updates = await SyntheticPrompt.sentUpdates(Self.textTurn)
    let messageIndex = try #require(
      updates.firstIndex { !Self.turnUsageMessages(in: [$0]).isEmpty })
    let usageIndex = try #require(updates.firstIndex { usageReport(of: $0) != nil })

    #expect(messageIndex < usageIndex)
  }

  /// A turn with no agent text still sends one turn usage message, with a
  /// new message id.
  @Test func aTurnWithNoTextStillSendsOneTurnUsageMessage() async {
    let updates = await SyntheticPrompt.sentUpdates(Array(Self.textTurn.dropFirst()))

    #expect(Self.turnUsageMessages(in: updates).count == 1)
  }
}
