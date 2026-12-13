import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The shutdown of one agent stops only the rule watches of that agent (card `^30w4z4s`).
///
/// The shutdown stops the watches of the rule registry of the agent and of its process rule book.
/// Each agent makes its own registry and its own book, and the agents of a process share one folder
/// watcher. An agent that lost its rule watch at the shutdown of a different agent would not see a
/// deny rule that changes later.
///
/// The watcher of the two agents has given folder events (`GivenFolderEvents` of FolderWatch). The
/// test gives each event, thus it waits for no time and for no event of the system.
@Suite(.closesHarnesses) struct AgentShutdownRuleReloadTests {
  /// The prefix of the names of the temporary folders.
  private static let label = "AgentShutdownRuleReloadTests"

  /// The name of the rule that the test adds after the shutdown.
  private static let ruleName = "no-push-after-shutdown"

  /// The text of the rule file.
  private static let ruleText = """
    ---
    commands: [git push]
    ---
    Never push to the main branch.

    """

  /// The grouping latency of the watcher. The clock of the watcher never moves, thus the latency
  /// has no effect: it only must be more than zero (the precondition of `FolderWatcher`).
  private static let groupingLatency = Duration.nanoseconds(1)

  @Test("a second agent still reloads a changed user rule after the first agent shut down")
  func aSecondAgentReloadsARuleAfterTheFirstAgentShutDown() async throws {
    // The two agents have one synced root, thus one user rules folder, which is next to it.
    let home = makeResolvedDirectory(label: "\(Self.label)-home")
    let synced = home.appendingPathComponent("synced", isDirectory: true)
    let userRules = home.appendingPathComponent(
      SettingsFolders.rulesUserFolderName, isDirectory: true)
    try FileManager.default.createDirectory(at: synced, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: userRules, withIntermediateDirectories: true)
    let events = GivenFolderEvents()
    let markers = Task {
      while let folder = await events.nextMarker() {
        events.give(markerOf: URL(fileURLWithPath: folder, isDirectory: true))
      }
    }
    defer { markers.cancel() }
    let watcher = FolderWatcher(
      events: events, groupingLatency: Self.groupingLatency, clock: GivenClock())
    let first = try await Self.makeAgent(synced: synced, watcher: watcher, label: "first")
    let second = try await Self.makeAgent(synced: synced, watcher: watcher, label: "second")

    await first.shutdown()

    // This check comes before the wait below: a shutdown that took the watch of the second agent
    // fails here, and does not leave the test at a reload that never comes.
    let watched = Set(watcher.states.keys.map(\.standardizedFileURL.path))
    try #require(watched.contains(userRules.standardizedFileURL.path), "\(watched)")
    // The subscription comes before the write, so no reload of the write is lost.
    let reloads = second.ruleRegistry.onReload
    try Self.ruleText.write(
      to: userRules.appendingPathComponent("\(Self.ruleName).md", isDirectory: false),
      atomically: true, encoding: .utf8)
    events.give(changeAt: userRules)
    var catalogs = reloads.makeAsyncIterator()
    var catalog = second.ruleRegistry.catalog()
    while !catalog.rules.contains(where: { $0.name == Self.ruleName }),
      let next = await catalogs.nextWithDeadline("the next element of catalogs")
    {
      catalog = next
    }
    #expect(catalog.rules.contains { $0.name == Self.ruleName })
  }

  /// Makes a stub agent over the synced root and the folder watcher of the test.
  ///
  /// - Parameters:
  ///   - synced: The synced root of the agent.
  ///   - watcher: The folder watcher of the agent.
  ///   - label: The name of the agent in the names of its folders.
  /// - Returns: The agent.
  /// - Throws: What the construction throws.
  private static func makeAgent(
    synced: URL, watcher: FolderWatcher, label: String
  ) async throws -> RoutedACPAgent {
    try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "\(Self.label)-\(label)-cache"),
      userDirectory: synced,
      folderWatcher: watcher)
  }
}
