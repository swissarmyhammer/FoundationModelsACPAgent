import Foundation
import Marketplace

/// The text of a marketplace sync error that a person sees: the check of the launch sync of
/// `MarketplacesDoctor`, and the progress line of the launch on the standard error.
///
/// The error text of a failed sync comes from git, and it can hold a remote URL with a
/// token: in the userinfo (`https://user:TOKEN@host/r.git`) or in the query
/// (`https://host/r.git?token=TOKEN`). A person sees the line of the typed cause of the failure
/// (`MarketplaceSyncFailureCause` of Marketplaces ee3c3ab), with the id of the marketplace,
/// instead. An error of the launch that names no marketplace shows its own text with the
/// userinfo and the query of each URL masked.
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

  /// The text that a person sees for one error of a launch sync: the line of the typed cause
  /// (``line(of:cause:keepsInstalledVersion:)``), never the git error text. An error of the
  /// launch with no marketplace shows its own text with each URL masked (``of(error:)``).
  ///
  /// - Parameter error: The error.
  /// - Returns: The text.
  public static func of(_ error: MarketplaceLaunchError) -> String {
    guard let id = error.marketplaceId, let cause = error.cause else {
      return of(error: error.text)
    }
    return line(of: id, cause: cause, keepsInstalledVersion: error.keptVersion != nil)
  }

  /// The line that a person sees for a failed sync of one marketplace: the lines that the user
  /// approved (2026-12-09), with the id of the marketplace in curly quotes. A sync that keeps the
  /// installed version adds the sentence ``keptVersionSentence``.
  ///
  /// - Parameters:
  ///   - id: The id of the marketplace.
  ///   - cause: Why the sync failed.
  ///   - keepsInstalledVersion: True when the marketplace keeps its installed version.
  /// - Returns: The line.
  public static func line(
    of id: String, cause: MarketplaceSyncFailureCause, keepsInstalledVersion: Bool
  ) -> String {
    let sentences = ["Couldn’t sync “\(id)”.", reason(of: cause)]
      + (keepsInstalledVersion ? [keptVersionSentence] : [])
    return sentences.compactMap { $0 }.joined(separator: " ")
  }

  /// The sentence of a sync that keeps the installed version of the marketplace.
  static let keptVersionSentence = "Using the installed version."

  /// The sentence that tells the cause of a failed sync, or `nil` for a cause with no sentence.
  ///
  /// - Parameter cause: The cause.
  /// - Returns: The sentence, or `nil`.
  private static func reason(of cause: MarketplaceSyncFailureCause) -> String? {
    switch cause {
    case .unreachable: "The server can’t be reached."
    case .timedOut: "The server took too long to respond."
    case .refNotFound: "The branch or tag wasn’t found."
    case .cancelled: "The sync was canceled."
    case .other: nil
    }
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
