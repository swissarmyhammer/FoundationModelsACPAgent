import Foundation
import Marketplace
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// The text of a marketplace sync error that a person sees: the doctor and the progress line
/// of the launch mask the userinfo and the query of each URL in the git error text, thus a
/// token in a URL never reaches a person. The id of the marketplace still shows.
@Suite struct MarketplaceSyncPersonTextTests {
  /// The secret in each URL of the tests.
  static let token = "TOKEN"

  /// A remote URL with the token in its userinfo.
  static let userinfoURL = "https://user:\(token)@host/r.git"

  /// A remote URL with the token in its query.
  static let queryURL = "https://host/r.git?token=\(token)"

  /// ``userinfoURL`` and ``queryURL`` as the person text shows them, in order.
  static let maskedURLs = ["https://***@host/r.git", "https://host/r.git?***"]

  /// The id of the marketplace of each failed step, in order.
  static let failedIds = ["userinfo-marketplace", "query-marketplace"]

  /// One failed step for each URL: the error text of git holds the URL.
  static let failedSteps: [MarketplaceEvent] = zip(failedIds, [userinfoURL, queryURL]).map { id, url in
    .failed(id: id, error: "failed to fetch '\(url)': authentication required", keptVersion: nil, cause: .other)
  }

  /// The person text of a git error masks the userinfo and the query of each URL, and
  /// keeps the other text.
  @Test func thePersonTextMasksTheUserinfoAndTheQueryOfEachURL() {
    let text = MarketplaceSyncPersonText.of(error: "fetch \(Self.userinfoURL) and \(Self.queryURL) failed")

    #expect(text == "fetch \(Self.maskedURLs[0]) and \(Self.maskedURLs[1]) failed")
  }

  /// A URL with no userinfo and no query, and a text with no URL, stay as they are.
  @Test func aTextWithNoSecretStays() {
    let text = "fetch https://host/r.git#main failed: no route to host@lan"

    #expect(MarketplaceSyncPersonText.of(error: text) == text)
  }

  /// The progress line of a failed sync names the marketplace, and masks the token of each
  /// URL in the error text.
  @Test func theProgressLineOfAFailedSyncMasksTheTokenOfEachURL() {
    let lines = Self.failedSteps.map { AgentComposition.marketplaceProgressLine(.sync(.finished($0))) }

    #expect(
      lines
        == [
          "The sync of the marketplace \(Self.failedIds[0]) failed: failed to fetch '\(Self.maskedURLs[0])': authentication required",
          "The sync of the marketplace \(Self.failedIds[1]) failed: failed to fetch '\(Self.maskedURLs[1])': authentication required",
        ])
    #expect(lines.allSatisfy { !$0.contains(Self.token) })
  }
}
