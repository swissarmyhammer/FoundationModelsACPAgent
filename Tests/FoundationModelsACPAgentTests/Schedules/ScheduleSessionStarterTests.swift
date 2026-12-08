import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// Each firing starts a new root session in the folder of its schedule
/// (card ^6vsef6f), and its result is the last answer of that session.
@Suite struct ScheduleSessionStarterTests {
  /// The id of the schedule of each test.
  private static let id = "daily"

  /// The last answer of the session of a run.
  private static let answer = "The report is done."

  /// A starter, its directory, and the root of its empty folders.
  private struct Fixture {
    /// The directory that starts the sessions.
    let directory: InMemorySessionDirectory

    /// The starter.
    let starter: FoundationModelsACPAgent.ScheduleSessionStarter
  }

  /// Makes a starter over a new in-memory directory.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The fixture.
  private static func fixture(label: String) -> Fixture {
    let directory = ScheduleTestFiles.directory(label: "ScheduleSessionStarterTests-\(label)")
    let starter = FoundationModelsACPAgent.ScheduleSessionStarter(
      directory: directory,
      emptyFoldersRoot: makeResolvedDirectory(label: "ScheduleSessionStarterTests-\(label)-folders"))
    return Fixture(directory: directory, starter: starter)
  }

  /// Loads the schedule of a new layer of `source`.
  ///
  /// - Parameters:
  ///   - source: The source of the layer.
  ///   - root: The root of the layer.
  ///   - folder: The `folder` key, or `nil`.
  /// - Returns: The schedule.
  /// - Throws: The error of the write or the load.
  private static func definition(
    source: DotfolderStack.Source, root: URL, folder: URL? = nil
  ) async throws -> ScheduleDefinition {
    try ScheduleTestFiles.write(id: id, in: root, folder: folder)
    return try #require(
      await ScheduleTestFiles.definition(id, in: DotfolderStack.Layer(source: source, root: root)))
  }

  /// Starts one firing and gives the summary of its session.
  ///
  /// - Parameters:
  ///   - definition: The schedule.
  ///   - fixture: The starter and its directory.
  /// - Returns: The summary of the session of the run.
  /// - Throws: A failed `#require` when no run started.
  private static func startedSession(
    of definition: ScheduleDefinition, in fixture: Fixture
  ) async throws -> SessionSummary {
    let run = try #require(
      ScheduleTestFiles.run(of: await fixture.starter.start(definition, firing: 1)))
    return try #require(try await fixture.directory.summary(of: run.id))
  }

  /// A user schedule with no `folder` key starts in a new empty folder of
  /// its own.
  @Test func aUserScheduleWithNoFolderStartsInItsOwnEmptyFolder() async throws {
    let fixture = Self.fixture(label: "empty")
    let definition = try await Self.definition(
      source: .user, root: makeResolvedDirectory(label: "ScheduleSessionStarterTests-user"))

    let session = try await Self.startedSession(of: definition, in: fixture)

    #expect(
      session.workingDirectory
        == fixture.starter.emptyFoldersRoot.appendingPathComponent(Self.id, isDirectory: true))
  }

  /// A user schedule with a `folder` key starts in that folder.
  @Test func aUserScheduleStartsInItsFolder() async throws {
    let fixture = Self.fixture(label: "folder")
    let folder = makeResolvedDirectory(label: "ScheduleSessionStarterTests-work")
    let definition = try await Self.definition(
      source: .user, root: makeResolvedDirectory(label: "ScheduleSessionStarterTests-user"),
      folder: folder)

    let session = try await Self.startedSession(of: definition, in: fixture)

    #expect(session.workingDirectory.standardizedFileURL == folder.standardizedFileURL)
  }

  /// A project schedule starts in its project folder: the folder of the
  /// `.agents` layer.
  @Test func aProjectScheduleStartsInItsProjectFolder() async throws {
    let fixture = Self.fixture(label: "project")
    let project = makeResolvedDirectory(label: "ScheduleSessionStarterTests-project")
    let definition = try await Self.definition(
      source: .project, root: project.appendingPathComponent(".agents", isDirectory: true))

    let session = try await Self.startedSession(of: definition, in: fixture)

    #expect(session.workingDirectory.standardizedFileURL == project.standardizedFileURL)
  }

  /// The session of a run starts by a trigger, not by a client.
  @Test func theSessionOfARunStartsByATrigger() async throws {
    let fixture = Self.fixture(label: "origin")
    let definition = try await Self.definition(
      source: .user, root: makeResolvedDirectory(label: "ScheduleSessionStarterTests-user"))

    let session = try await Self.startedSession(of: definition, in: fixture)

    #expect(session.origin == .trigger)
  }

  /// The result of a run is the last answer of its session when its turn
  /// ends.
  @Test func theResultIsTheLastAnswerOfTheTurn() async throws {
    let fixture = Self.fixture(label: "result")
    let definition = try await Self.definition(
      source: .user, root: makeResolvedDirectory(label: "ScheduleSessionStarterTests-user"))
    let run = try #require(
      ScheduleTestFiles.run(of: await fixture.starter.start(definition, firing: 1)))

    try fixture.directory.finishTurn(of: run.id, lastSummary: Self.answer)

    #expect(await run.result() == Self.answer)
  }

  /// A folder that cannot be made gives a failed start with the reason.
  @Test func aFolderThatCannotBeMadeFailsTheStart() async throws {
    let blocker = makeResolvedDirectory(label: "ScheduleSessionStarterTests-blocker")
      .appendingPathComponent("file")
    try Data().write(to: blocker)
    let directory = ScheduleTestFiles.directory(label: "ScheduleSessionStarterTests-fail")
    let starter = FoundationModelsACPAgent.ScheduleSessionStarter(directory: directory, emptyFoldersRoot: blocker)
    let definition = try await Self.definition(
      source: .user, root: makeResolvedDirectory(label: "ScheduleSessionStarterTests-user"))

    let start = await starter.start(definition, firing: 1)

    #expect(ScheduleTestFiles.failure(of: start) != nil)
  }

  /// A folder that cannot be made starts no session.
  @Test func aFolderThatCannotBeMadeStartsNoSession() async throws {
    let blocker = makeResolvedDirectory(label: "ScheduleSessionStarterTests-blocker")
      .appendingPathComponent("file")
    try Data().write(to: blocker)
    let directory = ScheduleTestFiles.directory(label: "ScheduleSessionStarterTests-none")
    let starter = FoundationModelsACPAgent.ScheduleSessionStarter(directory: directory, emptyFoldersRoot: blocker)
    let definition = try await Self.definition(
      source: .user, root: makeResolvedDirectory(label: "ScheduleSessionStarterTests-user"))

    _ = await starter.start(definition, firing: 1)

    #expect(try await directory.sessions(matching: SessionQuery()).isEmpty)
  }
}
