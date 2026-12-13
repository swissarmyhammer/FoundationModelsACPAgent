import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import TelemetryTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The one scheduler of the process fires the schedules of this Mac by the
/// clock that the host gives (card ^6vsef6f). Each test moves a clock of its
/// own, and waits for events: no test waits for real time.
@Suite struct ProcessSchedulesTests {
  /// The id of the schedule of this Mac.
  private static let ownID = "own-report"

  /// The id of the schedule of another Mac.
  private static let otherID = "other-report"

  /// A started scheduler over a user layer that holds the schedules of a
  /// test.
  private struct Fixture {
    /// The settings folders of the test.
    let settingsFolders: SettingsFolders

    /// The directory that starts the sessions of the firings.
    let directory: InMemorySessionDirectory

    /// The clock of the scheduler.
    let clock: ManualScheduleClock

    /// The scheduler.
    let schedules: ProcessSchedules
  }

  /// Writes the schedules, makes the scheduler, and starts it.
  ///
  /// - Parameters:
  ///   - label: The label of the folders.
  ///   - machines: The `machine` key of each schedule, by id.
  /// - Returns: The started scheduler.
  /// - Throws: The error of the writes, or a failed `#require` when the
  ///   scheduler has no machine id.
  private static func started(label: String, machines: [String: String]) async throws -> Fixture {
    let settingsFolders = try ScheduleTestFiles.settingsFolders(label: "ProcessSchedulesTests-\(label)")
    // The shared starter reads the agent of each firing from the catalog: the
    // schedules name no agent, thus the user layer gives the default agent.
    try AgentFolderFixture.writeAgent(named: AgentCatalog.defaultAgentID, in: settingsFolders.home.synced)
    for (id, machine) in machines {
      try ScheduleTestFiles.write(id: id, in: settingsFolders.home.synced, machine: machine)
    }
    let directory = ScheduleTestFiles.directory(label: "ProcessSchedulesTests-\(label)")
    let clock = ManualScheduleClock(start: ScheduleTestFiles.start)
    let schedules = try #require(
      ProcessSchedules.make(
        settingsFolders: settingsFolders, directory: directory,
        lastReply: ScheduleTestFiles.lastReply(in: directory), watchService: HostDotfolderWatch.shared,
        conflictVersions: InertConflictVersionSource(),
        seams: ScheduleSeams(
          hardwareID: FixedHardwareID(text: ScheduleTestFiles.hardwareID), clock: clock,
          machineName: ScheduleTestFiles.machineName)))
    await schedules.start()
    return Fixture(
      settingsFolders: settingsFolders, directory: directory, clock: clock, schedules: schedules)
  }

  /// Waits until the scheduler waits on its clock after its first pass, then
  /// moves the clock to the time of the firings, and waits for the pass of
  /// that time: the change of the states that the pass gives.
  ///
  /// - Parameter fixture: The started scheduler.
  /// - Returns: The ids that the pass changed.
  private static func passAtTheFiringTime(of fixture: Fixture) async -> ChangedIDs? {
    let changes = fixture.schedules.runner.changes
    await TestWait.guarding("the stream loop over _ in fixture.clock.sleeps") {
      for await _ in fixture.clock.sleeps {
        break
      }
    }
    fixture.clock.advance(to: ScheduleTestFiles.fireTime)
    return await TestWait.first(of: changes, "the pass of the firing time changes the states")
  }

  /// Gives the text of each file under `folder`.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The texts.
  private static func texts(under folder: URL) -> [String] {
    let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    return (files?.allObjects as? [URL] ?? []).compactMap { try? String(contentsOf: $0, encoding: .utf8) }
  }

  /// No firing comes before the clock reaches the time of the schedule.
  @Test func noFiringComesBeforeTheTime() async throws {
    let fixture = try await Self.started(
      label: "before", machines: [Self.ownID: ScheduleTestFiles.machine])
    await TestWait.guarding("the stream loop over _ in fixture.clock.sleeps") {
      for await _ in fixture.clock.sleeps {
        break
      }
    }

    let sessions = try await fixture.directory.sessions(matching: SessionQuery())

    #expect(sessions.isEmpty)
    await fixture.schedules.stop()
  }

  /// The schedule of this Mac fires when the clock reaches its time: its
  /// session is in the directory after the pass of that time. The scheduler
  /// sends the change of that pass after the start of the firing returns,
  /// thus the read ends also when no session started.
  @Test func theScheduleOfThisMacFiresByTheClock() async throws {
    let fixture = try await Self.started(label: "fires", machines: [Self.ownID: ScheduleTestFiles.machine])

    _ = await Self.passAtTheFiringTime(of: fixture)
    let sessions = try await fixture.directory.sessions(matching: SessionQuery())

    #expect(sessions.count == 1)
    await fixture.schedules.stop()
  }

  /// A schedule of another Mac does not fire here.
  @Test func aScheduleOfAnotherMacDoesNotFireHere() async throws {
    let fixture = try await Self.started(
      label: "other",
      machines: [Self.ownID: ScheduleTestFiles.machine, Self.otherID: ScheduleTestFiles.otherMachine])

    _ = await Self.passAtTheFiringTime(of: fixture)
    let sessions = try await fixture.directory.sessions(matching: SessionQuery())

    #expect(sessions.count == 1)
    await fixture.schedules.stop()
  }

  /// The state of a schedule of another Mac is `otherMachine` (Agents 7a497dc): the scheduler
  /// shows it, and does not fire it here.
  @Test func theStateOfAScheduleOfAnotherMacIsOtherMachine() async throws {
    let fixture = try await Self.started(
      label: "states",
      machines: [Self.ownID: ScheduleTestFiles.machine, Self.otherID: ScheduleTestFiles.otherMachine])

    let state = await fixture.schedules.runner.states().first { $0.id == Self.otherID }?.state

    #expect(state == .otherMachine)
    await fixture.schedules.stop()
  }

  /// The record of a firing is in the local root of the home.
  @Test func theRecordOfAFiringIsInTheLocalRoot() async throws {
    let fixture = try await Self.started(label: "record", machines: [Self.ownID: ScheduleTestFiles.machine])
    _ = await Self.passAtTheFiringTime(of: fixture)
    await fixture.schedules.stop()

    let records = try await ScheduleRecordFileStore(
      folder: ProcessSchedules.recordsFolder(in: fixture.settingsFolders.home)
    ).load()

    #expect(records.map(\.runCount) == [1])
  }

  /// The plain hardware id is in no file of the home after a firing.
  @Test func theHardwareIDIsInNoFile() async throws {
    let fixture = try await Self.started(label: "files", machines: [Self.ownID: ScheduleTestFiles.machine])
    _ = await Self.passAtTheFiringTime(of: fixture)
    await fixture.schedules.stop()
    let home = fixture.settingsFolders.home

    let texts = Self.texts(under: home.local) + Self.texts(under: home.synced)

    #expect(!texts.contains { $0.contains(ScheduleTestFiles.hardwareID) })
  }

  /// The plain hardware id is in no log record of a start and a firing.
  @Test func theHardwareIDIsInNoLogRecord() async throws {
    try await TelemetryCapture.run(forbidding: [ScheduleTestFiles.hardwareID]) { _ in
      let fixture = try await Self.started(label: "logs", machines: [Self.ownID: ScheduleTestFiles.machine])
      _ = await Self.passAtTheFiringTime(of: fixture)
      await fixture.schedules.stop()
    }
  }

  /// One Mac of the `machines` query of the `schedules` endpoint, as a test
  /// reads it.
  private struct ListedMachine: Decodable {
    /// The display name of the Mac.
    let name: String?

    /// Whether the Mac is the Mac of the scheduler.
    let isThisMac: Bool

    /// The time of the machines file of the Mac, or `nil` when the Mac has
    /// no machines file.
    let lastSeen: String?
  }

  /// The response of the `machines` query.
  private struct MachinesResponse: Decodable {
    /// The data of the response.
    let data: [String: [ListedMachine]]
  }

  /// The `machines` query of the started scheduler gives this Mac with the
  /// name of the seams, and with the time of its machines file: the start
  /// wrote this Mac into the machines file of the user layer (card
  /// ^pqkrxrw).
  @Test func theMachinesListHoldsThisMacFromItsMachinesFile() async throws {
    let fixture = try await Self.started(label: "machines", machines: [Self.ownID: ScheduleTestFiles.machine])
    let graph = try #require(fixture.schedules.graph)

    let response = try await graph.execute(
      query: "{ machines { name isThisMac lastSeen } }", variables: [:], operationName: nil, viewer: nil)
    await fixture.schedules.stop()
    let machines = try JSONDecoder().decode(MachinesResponse.self, from: Data(response.utf8)).data["machines"]
    let thisMac = try #require(machines?.first { $0.isThisMac })

    #expect(thisMac.name == ScheduleTestFiles.machineName && thisMac.lastSeen != nil)
  }

  /// A Mac with no hardware id has no scheduler: no schedule fires on it.
  @Test func aMacWithNoHardwareIDHasNoScheduler() throws {
    let settingsFolders = try ScheduleTestFiles.settingsFolders(label: "ProcessSchedulesTests-none")

    let directory = ScheduleTestFiles.directory(label: "ProcessSchedulesTests-none")
    let schedules = ProcessSchedules.make(
      settingsFolders: settingsFolders, directory: directory,
      lastReply: ScheduleTestFiles.lastReply(in: directory), watchService: HostDotfolderWatch.shared,
      conflictVersions: InertConflictVersionSource(),
      seams: ScheduleSeams(
        hardwareID: FixedHardwareID(text: nil),
        clock: ManualScheduleClock(start: ScheduleTestFiles.start),
        machineName: ScheduleTestFiles.machineName))

    #expect(schedules == nil)
  }
}
