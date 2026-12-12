import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import Testing

@testable import FoundationModelsACPAgent

/// The source of the conflict versions of the agent registry of a session
/// comes from the agent, and not from a default in FoundationModelsAgents
/// (task ^j5dys15).
///
/// The default source, `FileVersionConflictSource`, adds one
/// `NSFileCoordinator` file presenter for each watched root. Each
/// coordinated read of the process then takes more time for each presenter.
/// A test agent gives a source that adds no presenter, so that the
/// coordinated reads of the full test run stay fast.
///
/// Each test gives a source that records each `changes(under:)` call. A
/// registry follows the conflict source only while it watches its layers, so
/// each test gives a folder watcher with no folder events
/// (``QuietFolderWatcher``). The load of a registry calls the source before it
/// returns. Thus each test reads the count after the load, and waits for
/// nothing: a registry that does not follow the source fails the test.
@Suite(.closesHarnesses) struct AgentConflictVersionSourceTests {
  /// The agent registry of a catalog context follows the changes of the
  /// conflict source of that context.
  @Test
  func theAgentRegistryOfAContextFollowsTheSourceOfTheContext() async throws {
    let source = RecordingConflictVersionSource()
    let context = try await CatalogRegistryFixture.makeContext(
      workingDirectory: makeResolvedDirectory(label: "AgentConflictVersionSourceTests-context"),
      configuration: StubProfileConfiguration.configuration, agentConflictVersions: source,
      folderWatcher: QuietFolderWatcher.make())
    let registry = AgentsComposition.makeAgentRegistry(context: context.groups, marketplaces: nil)
    try await registry.load()

    let calls = source.followCalls.value
    await registry.stopWatching()

    #expect(calls > 0)
  }

  /// The agent registry of a session follows the changes of the conflict
  /// source that the agent got.
  @Test
  func theAgentRegistryOfASessionFollowsTheSourceOfTheAgent() async throws {
    let source = RecordingConflictVersionSource()
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "AgentConflictVersionSourceTests-cache"),
      agentConflictVersions: source, folderWatcher: QuietFolderWatcher.make())
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    _ = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "AgentConflictVersionSourceTests-repo")))

    #expect(source.followCalls.value > 0)
  }
}

/// A conflict source that gives no conflict version, adds no file presenter,
/// and counts each `changes(under:)` call.
private struct RecordingConflictVersionSource: AgentConflictVersionSource {
  /// The number of `changes(under:)` calls.
  let followCalls = WatchedValue(0)

  /// Gives no conflict version.
  ///
  /// - Parameter url: The URL of the agent file.
  /// - Returns: An empty list.
  func conflictVersions(of url: URL) -> [AgentConflictVersion] {
    []
  }

  /// Counts the call, and gives a stream that gives no value.
  ///
  /// - Parameter roots: The roots to follow.
  /// - Returns: A stream that ends only when the registry stops to iterate it.
  func changes(under roots: [URL]) -> AsyncStream<Void> {
    followCalls.update { $0 += 1 }
    return AsyncStream { _ in }
  }
}
