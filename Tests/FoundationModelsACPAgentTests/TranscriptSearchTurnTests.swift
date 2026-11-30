import Foundation
import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent

/// The title of a tool call in the chunks of a turn (Testudo Q71, ^2nhwqqh): a host gives the
/// title of a tool call and no tool output, so each chunk of a tool call must give its title.
@Suite struct TranscriptSearchTurnTests {
  // MARK: - Constants

  /// The session of the turns.
  private static let sessionId = SessionId(rawValue: "01KAXN6R4M8ZJ0C2W3Q5T7V9YB")

  /// The title of the tool call.
  private static let toolTitle = "Search the web for Monday stocks"

  /// The number of output lines of the tool call. The lines are longer than two maximum chunk
  /// lengths and shorter than three, so the chunker cuts the tool call into three pieces.
  private static let outputLineCount = 120

  /// The number of pieces that the chunker makes from the tool call.
  private static let expectedPieceCount = 3

  // MARK: - Fixtures

  /// The chunks of one session: a prompt, then a tool call with a long output.
  ///
  /// - Returns: The chunks, in the order of the transcript.
  private static func chunks() throws -> [SessionSearchChunk] {
    let output = (1...outputLineCount).map { "Line \($0) of the web search output." }
      .joined(separator: "\n")
    let updates = [
      #"{"sessionUpdate":"user_message_chunk","messageId":"m1","content":{"type":"text","text":"Find the stocks."}}"#,
      #"{"sessionUpdate":"tool_call_update","toolCallId":"c1","title":\#(try json(toolTitle)),"status":"completed","content":[{"type":"content","content":{"type":"text","text":\#(try json(output))}}]}"#,
    ]
    let decoded = try updates.map {
      try JSONDecoder().decode(SessionUpdate.self, from: Data($0.utf8))
    }
    return SessionSearchChunker.chunks(of: SessionMergeEngine(replaying: decoded).entries)
  }

  /// A text as a JSON string literal.
  ///
  /// - Parameter text: The text.
  /// - Returns: The JSON string literal of the text.
  private static func json(_ text: String) throws -> String {
    String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
  }

  /// The chunks of the one turn of ``chunks()`` that have the kind `tool`.
  ///
  /// - Returns: The tool chunks of the turn.
  private static func toolChunks() throws -> [TranscriptSearchTurn.Chunk] {
    let turns = TranscriptSearchTurn.turns(of: sessionId, chunks: try chunks())
    return turns.flatMap(\.chunks).filter { $0.kind == .tool }
  }

  // MARK: - Tests

  @Test func aToolCallInThreePiecesGivesThreeChunks() throws {
    #expect(try Self.toolChunks().count == Self.expectedPieceCount)
  }

  @Test func eachPieceOfAToolCallHasTheTitle() throws {
    let titles: [String?] = try Self.toolChunks().map(\.title)
    let expected: [String?] = Array(repeating: Self.toolTitle, count: Self.expectedPieceCount)
    #expect(titles == expected)
  }

  @Test func aChunkOfAnotherKindHasNoTitle() throws {
    let turns = TranscriptSearchTurn.turns(of: Self.sessionId, chunks: try Self.chunks())
    let userChunks = turns.flatMap(\.chunks).filter { $0.kind == .user }
    let titles: [String?] = userChunks.map(\.title)
    #expect(titles == [nil])
  }
}
