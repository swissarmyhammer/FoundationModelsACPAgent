import Foundation
import FoundationModelsExtras

/// The `doctor` component of the machine id of this Mac (card ^pqkrxrw).
///
/// At its start, the scheduler of the process writes this Mac, with its id and its display
/// name, into the machines file of the user layer, and fires the schedules of this id. A Mac
/// whose hardware id does not read has no machine id: the scheduler does not start, writes no
/// machines file, and no schedule fires on this Mac. This component shows that case. It reads
/// the id with the same seams as the scheduler (``ScheduleSeams``).
public struct MachineIDDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "schedules"

  /// The one check this component states.
  private static let checkName = "the machine id of this Mac"

  /// The fix of a Mac with no machine id.
  private static let unavailableFix =
    "run the agent where it can read the IOPlatformUUID of the I/O Registry, "
    + "or move the schedules of this Mac to another Mac with updateSchedule"

  // MARK: - Stored state

  /// The source of the hardware id and the display name of this Mac.
  private let seams: ScheduleSeams

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = MachineIDDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = MachineIDDoctor.category

  /// Makes the component.
  ///
  /// - Parameter seams: The seams of the scheduler. A test gives a fixed hardware id and a
  ///   fixed name.
  public init(seams: ScheduleSeams) {
    self.seams = seams
  }

  /// Reports the one finding of the machine id.
  ///
  /// - Returns: A pass that names the id and the name of this Mac, or a warning when this Mac
  ///   has no id.
  public func runHealthChecks() async -> [HealthCheck] {
    switch MachineID.read(from: seams.hardwareID) {
    case .identified(let id):
      return [
        .ok(
          name: Self.checkName,
          message: "this Mac (\(seams.machineName)) has the machine id \(id): the scheduler writes it "
            + "into the machines file, and the schedules of this id fire here",
          category: Self.category)
      ]
    case .unavailable(let reason):
      return [.warning(name: Self.checkName, message: reason, fix: Self.unavailableFix, category: Self.category)]
    }
  }
}
