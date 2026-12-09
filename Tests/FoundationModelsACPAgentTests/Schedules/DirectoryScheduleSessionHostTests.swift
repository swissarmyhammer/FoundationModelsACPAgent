import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The host of the schedule sessions opens each root session of a firing in
/// the session directory (cards ^mjb8t4v, ^7d5gpam), and mails a session that
/// is open. The shared `ScheduleSessionStarter` of FoundationModelsAgents
/// does the other steps of a firing, thus these tests give the host a request
/// directly.
@Suite struct DirectoryScheduleSessionHostTests {
  /// The id of the schedule of each test.
  private static let schedule = "daily"

  /// The last summary of the session of a run: a cut form of its reply.
  private static let summary = "The report"

  /// The full text of the last reply of the session of a run.
  private static let reply = "The report is done."

  /// The text of a mail of the scheduler.
  private static let mailText = "Schedule \"daily\" (daily), firing 1, agent default:\n\nThe report is done."

  /// A host and its directory.
  private struct Fixture {
    /// The directory that starts the sessions.
    let directory: InMemorySessionDirectory

    /// The host.
    let host: DirectoryScheduleSessionHost
  }

  /// Makes a host over a new in-memory directory.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - emptyFoldersRoot: The root of the new empty folders, or `nil` for a
  ///     new folder of the test.
  ///   - reply: The last reply that the host reads for each session. The
  ///     default is ``reply``.
  /// - Returns: The fixture.
  private static func fixture(
    label: String, emptyFoldersRoot: URL? = nil, reply: String? = Self.reply
  ) -> Fixture {
    let directory = ScheduleTestFiles.directory(label: "DirectoryScheduleSessionHostTests-\(label)")
    let host = DirectoryScheduleSessionHost(
      directory: directory,
      emptyFoldersRoot: emptyFoldersRoot
        ?? makeResolvedDirectory(label: "DirectoryScheduleSessionHostTests-\(label)-folders"),
      lastReply: { _ in reply })
    return Fixture(directory: directory, host: host)
  }

  /// The title of the schedule of each test.
  private static let title = "The daily report"

  /// Makes the request of one firing of the default agent.
  ///
  /// - Parameter folder: The folder of the firing.
  /// - Returns: The request.
  /// - Throws: The error of the load of the agent.
  private static func request(folder: ScheduleFiringFolder) async throws -> ScheduleSessionRequest {
    ScheduleSessionRequest(
      schedule: schedule, title: title,
      agent: try await ScheduleTestFiles.defaultAgent(label: "DirectoryScheduleSessionHostTests"),
      prompt: ScheduleTestFiles.prompt, folder: folder)
  }

  /// Opens the session of one firing and gives its summary.
  ///
  /// - Parameters:
  ///   - folder: The folder of the firing.
  ///   - fixture: The host and its directory.
  /// - Returns: The summary of the session of the run.
  /// - Throws: A failed `#require` when no run started.
  private static func openedSession(
    in folder: ScheduleFiringFolder, of fixture: Fixture
  ) async throws -> SessionSummary {
    let run = try #require(
      ScheduleTestFiles.run(
        of: await fixture.host.openRootSession(for: try await request(folder: folder))))
    return try #require(try await fixture.directory.summary(of: run.id))
  }

  /// A firing with a folder opens its session in that folder.
  @Test func aFiringWithAFolderOpensItsSessionThere() async throws {
    let fixture = Self.fixture(label: "folder")
    let folder = makeResolvedDirectory(label: "DirectoryScheduleSessionHostTests-work")

    let session = try await Self.openedSession(in: .folder(folder), of: fixture)

    #expect(session.workingDirectory.standardizedFileURL == folder.standardizedFileURL)
  }

  /// A firing with no folder opens its session in a new empty folder of its
  /// schedule.
  @Test func aFiringWithNoFolderOpensItsSessionInTheFolderOfItsSchedule() async throws {
    let root = makeResolvedDirectory(label: "DirectoryScheduleSessionHostTests-new-folders")
    let fixture = Self.fixture(label: "new", emptyFoldersRoot: root)

    let session = try await Self.openedSession(in: .newFolder, of: fixture)

    #expect(session.workingDirectory == root.appendingPathComponent(Self.schedule, isDirectory: true))
  }

  /// The session of a firing starts by a trigger, not by a client.
  @Test func theSessionOfAFiringStartsByATrigger() async throws {
    let fixture = Self.fixture(label: "origin")

    let session = try await Self.openedSession(in: .newFolder, of: fixture)

    #expect(session.origin == .trigger)
  }

  /// The session of a firing runs the agent of the request.
  @Test func theSessionOfAFiringRunsTheAgentOfTheRequest() async throws {
    let fixture = Self.fixture(label: "agent")

    let session = try await Self.openedSession(in: .newFolder, of: fixture)

    #expect(session.agentID == AgentCatalog.defaultAgentID)
  }

  /// The session of a firing of the built-in default agent (a request with
  /// no agent) runs the default agent.
  @Test func aFiringOfTheBuiltInDefaultAgentRunsTheDefaultAgent() async throws {
    let fixture = Self.fixture(label: "builtin")
    let request = ScheduleSessionRequest(
      schedule: Self.schedule, title: Self.title, agent: nil, prompt: ScheduleTestFiles.prompt,
      folder: .newFolder)

    let run = try #require(ScheduleTestFiles.run(of: await fixture.host.openRootSession(for: request)))

    #expect(try await fixture.directory.summary(of: run.id)?.agentID == AgentCatalog.defaultAgentID)
  }

  /// The session of a firing has the title of its schedule.
  @Test func theSessionOfAFiringHasTheTitleOfItsSchedule() async throws {
    let fixture = Self.fixture(label: "title")

    let session = try await Self.openedSession(in: .newFolder, of: fixture)

    #expect(session.title == Self.title)
  }

  /// The result of a run is the full last reply of its session when its
  /// turn ends, not the cut last summary.
  @Test func theResultIsTheFullReplyOfTheTurn() async throws {
    let fixture = Self.fixture(label: "result")

    let result = try await Self.resultAfterTheTurn(of: fixture)

    #expect(result == Self.reply)
  }

  /// A turn that ends with no reply gives the result that tells it.
  @Test func aTurnWithNoReplyGivesTheEmptyResult() async throws {
    let fixture = Self.fixture(label: "no-reply", reply: nil)

    let result = try await Self.resultAfterTheTurn(of: fixture)

    #expect(result == DirectoryScheduleSessionHost.emptyResult)
  }

  /// Opens the session of one firing, ends its first turn with the cut
  /// summary, and gives the result of the run.
  ///
  /// - Parameter fixture: The host and its directory.
  /// - Returns: The result of the run.
  /// - Throws: A failed `#require` when no run started, or the error of the
  ///   end of the turn.
  private static func resultAfterTheTurn(of fixture: Fixture) async throws -> String {
    let run = try #require(
      ScheduleTestFiles.run(
        of: await fixture.host.openRootSession(for: try await request(folder: .newFolder))))
    try fixture.directory.finishTurn(of: run.id, lastSummary: summary)
    return await run.result()
  }

  /// A new folder that cannot be made gives a failed start with the reason.
  @Test func aFolderThatCannotBeMadeFailsTheStart() async throws {
    let fixture = Self.fixture(label: "fail", emptyFoldersRoot: try ScheduleTestFiles.blockedFolder())

    let start = await fixture.host.openRootSession(for: try await Self.request(folder: .newFolder))

    #expect(ScheduleTestFiles.failure(of: start) != nil)
  }

  /// A new folder that cannot be made opens no session.
  @Test func aFolderThatCannotBeMadeOpensNoSession() async throws {
    let fixture = Self.fixture(label: "none", emptyFoldersRoot: try ScheduleTestFiles.blockedFolder())

    _ = await fixture.host.openRootSession(for: try await Self.request(folder: .newFolder))

    #expect(try await fixture.directory.sessions(matching: SessionQuery()).isEmpty)
  }

  /// A mail to an open session goes into the inbox of that session.
  @Test func aMailToAnOpenSessionReachesIt() async throws {
    let fixture = Self.fixture(label: "mail")
    let session = try await Self.openedSession(in: .newFolder, of: fixture)

    _ = await fixture.host.mail(Self.mailText, toOpenSession: session.id)

    let inbox = try await fixture.directory.inbox(of: session.id, markRead: false)
    #expect(inbox.map(\.text).contains { $0.contains(Self.mailText) })
  }

  /// A mail to an open session tells that the session got it.
  @Test func aMailToAnOpenSessionIsDelivered() async throws {
    let fixture = Self.fixture(label: "delivered")
    let session = try await Self.openedSession(in: .newFolder, of: fixture)

    let isDelivered = await fixture.host.mail(Self.mailText, toOpenSession: session.id)

    #expect(isDelivered)
  }

  /// A mail to a session that is not open is not sent.
  @Test func aMailToASessionThatIsNotOpenIsNotSent() async {
    let fixture = Self.fixture(label: "closed")

    let isDelivered = await fixture.host.mail(Self.mailText, toOpenSession: ULID())

    #expect(!isDelivered)
  }
}
