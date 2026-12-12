import CryptoKit
import Foundation
import FoundationModelsMetadataRegistry
import FoundationModelsMultitool

/// The opaque cursor of the pages of a search of the transcripts (D207 (d), step B8 of the
/// Multitool card ^3szpszn).
///
/// A page has two lists, the sessions and the sessions of other agents, and each list is one or
/// two groups: with a preferred folder, first the sessions of that folder, then the others. Each
/// group is one search of the registry. The cursor holds the place in each list: the group and
/// the cursor of the registry in that group. It also holds the preferred folder and the filter,
/// so a cursor of another preferred folder or of another filter is refused, also at the start of
/// a group, where the place holds no cursor of the registry. The same holds for the query and for
/// the one session of a request of hits: a cursor of another query, or of another session, is
/// refused, also at the start of a group (card ^9hcb722). The registry ties its own cursor to the
/// query and the filter, but the start of a group has none.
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

  /// The digest of the filter of the search (``digest(of:)``), or `nil` for no filter.
  let filterDigest: String?

  /// The digest of the query of the search (``digest(of:)``). A cursor that a search of another
  /// query gave has another digest.
  let queryDigest: String

  /// The id of the one session of a request of hits, or `nil` for a request of sessions.
  let session: String?

  /// The place of the next page in the list of the sessions, or `nil` when the list has no
  /// more.
  let sessions: Place?

  /// The place of the next page in the list of the sessions of other agents, or `nil` when the
  /// list has no more or the search does not give it.
  let externalSessions: Place?

  /// The text of the cursor: the JSON form in base64, with the keys in sorted order, so the same
  /// cursor always has the same text.
  var text: String {
    // The cursor holds only texts and numbers, so the encode does not fail.
    (try? Self.sortedEncoder().encode(self).base64EncodedString()) ?? ""
  }

  /// An encoder that gives the same bytes for the same value: the keys in sorted order.
  ///
  /// - Returns: The encoder.
  private static func sortedEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return encoder
  }

  /// The cursor of the first page.
  ///
  /// - Parameters:
  ///   - preferredFolder: The standard path of the preferred folder, or `nil`.
  ///   - filterDigest: The digest of the filter, or `nil` for no filter.
  ///   - queryDigest: The digest of the query.
  ///   - session: The id of the one session of a request of hits, or `nil`.
  /// - Returns: The cursor.
  static func firstPage(
    preferredFolder: String?, filterDigest: String?, queryDigest: String, session: String?
  ) -> TranscriptSearchCursor {
    TranscriptSearchCursor(
      preferredFolder: preferredFolder, filterDigest: filterDigest, queryDigest: queryDigest,
      session: session, sessions: .start, externalSessions: .start)
  }

  /// The cursor of the next page of this search.
  ///
  /// - Parameters:
  ///   - sessions: The place of the next page in the list of the sessions, or `nil`.
  ///   - externalSessions: The place of the next page in the list of the sessions of other
  ///     agents, or `nil`.
  /// - Returns: The cursor, with the preferred folder, the filter, the query and the session of
  ///   this search.
  func next(sessions: Place?, externalSessions: Place?) -> TranscriptSearchCursor {
    TranscriptSearchCursor(
      preferredFolder: preferredFolder, filterDigest: filterDigest, queryDigest: queryDigest,
      session: session, sessions: sessions, externalSessions: externalSessions)
  }

  /// The cursor of a page.
  ///
  /// - Parameters:
  ///   - text: The text of the cursor, or `nil` for the first page.
  ///   - preferredFolder: The standard path of the preferred folder of the request, or `nil`.
  ///   - filter: The filter of the request, or `nil`.
  ///   - query: The query of the request.
  ///   - session: The one session of a request of hits, or `nil`.
  /// - Returns: The cursor.
  /// - Throws: `SessionSearchError.invalidCursor` for a text that a search did not give, and for
  ///   a cursor of another preferred folder, filter, query or session. An error of the encoder of
  ///   the filter or of the query.
  static func cursor(
    of text: String?, preferredFolder: String?, filter: SearchQuery?, query: SearchQuery,
    session: String?
  ) throws -> TranscriptSearchCursor {
    let filterDigest = try digest(of: filter)
    let queryDigest = try digest(ofValue: query)
    guard let text else {
      return firstPage(
        preferredFolder: preferredFolder, filterDigest: filterDigest, queryDigest: queryDigest,
        session: session)
    }
    guard let data = Data(base64Encoded: text),
      let cursor = try? JSONDecoder().decode(TranscriptSearchCursor.self, from: data),
      cursor.preferredFolder == preferredFolder, cursor.filterDigest == filterDigest,
      cursor.queryDigest == queryDigest, cursor.session == session
    else {
      throw SessionSearchError.invalidCursor(text)
    }
    return cursor
  }

  /// The digest of a filter: the SHA-256 of its JSON form with the keys in sorted order, in
  /// base64. The registry ties its own cursor to the filter in the same way
  /// (`SearchCursor.fingerprint`). A digest compares the bytes of the encode, so a filter that
  /// changes in a round trip through JSON (a time zone, a date) still gives the same digest.
  ///
  /// - Parameter filter: The filter, or `nil`.
  /// - Returns: The digest, or `nil` for no filter.
  /// - Throws: An error of the encoder.
  static func digest(of filter: SearchQuery?) throws -> String? {
    try filter.map(digest(ofValue:))
  }

  /// The digest of a value of a request: the SHA-256 of its JSON form with the keys in sorted
  /// order, in base64 (see ``digest(of:)``).
  ///
  /// - Parameter value: The value.
  /// - Returns: The digest.
  /// - Throws: An error of the encoder.
  static func digest(ofValue value: SearchQuery) throws -> String {
    Data(SHA256.hash(data: try sortedEncoder().encode(value))).base64EncodedString()
  }
}
