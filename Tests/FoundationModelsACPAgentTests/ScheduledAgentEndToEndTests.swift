import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// A schedule from end to end through the agent (card ^m2dpj4x): the
/// `SCHEDULE.md` file of the user layer, the one scheduler of the process
/// (`ScheduleRunner` of FoundationModelsAgents) and the session directory of
/// the agent. The old scheduler of each session is gone from
/// FoundationModelsAgents, thus a schedule is a file and not a call of the
/// `agents` tool.
///
/// The scheduler waits on a clock that the test moves (``ManualScheduleClock``).
/// No test waits for real time: each wait ends on a change of the scheduler.
///
/// The agent cannot open a new root session with no client yet
/// (`AgentSessionLauncher.launchRootSession` throws `noLauncher`), thus the
/// session of a firing does not start. Card ^7d5gpam gives the agent the
/// host seam of the shared starter; then a test of the answer of the firing
/// comes here.
@Suite struct ScheduledAgentEndToEndTests {
  /// The id of the schedule.
  private static let scheduleID = "end-to-end-report"

  /// An agent whose user layer holds the schedule, with the clock of its
  /// scheduler.
  private struct Fixture {
    /// The agent.
    let agent: RoutedACPAgent

    /// The clock of the scheduler of the agent.
    let clock: ManualScheduleClock

    /// The scheduler of the agent.
    let schedules: ProcessSchedules
  }

  /// Writes the schedule in a new user layer, and makes the agent over it.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The fixture.
  /// - Throws: The error of the write or of the agent, or a failed
  ///   requirement when the agent has no scheduler.
  private static func make(label: String) async throws -> Fixture {
    let userDirectory = makeResolvedDirectory(label: "ScheduledAgentEndToEndTests-\(label)-user")
    try ScheduleTestFiles.write(id: scheduleID, in: userDirectory)
    let clock = ManualScheduleClock(start: ScheduleTestFiles.start)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "ScheduledAgentEndToEndTests-\(label)-cache"),
      userDirectory: userDirectory,
      scheduleSeams: ScheduleSeams(
        hardwareID: FixedHardwareID(text: ScheduleTestFiles.hardwareID), clock: clock))
    let schedules = try #require(agent.processSchedules)
    return Fixture(agent: agent, clock: clock, schedules: schedules)
  }

  /// Waits until the scheduler waits on its clock after its first pass, moves
  /// the clock to the time of the firing, and waits for the pass of that
  /// time. Then it stops the scheduler, so each record is saved.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The saved records.
  /// - Throws: The error of the read of the records.
  private static func recordsAfterTheFiringTime(of fixture: Fixture) async throws
    -> [ScheduleRecord]
  {
    let changes = fixture.schedules.runner.changes
    for await _ in fixture.clock.sleeps {
      break
    }
    fixture.clock.advance(to: ScheduleTestFiles.fireTime)
    for await _ in changes {
      break
    }
    await fixture.schedules.stop()
    return try await ScheduleRecordFileStore(
      folder: ProcessSchedules.recordsFolder(in: fixture.agent.home)
    ).load()
  }

  /// When the clock reaches the time of the schedule, the scheduler of the
  /// agent fires it: its record has the time of the firing.
  @Test func theScheduleFiresAtItsTime() async throws {
    let fixture = try await Self.make(label: "fires")

    let records = try await Self.recordsAfterTheFiringTime(of: fixture)

    #expect(records.map(\.lastFiring) == [ScheduleTestFiles.fireTime])
    await fixture.agent.shutdown()
  }
}
