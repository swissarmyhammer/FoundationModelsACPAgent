import Foundation
import FoundationModelsExtras
import FoundationModelsMetadataRegistry

/// The search form of one profile row, for the `filter` of the profiles list.
///
/// Each catalog list takes `filter` in the one query syntax of the search
/// (catalog contract). The shared helper `SearchQuery.listPage` of the
/// registry parses the filter, tests each row with
/// `SearchQuery.matches(_:defaultQuery:)`, does not rank, and makes the filter
/// a part of the identity of the list. A filter that does not parse throws
/// `SearchQueryError`, with the code `INVALID_QUERY`.
struct ModelsGraphProfileMetadata: SearchableMetadata {
  /// The text of the `filter` argument and of the `filter` parameter.
  static let filterDescription =
    "Optional. A filter in the query syntax of search, for example layer:user, selected:true or fit:fits. "
    + "The list keeps each profile that passes, in its order, and does not rank."

  /// The name of the list in its page cursor.
  static let listName = "profiles"

  /// The profile row.
  let profile: ModelsGraphProfile

  /// The name of the profile: one row for each name, so the id is unique in
  /// the list.
  var id: String { profile.name }

  /// The keys and values that a filter can name: `name`, `description`,
  /// `layer`, `selected`, `active`, `state`, `fit` and `marketplace`.
  let searchMetadata: SearchMetadata

  /// Makes the search form of `profile`.
  ///
  /// - Parameter profile: The profile row.
  init(_ profile: ModelsGraphProfile) {
    self.profile = profile
    var facts: [String: MetadataValue] = [
      SearchMetadata.Key.name: .text(profile.name),
      SearchMetadata.Key.description: .text(profile.description),
      "layer": .text(profile.layer.name.rawValue.lowercased()),
      "selected": .bool(profile.selected),
      "active": .bool(profile.active),
      "state": .text(profile.state.rawValue.lowercased()),
      "fit": .text(profile.fit.rawValue.lowercased()),
    ]
    if let marketplace = profile.marketplaceId {
      facts["marketplace"] = .text(marketplace.text)
    }
    searchMetadata = SearchMetadata(facts)
  }

  /// The text of the row: its name and its description.
  func renderBlock() -> String {
    [profile.name, profile.description].joined(separator: "\n")
  }

  /// One page of `profiles` that pass `filter`, in their order.
  ///
  /// The working directory is a part of the identity of the list, as for
  /// the diagnostics: a cursor of another project layer gives
  /// `INVALID_CURSOR`.
  ///
  /// - Parameters:
  ///   - profiles: The rows, one for each name.
  ///   - filter: The filter, or `nil` or a blank text for no filter.
  ///   - request: The size and the cursor.
  ///   - cwd: The working directory of the project layer, or `nil` for no
  ///     project layer.
  /// - Returns: The page.
  /// - Throws: `SearchQueryError` (`INVALID_QUERY`) for a filter that does not
  ///   parse, or `PageError.invalidCursor` for a cursor of another list.
  static func page(
    of profiles: [ModelsGraphProfile], filter: String?, request: PageRequest, cwd: URL?
  ) throws -> Page<ModelsGraphProfileMetadata> {
    try SearchQuery.listPage(
      of: profiles.map(ModelsGraphProfileMetadata.init), filter: filter, order: nil,
      request: request, list: listName, parts: cwd.map { [$0.path] } ?? [])
  }
}
