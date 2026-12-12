import Foundation
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The `sections` query of the `settings` endpoint is a page of 10 items with a cursor (card
/// ^gpn3sk6; decision of the user, 2026-12-07).
@Suite struct SettingsSectionsPageTests {
  /// The query of a page of the sections.
  private static let query = """
    query($first: Int, $after: String) {
      sections(first: $first, after: $after) { items { name } nextCursor }
    }
    """

  /// The names of the sections in order.
  private static let names = AgentConfiguration.CodingKeys.allCases.map(\.stringValue)

  /// Reads one page of the sections.
  ///
  /// - Parameters:
  ///   - fixture: The settings fixture.
  ///   - first: The size of the page, or `nil` for the default size.
  ///   - after: The cursor, or `nil` for the first page.
  /// - Returns: The names of the page and its `nextCursor`.
  /// - Throws: What the run throws.
  private static func page(
    _ fixture: SettingsGraphFixture, first: Int? = nil, after: String? = nil
  ) async throws -> (names: [String], nextCursor: String?) {
    var variables: [String: Map] = [:]
    variables["first"] = first.map { .int($0) }
    variables["after"] = after.map { .string($0) }
    let reply = try await fixture.run(query, variables: variables)
    let page = try #require(reply.data?["sections"] as? [String: Any], "\(reply.text)")
    let items = try #require(page["items"] as? [[String: Any]])
    return (items.compactMap { $0["name"] as? String }, page["nextCursor"] as? String)
  }

  /// With no size, the first page has 10 sections.
  @Test func theDefaultPageHasTenSections() async throws {
    let fixture = try SettingsGraphFixture(label: "sections-page-default")

    let page = try await Self.page(fixture)

    #expect(page.names == Array(Self.names.prefix(ListPaging.defaultSize)))
  }

  /// The first page has a `nextCursor` while more sections follow.
  @Test func theFirstPageHasANextCursor() async throws {
    let fixture = try SettingsGraphFixture(label: "sections-page-cursor")

    let page = try await Self.page(fixture)

    #expect(page.nextCursor != nil)
  }

  /// The `nextCursor` gives the next page: the sections after the first page.
  @Test func theNextCursorGivesTheNextPage() async throws {
    let fixture = try SettingsGraphFixture(label: "sections-page-next")
    let first = try await Self.page(fixture)

    let second = try await Self.page(fixture, after: first.nextCursor)

    #expect(second.names == Array(Self.names.dropFirst(ListPaging.defaultSize)))
  }

  /// The last page has no `nextCursor`.
  @Test func theLastPageHasNoNextCursor() async throws {
    let fixture = try SettingsGraphFixture(label: "sections-page-last")
    let first = try await Self.page(fixture)

    let second = try await Self.page(fixture, after: first.nextCursor)

    #expect(second.nextCursor == nil)
  }

  /// A caller can give another size.
  @Test func aCallerCanGiveAnotherSize() async throws {
    let fixture = try SettingsGraphFixture(label: "sections-page-size")

    let page = try await Self.page(fixture, first: 2)

    #expect(page.names == Array(Self.names.prefix(2)))
  }
}
