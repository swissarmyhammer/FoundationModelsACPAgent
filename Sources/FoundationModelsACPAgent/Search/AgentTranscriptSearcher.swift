import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsMultitool

/// The searcher of the transcripts of the sessions of an agent (D207), for the `search sessions`
/// operation of the `sessions` tool and the `searchSessions` field of the `sessions` endpoint.
///
/// The searcher takes the query of the metadata registry (`SessionQuerySearcher`, ^zjbkcwk), so
/// Multitool never calls the method of the first port (`SessionTranscriptSearcher`). That port
/// has a query type of its own, which this package does not apply.
///
/// The searcher holds the agent weakly, as ``AgentTranscriptExporter`` does. The endpoint of the
/// directory holds the searcher, and the agent holds the directory. When the agent is gone, each
/// search gives an empty page.
final class AgentTranscriptSearcher: SessionQuerySearcher, Sendable {
  /// The agent whose transcripts the searcher searches. Weak, to break the cycle agent →
  /// directory → endpoint → searcher → agent. A `weak let` is set one time, in the initializer,
  /// and the agent is an actor. Thus the class is `Sendable` with no unchecked conformance.
  private weak let agent: RoutedACPAgent?

  /// Makes the searcher of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  /// One page of the sessions that match a request (``RoutedACPAgent/searchTranscripts(_:)``).
  ///
  /// - Parameter request: The request.
  /// - Returns: The page, or an empty page when the agent is gone.
  /// - Throws: The error of the session directory or of the search.
  func search(_ request: SessionQueryRequest) async throws -> SessionQueryPage {
    guard let agent else {
      return SessionQueryPage(
        sessions: [], externalSessions: [], nextCursor: nil, unavailableFolders: [],
        unknownKeys: [])
    }
    return try await agent.searchTranscripts(request)
  }

  /// The method of the first port. Multitool calls ``search(_:)-(SessionQueryRequest)`` of a
  /// `SessionQuerySearcher`, and never this method, so it only refuses.
  ///
  /// - Parameter request: The request of the first port.
  /// - Returns: Never.
  /// - Throws: ``TranscriptSearchPortError/firstPortRefused``.
  func search(_ request: SessionSearchRequest) async throws -> SessionSearchPage {
    throw TranscriptSearchPortError.firstPortRefused
  }
}

/// The error of a call of the first search port of Multitool.
enum TranscriptSearchPortError: Error, Equatable, CustomStringConvertible {
  /// The searcher takes only the query of the metadata registry.
  case firstPortRefused

  /// The corrective of the error.
  var description: String {
    switch self {
    case .firstPortRefused:
      """
      The transcript search takes only the query of the metadata registry \
      (SessionQuerySearcher). Give a SessionQueryRequest.
      """
    }
  }
}

extension RoutedACPAgent {
  /// One page of the sessions that match a request: the search of the transcript search index of
  /// the agent (``transcriptSearchIndex``) over the sessions that the session directory shows
  /// now, live and recorded.
  ///
  /// Each session of another agent on the page has the decoration of the list of the external
  /// sessions (``AgentSessionImporter/decorated(_:)``): the URL of its file in its root and its
  /// copies. The index stores no decoration, because a copy changes it after the index stores
  /// the item.
  ///
  /// - Parameter request: The request.
  /// - Returns: The page.
  /// - Throws: The error of the session directory or of the search.
  func searchTranscripts(_ request: SessionQueryRequest) async throws -> SessionQueryPage {
    let summaries = try await sessionDirectory.sessions(
      matching: SessionQuery(includesRecorded: true, limit: nil))
    var page = try await transcriptSearchIndex.search(
      request,
      shownSessions: Set(summaries.map { SessionId(rawValue: $0.id.description) }))
    let decorated = await sessionImporter.decorated(page.externalSessions.map(\.session))
    for (index, session) in decorated.enumerated() {
      page.externalSessions[index].session = session
    }
    return page
  }
}
