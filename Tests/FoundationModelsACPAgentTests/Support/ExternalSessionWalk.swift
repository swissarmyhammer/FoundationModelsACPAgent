import FoundationModelsExtras

@testable import FoundationModelsACPAgent

/// Reads each page of a query of the external sessions with its cursor, as a client does, in
/// place of one page whose size comes from the size of a fixture.
enum ExternalSessionWalk {
  /// The most pages that a walk reads: the pages that `count` sessions need, and one more. A walk
  /// that reads more pages has a cursor defect, and the bound stops a walk that does not end.
  ///
  /// - Parameters:
  ///   - count: The number of the sessions that the query gives.
  ///   - pageSize: The size of a page.
  /// - Returns: The bound.
  static func maximumPages(count: Int, pageSize: Int) -> Int {
    (count + pageSize - 1) / pageSize + 1
  }

  /// Reads each page of a query, from the first page to the page with no next cursor, or to the
  /// bound of ``maximumPages(count:pageSize:)``.
  ///
  /// - Parameters:
  ///   - query: The query of the first page. Its `limit` is the page size, or `nil` for
  ///     `ListPaging.defaultSize`.
  ///   - count: The number of the sessions that the fixture gives to the query, for the bound.
  ///   - page: Reads one page, for example `index.externalSessions`.
  /// - Returns: The sessions of each page, in the order of the pages.
  /// - Throws: The error of a page.
  static func sessions(
    of query: ExternalSessionQuery, count: Int,
    page: (ExternalSessionQuery) async throws -> ExternalSessionPage
  ) async throws -> [ExternalSessionSummary] {
    let bound = maximumPages(count: count, pageSize: query.limit ?? ListPaging.defaultSize)
    var sessions: [ExternalSessionSummary] = []
    var query = query
    var pageCount = 0
    repeat {
      let next = try await page(query)
      sessions += next.sessions
      query.cursor = next.nextCursor
      pageCount += 1
    } while query.cursor != nil && pageCount < bound
    return sessions
  }
}
