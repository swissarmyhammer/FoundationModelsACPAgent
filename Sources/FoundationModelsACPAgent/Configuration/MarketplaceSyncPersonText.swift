import Foundation

/// The text of a marketplace sync error that a person sees: the check of the launch sync of
/// `MarketplacesDoctor`, and the progress line of the launch on the standard error.
///
/// The error text of a failed sync comes from git, and it can hold a remote URL with a
/// token: in the userinfo (`https://user:TOKEN@host/r.git`) or in the query
/// (`https://host/r.git?token=TOKEN`). The person text masks the userinfo and the query of
/// each URL, and keeps the other text, thus the id of the marketplace still shows.
public enum MarketplaceSyncPersonText {
  /// The text in the place of a masked userinfo or a masked query.
  static let mask = "***"

  /// The text that a person sees for the error text of a marketplace sync.
  ///
  /// This is the one place that turns a sync error into the person text. Both the doctor and
  /// the progress line call it, thus a later typed cause of the failure only changes it.
  ///
  /// - Parameter error: The error text: of git, or `<id>: <error>` of the launch sync.
  /// - Returns: The text with the userinfo and the query of each URL masked.
  public static func of(error: String) -> String {
    // A URL: a scheme, `://`, and then each character up to a white space, a quote or an
    // angle bracket, which end a URL in a git error text.
    error.replacing(#/[A-Za-z][A-Za-z0-9+.\-]*://[^\s'"<>]+/#) { masked(String($0.output)) }
  }

  /// Masks the userinfo and the query of one URL.
  ///
  /// - Parameter url: The URL, as the error text has it.
  /// - Returns: The URL with `***` in the place of its userinfo and of its query.
  static func masked(_ url: String) -> String {
    guard let schemeEnd = url.range(of: "://") else { return url }
    let scheme = url[..<schemeEnd.upperBound]
    var rest = Substring(url[schemeEnd.upperBound...])
    let authorityEnd = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
    if let at = rest[..<authorityEnd].lastIndex(of: "@") {
      rest = Substring(mask) + rest[at...]
    }
    if let query = rest.firstIndex(of: "?") {
      let fragment = rest[query...].firstIndex(of: "#") ?? rest.endIndex
      rest = rest[...query] + Substring(mask) + rest[fragment...]
    }
    return String(scheme + rest)
  }
}
