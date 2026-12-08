import Foundation
import FoundationModelsMetadataRegistry

@testable import FoundationModelsACPAgent

extension TranscriptSearchIndex {
  /// The hits that the searcher of the index gives for a query, in the order of the search,
  /// with the default query of the catalog and no access rule. The tests of the items read the
  /// searcher here, apart from the pages of a session search.
  ///
  /// - Parameter text: The text of the query.
  /// - Returns: The hits, one for each item of the catalog at most.
  /// - Throws: The refusal of a query that does not parse, or an error of the searcher.
  func hits(for text: String) async throws -> [SearchHit<TranscriptSearchItem>] {
    let query = try SearchQuery(parsing: text, timeZone: .gmt)
    let limit = await catalog.count
    return try await loadedSearcher().search(query: query, limit: limit, snippet: nil).hits
  }

  /// The ids of the hits of ``hits(for:)``, in order.
  ///
  /// - Parameter text: The text of the query.
  /// - Returns: The ids.
  /// - Throws: What ``hits(for:)`` throws.
  func hitIDs(for text: String) async throws -> [String] {
    try await hits(for: text).map(\.id)
  }
}
