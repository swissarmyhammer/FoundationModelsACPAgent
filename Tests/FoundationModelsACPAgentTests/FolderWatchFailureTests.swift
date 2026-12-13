import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent
@testable import FoundationModelsSkills

/// A folder watch that cannot start does not stop the agent or a session (card `^4nkzmfx`).
///
/// The watcher of each agent here has fake folder events that refuse each start
/// (`QuietFolderEvents(refusingStarts: true)`), the same as FSEvents that refuses a new stream
/// when there are too many. The fake refuses at the call, thus each test is deterministic: it
/// waits for no time and for no event of the system.
@Suite(.closesHarnesses) struct FolderWatchFailureTests {
  /// Makes an initialized agent whose folder watcher refuses each start.
  ///
  /// - Parameter label: The directory label of the calling test.
  /// - Returns: The agent, after `initialize`.
  /// - Throws: Whatever the construction or the handshake throws.
  private static func makeAgent(label: String) async throws -> RoutedACPAgent {
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "FolderWatchFailureTests-\(label)-cache"),
      recordingsDirectory: makeResolvedDirectory(
        label: "FolderWatchFailureTests-\(label)-recordings"),
      userDirectory: makeResolvedDirectory(label: "FolderWatchFailureTests-\(label)-user"),
      folderWatcher: FolderWatcher(
        events: QuietFolderEvents(refusingStarts: true), clock: GivenClock()))
    _ = try await agent.initialize(AgentClientHarness.makeInitializeRequest())
    return agent
  }

  /// The agent starts, and its rule registry read the rules one time with no watch.
  @Test
  func theRulesAreLoadedWhenTheWatchCannotStart() async throws {
    let agent = try await Self.makeAgent(label: "rules")

    #expect(agent.ruleRegistry.isLoaded)
  }

  /// A session starts on an agent whose watch cannot start.
  @Test
  func aSessionStartsWhenTheWatchCannotStart() async throws {
    let agent = try await Self.makeAgent(label: "session")
    let cwd = makeResolvedDirectory(label: "FolderWatchFailureTests-session-repo")

    let response = try await agent.newSession(
      NewSessionRequest(cwd: AbsolutePath(rawValue: cwd.path)))

    #expect(!response.sessionId.rawValue.isEmpty)
  }

  /// The doctor row of the failed watch names the watch of the rule folders and its folder.
  @Test
  func theDoctorNamesTheFailedWatchAndItsFolder() async throws {
    let agent = try await Self.makeAgent(label: "doctor")
    // The first user folder of the registry: its watch starts first, and the refusal names it.
    let folder = try #require(
      agent.ruleRegistry.options.stack.layers.first {
        $0.source == .defaults || $0.source == .user
      }?.root)

    let rows = await agent.folderWatchDoctor.runHealthChecks()

    #expect(
      rows.contains {
        $0.status == .warning && $0.name == FolderWatchDoctor.ruleFoldersWatchName
          && $0.message.contains(folder.path)
      })
  }

  /// The doctor gives one row of the watch of the rule folders for each user folder of the
  /// registry, the defaults and the user layers (Rules 28eefb1: one `FOLDER_WATCH_FAILED`
  /// diagnostic for each such folder).
  @Test
  func theDoctorGivesOneRowForEachUserFolder() async throws {
    let agent = try await Self.makeAgent(label: "doctor-rows")
    let userFolders = agent.ruleRegistry.options.stack.layers.filter {
      $0.source == .defaults || $0.source == .user
    }

    let rows = await agent.folderWatchDoctor.runHealthChecks()

    #expect(rows.filter { $0.name == FolderWatchDoctor.ruleFoldersWatchName }.count == userFolders.count)
  }

  /// A skills registry whose watch cannot start still reads its skills one time: the start of the
  /// watch gives no error, and the skills tool of a session runs. (The doctor row of a skills
  /// watch that failed is in `RuleFolderWatchDoctorTests`.)
  @Test
  func theSkillsAreLoadedWhenTheWatchCannotStart() async throws {
    let root = makeResolvedDirectory(label: "FolderWatchFailureTests-skills")
    defer { try? FileManager.default.removeItem(at: root) }
    try writeSkillFixture(id: "greet", markdown: greetSkillMarkdown, under: root)
    let watcher = FolderWatcher(events: QuietFolderEvents(refusingStarts: true), clock: GivenClock())
    let registry = SkillsRegistry(
      roots: [root], mode: .open,
      watch: .service(HostDotfolderWatch.service(over: watcher)))

    await registry.awaitWatchStart()
    let failures = await registry.watchFailures
    await registry.stopWatching()

    #expect(await registry.commands(workingDirectory: root).contains { $0.name == "greet" })
    #expect(failures.map(\.folder.path) == [root.path])
  }
}
