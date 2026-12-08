import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import FoundationModelsExtras
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// A schedule from end to end through the agent (card ^m2dpj4x): the
/// `SCHEDULE.md` file of the user layer, the one scheduler of the process
/// (`ScheduleRunner` of FoundationModelsAgents), the session directory of the
/// agent and the scripted model. The old scheduler of each session is gone
/// from FoundationModelsAgents, thus a schedule is a file and not a call of the
/// `agents` tool.
///
/// The scheduler waits on a clock that the test moves (``ManualScheduleClock``).
/// No test waits for real time: each wait ends on an event of the session
/// directory.
@Suite struct ScheduledAgentEndToEndTests {
  /// The id of the schedule.
  private static let scheduleID = "end-to-end-report"

  /// The answer of the firing run.
  private static let resultText = "FIRING-RESULT-TEXT"

  /// An agent whose user layer holds the schedule, with the clock of its
  /// scheduler.
  private struct Fixture {
    /// The agent.
    let agent: RoutedACPAgent

    /// The clock of the scheduler of the agent.
    let clock: ManualScheduleClock
  }

  /// Writes the schedule in a new user layer, and makes the agent over it,
  /// with a scripted model that answers the prompt of the schedule.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The fixture.
  /// - Throws: The error of the write or of the agent.
  private static func make(label: String) async throws -> Fixture {
    let userDirectory = makeResolvedDirectory(label: "ScheduledAgentEndToEndTests-\(label)-user")
    try ScheduleTestFiles.write(id: scheduleID, in: userDirectory)
    let clock = ManualScheduleClock(start: ScheduleTestFiles.start)
    let script: [ScriptedPassStep] = [
      .onPrompt(
        containing: ScheduleTestFiles.prompt, play: [.textDelta(resultText), .endPass]),
      .endPass,
    ]
    let agent = try await makeStubAgent(
      name: AgentClientHarness.dotfolderName,
      cacheDirectory: makeResolvedDirectory(label: "ScheduledAgentEndToEndTests-\(label)-cache"),
      userDirectory: userDirectory,
      loader: makeScriptedModelLoader(script: script),
      scheduleSeams: ScheduleSeams(
        hardwareID: FixedHardwareID(text: ScheduleTestFiles.hardwareID), clock: clock))
    return Fixture(agent: agent, clock: clock)
  }

  /// Waits until the scheduler waits on its clock after its first pass, and
  /// then moves the clock to the time of the firing.
  ///
  /// - Parameter fixture: The fixture.
  private static func moveToTheFiringTime(_ fixture: Fixture) async {
    for await _ in fixture.clock.sleeps {
      break
    }
    fixture.clock.advance(to: ScheduleTestFiles.fireTime)
  }

  /// Waits until the session `id` ends a turn with its last answer.
  ///
  /// - Parameters:
  ///   - id: The session of the firing.
  ///   - events: The events of the session directory.
  /// - Returns: The last answer, or `nil` when the events ended first.
  private static func lastAnswer(
    of id: ULID, in events: AsyncStream<SessionDirectoryEvent>
  ) async -> String? {
    for await event in events {
      if case .stateChanged(id, .idle, let summary?) = event {
        return summary
      }
    }
    return nil
  }

  /// When the clock reaches the time of the schedule, the agent starts a new
  /// root session for the firing.
  @Test func theScheduleStartsARootSessionAtItsTime() async throws {
    let fixture = try await Self.make(label: "start")
    let events = fixture.agent.sessionDirectory.events()

    await Self.moveToTheFiringTime(fixture)
    let started = await ScheduleTestFiles.nextStart(in: events)

    #expect(started?.origin == .trigger)
    await fixture.agent.shutdown()
  }

  /// The session of the firing answers the prompt of the schedule.
  @Test func theSessionOfTheFiringAnswersThePromptOfTheSchedule() async throws {
    let fixture = try await Self.make(label: "answer")
    let events = fixture.agent.sessionDirectory.events()
    await Self.moveToTheFiringTime(fixture)
    let started = try #require(await ScheduleTestFiles.nextStart(in: events))

    let answer = await Self.lastAnswer(of: started.id, in: events)

    #expect(answer?.contains(Self.resultText) == true)
    await fixture.agent.shutdown()
  }
}
