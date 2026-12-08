import Foundation
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool

/// The opaque cursor of the pages of a search of the transcripts (D207 (d), step B8 of the
/// Multitool card ^3szpszn).
///
/// A page has two lists, the sessions and the sessions of other agents, and each list is one or
/// two groups: with a preferred folder, first the sessions of that folder, then the others. Each
/// group is one search of the registry. The cursor holds the place in each list: the group and
/// the cursor of the registry in that group. It also holds the preferred folder, so a cursor of
/// another preferred folder is refused. The registry ties its own cursor to the query.
struct TranscriptSearchCursor: Codable, Equatable, Sendable {
  /// The place of the next page in one list.
  struct Place: Codable, Equatable, Sendable {
    /// The place of the first group of a list, with no cursor of the registry.
    static let start = Place(group: 0, registryCursor: nil)

    /// The group of the next page: its place in the groups of the list.
    let group: Int

    /// The text of the cursor of the registry in the group, or `nil` for the start of the group.
    let registryCursor: String?

    /// The cursor of the registry in the group.
    ///
    /// - Parameter text: The text of the whole cursor, for the error.
    /// - Returns: The cursor, or `nil` for the start of the group.
    /// - Throws: `SessionSearchError.invalidCursor` for a text that the registry does not read.
    func searchCursor(of text: String) throws -> SearchCursor? {
      guard let registryCursor else {
        return nil
      }
      guard let cursor = SearchCursor(registryCursor) else {
        throw SessionSearchError.invalidCursor(text)
      }
      return cursor
    }
  }

  /// The standard path of the preferred folder of the search, or `nil` for none.
  let preferredFolder: String?

  /// The place of the next page in the list of the sessions, or `nil` when the list has no
  /// more.
  let sessions: Place?

  /// The place of the next page in the list of the sessions of other agents, or `nil` when the
  /// list has no more or the search does not give it.
  let externalSessions: Place?

  /// The text of the cursor: the JSON form in base64, with the keys in sorted order, so the same
  /// cursor always has the same text.
  var text: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    // The cursor holds only texts and numbers, so the encode does not fail.
    return (try? encoder.encode(self).base64EncodedString()) ?? ""
  }

  /// The cursor of the first page.
  ///
  /// - Parameter preferredFolder: The standard path of the preferred folder, or `nil`.
  /// - Returns: The cursor.
  static func firstPage(preferredFolder: String?) -> TranscriptSearchCursor {
    TranscriptSearchCursor(
      preferredFolder: preferredFolder, sessions: .start, externalSessions: .start)
  }

  /// The cursor of a page.
  ///
  /// - Parameters:
  ///   - text: The text of the cursor, or `nil` for the first page.
  ///   - preferredFolder: The standard path of the preferred folder of the request, or `nil`.
  /// - Returns: The cursor.
  /// - Throws: `SessionSearchError.invalidCursor` for a text that a search did not give, and for
  ///   a cursor of another preferred folder.
  static func cursor(of text: String?, preferredFolder: String?) throws -> TranscriptSearchCursor
  {
    guard let text else {
      return firstPage(preferredFolder: preferredFolder)
    }
    guard let data = Data(base64Encoded: text),
      let cursor = try? JSONDecoder().decode(TranscriptSearchCursor.self, from: data),
      cursor.preferredFolder == preferredFolder
    else {
      throw SessionSearchError.invalidCursor(text)
    }
    return cursor
  }
}
