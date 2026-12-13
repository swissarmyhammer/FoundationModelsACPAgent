import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// A schedule from end to end through the agent (cards ^m2dpj4x, ^mjb8t4v):
/// the `SCHEDULE.md` file of the user layer, the one scheduler of the process
/// (`ScheduleRunner` of FoundationModelsAgents), the host of the schedule
/// sessions, and the session directory of the agent. The firing opens a root
/// session with no client, the session runs the prompt of the schedule
/// against the stub model, and a person finds the session in the session
/// list later.
///
/// The scheduler waits on a clock that the test moves (``ManualScheduleClock``).
/// No test waits for real time: each wait ends on a change of the scheduler.
@Suite(.closesHarnesses) struct ScheduledAgentEndToEndTests {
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

    /// The folder of the session of each firing: the schedule has no
    /// `folder` key, thus each firing opens its session in the new empty
    /// folder of the schedule.
    var firingFolder: URL {
      ProcessSchedules.emptyFoldersFolder(in: agent.home)
        .appendingPathComponent(ScheduledAgentEndToEndTests.scheduleID, isDirectory: true)
    }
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
    // The schedule names no agent, thus the default agent. The shared starter of
    // FoundationModelsAgents fires only an agent that the catalog defines, thus the root
    // `AGENT.md` of the user layer defines the default agent.
    try AgentFolderFixture.writeAgent(named: AgentCatalog.defaultAgentID, in: userDirectory)
    let clock = ManualScheduleClock(start: ScheduleTestFiles.start)
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "ScheduledAgentEndToEndTests-\(label)-cache"),
      // The Router records each session durably, so the session list reads its record.
      recordingsDirectory: makeResolvedDirectory(
        label: "ScheduledAgentEndToEndTests-\(label)-recordings"),
      userDirectory: userDirectory,
      scheduleSeams: ScheduleSeams(
        hardwareID: FixedHardwareID(text: ScheduleTestFiles.hardwareID), clock: clock,
        machineName: ScheduleTestFiles.machineName))
    let schedules = try #require(agent.processSchedules)
    return Fixture(agent: agent, clock: clock, schedules: schedules)
  }

  /// Waits until the scheduler waits on its clock after its first pass, moves
  /// the clock to the time of the firing, and waits for the change of the
  /// scheduler that ends the firing: the schedule has a result and no live
  /// run.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The state of the schedule after its firing.
  /// - Throws: A failed requirement when the changes end before the firing
  ///   ends.
  private static func stateAfterTheFiring(of fixture: Fixture) async throws -> ScheduleState {
    let runner = fixture.schedules.runner
    let changes = runner.changes
    await TestWait.guarding("the stream loop over _ in fixture.clock.sleeps") {
      for await _ in fixture.clock.sleeps {
        break
      }
    }
    fixture.clock.advance(to: ScheduleTestFiles.fireTime)
    let fired = await TestWait.guarding("the schedule \(scheduleID) has a result and no live run") {
      () -> ScheduleState? in
      for await _ in changes {
        if let state = await runner.state(of: scheduleID), state.lastResult != nil,
          state.liveRunID == nil
        {
          return state
        }
      }
      return nil
    }
    if let fired {
      return fired
    }
    return try #require(await runner.state(of: scheduleID))
  }

  /// The session of the firing is in the session list of the agent, in the
  /// folder of the schedule.
  @Test func theSessionOfTheFiringIsInTheSessionList() async throws {
    let fixture = try await Self.make(label: "list")
    _ = try await Self.stateAfterTheFiring(of: fixture)
    _ = try await fixture.agent.initialize(AgentClientHarness.makeInitializeRequest())

    let listed = try await fixture.agent.listSessions(
      ListSessionsRequest(cwd: AbsolutePath(rawValue: fixture.firingFolder.path)))

    #expect(listed.sessions.count == 1)
    await fixture.agent.shutdown()
  }

  /// The result of the firing is the answer of its session: the stub model
  /// answers with the prompt of the schedule.
  @Test func theResultOfTheFiringIsTheAnswerOfItsSession() async throws {
    let fixture = try await Self.make(label: "answer")

    let state = try await Self.stateAfterTheFiring(of: fixture)

    #expect(
      state.lastResult?.contains(ScheduleTestFiles.prompt) == true,
      "The result of the firing: \(state.lastResult ?? "none")")
    await fixture.agent.shutdown()
  }
}
