import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The `problems` query of the `settings` endpoint is a page of 10 items with a cursor (card
/// ^gpn3sk6; decision of the user, 2026-12-07). The fixture has two levels with a file that does
/// not parse, so the list has two items.
@Suite struct SettingsProblemsPageTests {
  /// A `config.yaml` text that does not parse.
  private static let badYAML = "compaction:\n  trigger: first: second\n"

  /// The query of a page of the problems of a working directory.
  private static let query = """
    query($cwd: String, $first: Int, $after: String) {
      problems(cwd: $cwd, first: $first, after: $after) { items { level } nextCursor }
    }
    """

  /// The levels of the two problems, in the order of the list: the user level first.
  private static let levels = ["USER", "SESSION"]

  /// Makes a fixture whose user level and session level of the first directory do not parse.
  ///
  /// - Parameter label: The label of the test.
  /// - Returns: The fixture.
  /// - Throws: What the fixture or the writes throw.
  private static func makeFixture(label: String) throws -> SettingsGraphFixture {
    let fixture = try SettingsGraphFixture(label: label)
    try ConfigFileFixture.write(badYAML, in: try fixture.userRoot)
    try ConfigFileFixture.write(badYAML, in: try fixture.sessionRoot(of: fixture.firstDirectory))
    return fixture
  }

  /// Reads one page of the problems of the first directory.
  ///
  /// - Parameters:
  ///   - fixture: The settings fixture.
  ///   - first: The size of the page, or `nil` for the default size.
  ///   - after: The cursor, or `nil` for the first page.
  /// - Returns: The levels of the page and its `nextCursor`.
  /// - Throws: What the run throws.
  private static func page(
    _ fixture: SettingsGraphFixture, first: Int? = nil, after: String? = nil
  ) async throws -> (levels: [String], nextCursor: String?) {
    var variables: [String: Map] = ["cwd": .string(fixture.firstDirectory.path)]
    variables["first"] = first.map { .int($0) }
    variables["after"] = after.map { .string($0) }
    let reply = try await fixture.run(query, variables: variables)
    let page = try #require(reply.data?["problems"] as? [String: Any], "\(reply.text)")
    let items = try #require(page["items"] as? [[String: Any]])
    return (items.compactMap { $0["level"] as? String }, page["nextCursor"] as? String)
  }

  /// With no size, the first page holds each problem, because there are fewer than 10.
  @Test func theDefaultPageHoldsTheProblems() async throws {
    let fixture = try Self.makeFixture(label: "problems-page-default")

    let page = try await Self.page(fixture)

    #expect(page.levels == Self.levels)
  }

  /// The default page of fewer items than its size has no `nextCursor`.
  @Test func aPageThatHoldsTheRestHasNoNextCursor() async throws {
    let fixture = try Self.makeFixture(label: "problems-page-rest")

    let page = try await Self.page(fixture)

    #expect(page.nextCursor == nil)
  }

  /// A smaller size gives a `nextCursor`, and the cursor gives the next page.
  @Test func theNextCursorGivesTheNextPage() async throws {
    let fixture = try Self.makeFixture(label: "problems-page-next")
    let first = try await Self.page(fixture, first: 1)

    let second = try await Self.page(fixture, first: 1, after: first.nextCursor)

    #expect(first.levels == Array(Self.levels.prefix(1)))
    #expect(second.levels == Array(Self.levels.suffix(1)))
  }

  /// The last page has no `nextCursor`.
  @Test func theLastPageHasNoNextCursor() async throws {
    let fixture = try Self.makeFixture(label: "problems-page-last")
    let first = try await Self.page(fixture, first: 1)

    let second = try await Self.page(fixture, first: 1, after: first.nextCursor)

    #expect(second.nextCursor == nil)
  }
}
