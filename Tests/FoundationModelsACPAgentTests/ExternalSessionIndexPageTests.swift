import ACPImport
import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The pages of a query of ``ExternalSessionIndex``: the shared page of Extras
/// (`ListPaging.page`), the newest ``ExternalSessionSummary/displayDate`` first, with a cursor
/// of the query (^0xrs2jj).
@Suite struct ExternalSessionIndexPageTests {
  /// The number of files of the store: two full default pages and a part of a third page, so a
  /// walk crosses each kind of page.
  private static let fileCount = 2 * ListPaging.defaultSize + ListPaging.defaultSize / 2

  /// The number of project folders of the store: two, so the query of one folder has more
  /// sessions than a page, and the cursor of another query can name a place in it.
  private static let projectCount = 2

  /// The project of the query of one folder.
  private static let queriedProject = 0

  /// A query of each session of the store, with no limit.
  private static let everySession = ExternalSessionQuery(automated: true)

  /// The store of each test.
  private let store = FakeSessionStore.make(fileCount: fileCount, projectCount: projectCount)

  /// Makes an index that read each file of the store.
  ///
  /// - Returns: The index. The caller stops it.
  private func readIndex() async -> ExternalSessionIndex {
    let index = store.makeIndex()
    await index.replaceRoots(store.roots)
    await index.waitUntilIdle()
    return index
  }

  /// Reads each page of a query, from the first page to the page with no next cursor.
  ///
  /// - Parameters:
  ///   - query: The query of the first page.
  ///   - index: The index.
  /// - Returns: The sessions of each page, in the order of the pages.
  /// - Throws: The error of a query.
  private static func walk(
    _ query: ExternalSessionQuery, of index: ExternalSessionIndex
  ) async throws -> [ExternalSessionSummary] {
    try await ExternalSessionWalk.sessions(of: query, count: fileCount) { try await index.externalSessions($0) }
  }

  @Test("a query with no limit gives a page of the default size")
  func aQueryWithNoLimitGivesTheDefaultSize() async throws {
    let index = await readIndex()

    let page = try await index.externalSessions(Self.everySession)

    #expect(page.sessions.count == ListPaging.defaultSize)
    await index.stop()
  }

  @Test("a walk of the cursors gives each session one time")
  func aWalkGivesEachSessionOneTime() async throws {
    let index = await readIndex()

    let sessions = try await Self.walk(Self.everySession, of: index)

    #expect(Set(sessions.map(\.id)).count == Self.fileCount)
    await index.stop()
  }

  @Test("a walk of the cursors gives the newest session first")
  func aWalkGivesTheNewestSessionFirst() async throws {
    let index = await readIndex()

    let dates = try await Self.walk(Self.everySession, of: index).map(\.displayDate)

    #expect(dates == dates.sorted(by: >))
    await index.stop()
  }

  @Test("a cursor of another query gives invalidCursor")
  func aCursorOfAnotherQueryGivesInvalidCursor() async throws {
    let index = await readIndex()
    let cursor = try #require(try await index.externalSessions(Self.everySession).nextCursor)

    await #expect(throws: ExternalSessionError.invalidCursor(cursor)) {
      _ = try await index.externalSessions(
        ExternalSessionQuery(
          folder: store.folder(ofProject: Self.queriedProject), automated: true, cursor: cursor))
    }
    await index.stop()
  }

  @Test("a limit below 1 gives pageSizeBelowOne")
  func aLimitBelowOneGivesPageSizeBelowOne() async throws {
    let index = await readIndex()

    await #expect(throws: PageError.pageSizeBelowOne) {
      _ = try await index.externalSessions(ExternalSessionQuery(automated: true, limit: 0))
    }
    await index.stop()
  }
}
