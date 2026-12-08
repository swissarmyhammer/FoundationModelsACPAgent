import Foundation
import FoundationModelsAgents

/// Stores the record of each schedule that this Mac fires: one JSON file for
/// each schedule, `<folder>/<schedule id>.json` (card ^6vsef6f).
///
/// A record is a fact of this Mac: when it first saw the schedule, its
/// firings, its runs and its results. Thus the folder is in the local root of
/// the home (``AgentHome/local``), outside each synced folder and outside
/// each git work tree (``ProcessSchedules/recordsFolder(in:)``). The synced
/// `SCHEDULE.md` file never holds a record.
///
/// `ScheduleRunner` of FoundationModelsAgents reads each record one time,
/// when it starts, and then saves each record that changes, in full.
struct ScheduleRecordFileStore: ScheduleStateStore {
  /// The extension of the file of one record.
  static let fileExtension = "json"

  /// The folder of the record files.
  let folder: URL

  /// Gives the file of the record of the schedule `id`.
  ///
  /// The id of a schedule is the name of its folder, a valid agent id of
  /// FoundationModelsAgents, thus it is one safe path component.
  ///
  /// - Parameter id: The id of the schedule.
  /// - Returns: The file.
  func file(of id: String) -> URL {
    folder.appendingPathComponent(id, isDirectory: false)
      .appendingPathExtension(Self.fileExtension)
  }

  /// Reads each saved record.
  ///
  /// A file that does not decode is not a record: the read logs its name and
  /// goes on, so one damaged file does not stop each other schedule. The
  /// runner then sees that schedule for the first time again.
  ///
  /// - Returns: The records, in no order. None when the folder is not there.
  /// - Throws: The error of the file system when the folder does not list.
  func load() async throws -> [ScheduleRecord] {
    // A missing folder is expected: this Mac fired no schedule yet.
    guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil)
    return files.filter { $0.pathExtension == Self.fileExtension }.compactMap(Self.record(in:))
  }

  /// Saves one record in place of the saved record with the same id.
  ///
  /// - Parameter record: The record.
  /// - Throws: The error of the encoder or of the file system.
  func save(_ record: ScheduleRecord) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(record).write(to: file(of: record.id), options: .atomic)
  }

  /// Deletes the record file of each schedule of `ids`. The runner calls it
  /// at the empty of the Trash, for a schedule whose file is gone for good.
  /// An id with no file is no error.
  ///
  /// - Parameter ids: The ids of the schedules.
  /// - Throws: The error of the file system for a file that is there and
  ///   does not go.
  func delete(_ ids: [String]) async throws {
    for id in ids {
      let file = file(of: id)
      guard FileManager.default.fileExists(atPath: file.path) else { continue }
      try FileManager.default.removeItem(at: file)
    }
  }

  /// Reads the record of one file.
  ///
  /// - Parameter file: The file.
  /// - Returns: The record, or `nil` after a logged failure.
  private static func record(in file: URL) -> ScheduleRecord? {
    do {
      return try JSONDecoder().decode(ScheduleRecord.self, from: Data(contentsOf: file))
    } catch {
      ACPAgentTelemetry.logger(.schedules).error(
        "A schedule record file did not read. The scheduler sees its schedule as new.",
        metadata: [
          ACPAgentTelemetry.LogMetadataKey.scheduleId: "\(file.deletingPathExtension().lastPathComponent)",
          ACPAgentTelemetry.LogMetadataKey.errorType:
            "\(ACPAgentTelemetry.errorTypeName(of: error))",
        ])
      return nil
    }
  }
}
