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

  /// The id of the marketplace of the lines of the causes.
  static let lineId = "team"

  /// The line that a person sees for each typed cause of a failed sync of ``lineId``, with no
  /// kept version: the lines that the user approved (2026-12-09).
  static let causeLines: [(MarketplaceSyncFailureCause, String)] = [
    (.unreachable, "Couldn’t sync “team”. The server can’t be reached."),
    (.timedOut, "Couldn’t sync “team”. The server took too long to respond."),
    (.refNotFound, "Couldn’t sync “team”. The branch or tag wasn’t found."),
    (.cancelled, "Couldn’t sync “team”. The sync was canceled."),
    (.other, "Couldn’t sync “team”."),
  ]

  /// Each typed cause gives its approved line.
  @Test(arguments: causeLines)
  func eachCauseGivesItsLine(cause: MarketplaceSyncFailureCause, line: String) {
    #expect(
      MarketplaceSyncPersonText.line(of: Self.lineId, cause: cause, keepsInstalledVersion: false)
        == line)
  }

  /// A sync that keeps the installed version adds the sentence that tells it.
  @Test func aKeptVersionAddsItsSentence() {
    let line = MarketplaceSyncPersonText.line(
      of: Self.lineId, cause: .unreachable, keepsInstalledVersion: true)

    #expect(line == "Couldn’t sync “team”. The server can’t be reached. Using the installed version.")
  }

  /// The progress line of a failed sync is the line of its typed cause, with no git error text.
  @Test func theProgressLineOfAFailedSyncIsTheLineOfItsCause() {
    let lines = Self.failedSteps.map { AgentComposition.marketplaceProgressLine(.sync(.finished($0))) }

    #expect(
      lines
        == Self.failedIds.map {
          MarketplaceSyncPersonText.line(of: $0, cause: Self.failedCause, keepsInstalledVersion: false)
        })
  }

  /// The person text of an error of the launch with no marketplace masks the userinfo and the
  /// query of each URL in its text.
  @Test func thePersonTextOfALaunchErrorMasksItsText() {
    let error = MarketplaceLaunchError(text: "fetch \(Self.userinfoURL) failed")

    #expect(MarketplaceSyncPersonText.of(error) == "fetch \(Self.maskedURLs[0]) failed")
  }
}
