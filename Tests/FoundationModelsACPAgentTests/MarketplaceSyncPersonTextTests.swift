import Foundation
import Marketplace
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// The text of a marketplace sync error that a person sees: the doctor and the progress line
/// of the launch show the id of the marketplace and the text of the typed cause of the failure
/// (Marketplaces ee3c3ab), never the git error text. The text of an error of the launch that
/// has no marketplace masks the userinfo and the query of each URL, thus a token in a URL never
/// reaches a person.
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

  /// The start of the git error text of each failed step.
  static let gitErrorStart = "failed to fetch"

  /// The typed cause of each failed step.
  static let failedCause = MarketplaceSyncFailureCause.unreachable

  /// One failed step for each URL: the error text of git holds the URL.
  static let failedSteps: [MarketplaceEvent] = zip(failedIds, [userinfoURL, queryURL]).map { id, url in
    .failed(
      id: id, error: "\(gitErrorStart) '\(url)': authentication required", keptVersion: nil,
      cause: failedCause)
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

  /// The progress line of a failed sync names the marketplace and the text of its typed cause,
  /// and holds no git error text.
  @Test func theProgressLineOfAFailedSyncShowsTheIdAndTheCause() {
    let lines = Self.failedSteps.map { AgentComposition.marketplaceProgressLine(.sync(.finished($0))) }

    let causeText = MarketplaceSyncPersonText.text(of: Self.failedCause)
    #expect(
      lines == Self.failedIds.map { "The sync of the marketplace \($0) failed: \(causeText)" })
  }

  /// Each typed cause has a text of its own.
  @Test func eachCauseHasItsOwnText() {
    let texts = Set(MarketplaceSyncFailureCause.allCases.map(MarketplaceSyncPersonText.text(of:)))

    #expect(texts.count == MarketplaceSyncFailureCause.allCases.count)
  }

  /// The person text of an error of the launch with no marketplace masks the userinfo and the
  /// query of each URL in its text.
  @Test func thePersonTextOfALaunchErrorMasksItsText() {
    let error = MarketplaceLaunchError(text: "fetch \(Self.userinfoURL) failed")

    #expect(MarketplaceSyncPersonText.of(error) == "fetch \(Self.maskedURLs[0]) failed")
  }
}
