import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsAgents
import Testing

@testable import FoundationModelsACPAgent

/// The record of each schedule of this Mac is one JSON file in the local root
/// of the home (card ^6vsef6f).
@Suite struct ScheduleRecordFileStoreTests {
  /// Makes a record from its stored fields, as the store reads it.
  ///
  /// - Parameters:
  ///   - id: The id of the schedule.
  ///   - runCount: The run count.
  /// - Returns: The record.
  /// - Throws: The error of the decoder.
  private static func record(id: String, runCount: Int) throws -> ScheduleRecord {
    let json = #"{"id":"\#(id)","created":0,"runCount":\#(runCount),"skippedCount":0,"missedCount":0}"#
    return try JSONDecoder().decode(ScheduleRecord.self, from: Data(json.utf8))
  }

  /// Makes a store over a new folder.
  ///
  /// - Parameter label: The label of the folder.
  /// - Returns: The store.
  private static func store(label: String) -> ScheduleRecordFileStore {
    ScheduleRecordFileStore(
      folder: makeResolvedDirectory(label: "ScheduleRecordFileStoreTests-\(label)")
        .appendingPathComponent("records", isDirectory: true))
  }

  /// A saved record loads back.
  @Test func aSavedRecordLoadsBack() async throws {
    let store = Self.store(label: "load")
    let record = try Self.record(id: "daily", runCount: 2)

    try await store.save(record)

    #expect(try await store.load() == [record])
  }

  /// A save replaces the saved record with the same id.
  @Test func aSaveReplacesTheRecordWithTheSameID() async throws {
    let store = Self.store(label: "replace")
    try await store.save(try Self.record(id: "daily", runCount: 1))
    let later = try Self.record(id: "daily", runCount: 2)

    try await store.save(later)

    #expect(try await store.load() == [later])
  }

  /// A delete removes the record of each named schedule, and keeps the
  /// others. An id with no record is no error.
  @Test func aDeleteRemovesOnlyTheNamedRecords() async throws {
    let store = Self.store(label: "delete")
    let kept = try Self.record(id: "weekly", runCount: 1)
    try await store.save(try Self.record(id: "daily", runCount: 1))
    try await store.save(kept)

    try await store.delete(["daily", "never-saved"])

    #expect(try await store.load() == [kept])
  }

  /// A store whose folder is not there has no record.
  @Test func aMissingFolderHasNoRecord() async throws {
    #expect(try await Self.store(label: "missing").load().isEmpty)
  }

  /// A file that does not decode does not stop the read of the other
  /// records.
  @Test func aDamagedFileDoesNotStopTheOtherRecords() async throws {
    let store = Self.store(label: "damaged")
    let record = try Self.record(id: "daily", runCount: 1)
    try await store.save(record)
    try Data("not a record".utf8).write(to: store.file(of: "damaged"))

    #expect(try await store.load() == [record])
  }

  /// The records are in the local root of the home, not in the synced root.
  @Test func theRecordsAreInTheLocalRoot() {
    let home = AgentHomeFixture.make(label: "ScheduleRecordFileStoreTests-home")

    let folder = ProcessSchedules.recordsFolder(in: home)

    #expect(folder.path.hasPrefix(home.local.path))
  }
}
