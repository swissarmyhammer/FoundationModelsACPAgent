import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// `MachineIDDoctor` (card ^pqkrxrw): the doctor row of the machine id of this
/// Mac, which the scheduler writes into the machines file of the user layer.
///
/// Each test gives the component a fixed hardware id and a fixed name, so no
/// test reads the hardware id or the computer name of the computer that runs
/// it.
struct MachineIDDoctorTests {
  // MARK: - Helpers

  /// The findings of the component over a fixed hardware id.
  ///
  /// - Parameter hardwareID: The hardware id that the source gives, or `nil`
  ///   for a source that refuses the read.
  /// - Returns: The findings.
  private static func findings(hardwareID: String?) async -> [HealthCheck] {
    await MachineIDDoctor(
      seams: ScheduleSeams(
        hardwareID: FixedHardwareID(text: hardwareID),
        clock: ManualScheduleClock(start: ScheduleTestFiles.start),
        machineName: ScheduleTestFiles.machineName)
    ).runHealthChecks()
  }

  // MARK: - The rows

  /// A Mac with a hardware id passes, and the row names its machine id.
  @Test func aMacWithAnIDPassesWithItsID() async throws {
    let checks = await Self.findings(hardwareID: ScheduleTestFiles.hardwareID)

    #expect(try checks.singleFinding(.ok).message.contains(ScheduleTestFiles.machine))
  }

  /// The pass of a Mac with a hardware id names the display name of the Mac.
  @Test func aMacWithAnIDPassesWithItsName() async throws {
    let checks = await Self.findings(hardwareID: ScheduleTestFiles.hardwareID)

    #expect(try checks.singleFinding(.ok).message.contains(ScheduleTestFiles.machineName))
  }

  /// A Mac with no hardware id is one warning that gives the reason.
  @Test func aMacWithNoIDIsAWarningWithTheReason() async throws {
    let checks = await Self.findings(hardwareID: nil)

    #expect(try checks.singleFinding(.warning).message == MachineID.unavailableReason)
  }

  /// The warning of a Mac with no hardware id has a fix.
  @Test func theWarningOfAMacWithNoIDHasAFix() async throws {
    let checks = await Self.findings(hardwareID: nil)

    #expect(try checks.singleFinding(.warning).fix?.isEmpty == false)
  }
}
