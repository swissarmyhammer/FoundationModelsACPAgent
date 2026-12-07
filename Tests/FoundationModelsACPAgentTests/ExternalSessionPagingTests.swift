import Testing

@testable import FoundationModelsACPAgent

/// The pages of an ordered list of rows (``ExternalSessionPaging``).
@Suite struct ExternalSessionPagingTests {
  /// The rows of each test.
  private static let rows = ["a", "b", "c", "d"]

  /// One call, and the page that it must give.
  struct Case: Sendable {
    /// The limit of the call.
    let limit: Int?

    /// The cursor of the call.
    let cursor: String?

    /// The rows of the page.
    let rows: [String]

    /// The cursor of the next page.
    let nextCursor: String?
  }

  /// No limit and `Int.max` give each row after the cursor. A small limit gives a page and the
  /// cursor of the next one.
  @Test(arguments: [
    Case(limit: nil, cursor: nil, rows: ["a", "b", "c", "d"], nextCursor: nil),
    Case(limit: nil, cursor: "1", rows: ["b", "c", "d"], nextCursor: nil),
    Case(limit: nil, cursor: "4", rows: [], nextCursor: nil),
    Case(limit: .max, cursor: nil, rows: ["a", "b", "c", "d"], nextCursor: nil),
    Case(limit: .max, cursor: "1", rows: ["b", "c", "d"], nextCursor: nil),
    Case(limit: 2, cursor: nil, rows: ["a", "b"], nextCursor: "2"),
    Case(limit: 2, cursor: "2", rows: ["c", "d"], nextCursor: nil),
  ])
  func aPageHasTheRowsOfItsLimitAndCursor(expected: Case) throws {
    let page = try #require(
      ExternalSessionPaging.page(of: Self.rows, limit: expected.limit, cursor: expected.cursor))

    #expect(page.rows == expected.rows)
    #expect(page.nextCursor == expected.nextCursor)
  }

  /// A cursor that is not a place in the list gives no page, also with no limit.
  @Test(arguments: ["5", "-1", "x"])
  func aCursorThatIsNoPlaceGivesNoPage(cursor: String) {
    #expect(ExternalSessionPaging.page(of: Self.rows, limit: nil, cursor: cursor)?.rows == nil)
  }
}
