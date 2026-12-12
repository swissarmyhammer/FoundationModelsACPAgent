import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRouter

// The messages of a transcript for `read session` of the `sessions` tool.
//
// A message is one entry of the history. The number of a message is the number that
// `SessionEntry.messageNumbers(of:)` gives, with all entries of the history, and the search index
// gives the same number to its hits. The history is the one that an export reads
// (``RoutedACPAgent/transcriptHistory(of:)``), and it is the one that the search reconcile reads:
// one function reads a recorded history (``RecordedHistory``). So a read and a search hit name a
// message with the same number and the same entry id.

extension SessionMergeEngine {
  /// The messages of this history, in the order of their numbers, with the full text.
  ///
  /// The text, the author, the title and the date of a message come from its search chunk
  /// (``searchChunks``), so a read shows the text that the search finds. A compaction has no chunk:
  /// its message has the text of its summary. An entry with no text, and a private record of the
  /// agent (an unknown entry), give no message. Thus the numbers can have gaps, as the numbers of
  /// the chunks have.
  var transcriptMessages: [SessionTranscriptMessage] {
    let chunks = Dictionary(uniqueKeysWithValues: searchChunks.map { ($0.number, $0) })
    let numbers = SessionEntry.messageNumbers(of: entries)
    let dates = recordedEntryDates
    var messages: [SessionTranscriptMessage] = []
    for (entry, number) in zip(entries, numbers) {
      guard let number else { continue }
      if let chunk = chunks[number] {
        messages.append(
          SessionTranscriptMessage(
            number: number, entryID: chunk.id.searchHitID,
            kind: SessionTranscriptMessage.Kind(rawValue: chunk.kind.rawValue) ?? .message,
            author: chunk.author, date: chunk.date, title: chunk.title.isEmpty ? nil : chunk.title,
            text: chunk.text))
      } else if case .compaction(let compaction) = entry.kind {
        let text = compaction.summary.compactMap { block -> String? in
          if case .text(let text) = block { return text.text }
          return nil
        }.joined(separator: "\n")
        messages.append(
          SessionTranscriptMessage(
            number: number, entryID: entry.id.searchHitID, kind: .compaction, author: nil,
            date: dates[entry.id], title: nil, text: text))
      }
    }
    return messages
  }
}

/// The source of the messages of the transcripts of the sessions of an agent. The agent gives one
/// to the `sessions` tool of each session and to the one `sessions` endpoint of the session
/// directory.
///
/// The source holds the agent weakly, as ``AgentTranscriptExporter`` does. The agent cannot count
/// the messages of a session of another agent, so ``messages(ofExternal:)`` gives `nil`.
final class AgentTranscriptMessageSource: SessionTranscriptMessageSource, Sendable {
  /// The agent whose sessions the source reads. Weak, to break the cycle agent → directory →
  /// endpoint → source → agent.
  private weak let agent: RoutedACPAgent?

  /// Makes the source of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  /// The messages of a session of this agent.
  ///
  /// - Parameter session: The id of the session.
  /// - Returns: Each message, the thoughts too, in the order of their numbers.
  /// - Throws: ``SessionTranscriptExportError/noHistory`` when the agent is gone or has no history
  ///   of the session, or the error of a read of the history.
  func messages(of session: ULID) async throws -> [SessionTranscriptMessage] {
    guard let agent else {
      throw SessionTranscriptExportError.noHistory
    }
    return try await agent.transcriptHistory(of: session).transcriptMessages
  }
}
