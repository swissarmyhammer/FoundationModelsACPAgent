import FolderWatch
import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The doctor rows of the one folder watcher of the process (card `^qytf60q`).
///
/// The user's decision: ONE `FolderWatcher` for each process. FolderWatch counts the live watchers
/// of the system service (`FolderWatcher.liveSystemWatcherCount`) and the live FSEvents streams
/// (`SystemFolderEvents.liveStreamCount`). The doctor gives an error when more than one watcher of
/// the system service is alive, and a row with the count of the streams.
@Suite struct FolderWatchDoctorCountTests {
  /// The rows of the counts of a doctor that reads `counts`.
  ///
  /// - Parameter counts: The counts of the watchers and the streams that the doctor reads.
  /// - Returns: The rows of the counts.
  private static func rows(_ counts: FolderWatchDoctor.ProcessCounts) -> [HealthCheck] {
    FolderWatchDoctor(failedWatches: [], processCounts: { counts }).processCountChecks()
  }

  /// The row of the one watcher, from `rows`.
  ///
  /// - Parameter rows: The rows of the counts.
  /// - Returns: The row of the one watcher.
  /// - Throws: When `rows` has no row of the one watcher.
  private static func watcherRow(_ rows: [HealthCheck]) throws -> HealthCheck {
    try #require(rows.first { $0.name == FolderWatchDoctor.processWatcherCheckName })
  }

  /// One watcher of the system service passes.
  @Test
  func oneSystemWatcherPasses() throws {
    let rows = Self.rows(FolderWatchDoctor.ProcessCounts(systemWatchers: 1, streams: 1))

    #expect(try Self.watcherRow(rows).status == .ok)
  }

  /// Two watchers of the system service give an error, with a fix.
  @Test
  func twoSystemWatchersGiveAnError() throws {
    let rows = Self.rows(FolderWatchDoctor.ProcessCounts(systemWatchers: 2, streams: 2))

    let row = try Self.watcherRow(rows)
    #expect(row.status == .error)
    #expect(row.fix?.isEmpty == false)
  }

  /// The row of the streams gives the count of the live FSEvents streams.
  @Test
  func theStreamRowGivesTheCountOfTheStreams() throws {
    let rows = Self.rows(FolderWatchDoctor.ProcessCounts(systemWatchers: 1, streams: 3))

    let row = try #require(rows.first { $0.name == FolderWatchDoctor.streamCountCheckName })
    #expect(row.message.contains("3"))
  }

  /// A second watcher of the system service, made on purpose beside the host watcher, makes the
  /// doctor of the live counts give an error.
  @Test
  func aSecondWatcherMadeOnPurposeGivesAnError() throws {
    let host = HostFolderWatcher.shared
    let second = FolderWatcher()

    let rows = FolderWatchDoctor(failedWatches: []).processCountChecks()

    withExtendedLifetime((host, second)) {}
    #expect(try Self.watcherRow(rows).status == .error)
  }

  /// The full report holds the rows of the counts beside the row of the starts of the watches.
  @Test
  func theReportHoldsTheRowsOfTheCounts() async {
    let counts = FolderWatchDoctor.ProcessCounts(systemWatchers: 1, streams: 1)
    let rows = await FolderWatchDoctor(failedWatches: [], processCounts: { counts }).runHealthChecks()

    #expect(
      Set(rows.map(\.name)).isSuperset(
        of: [FolderWatchDoctor.processWatcherCheckName, FolderWatchDoctor.streamCountCheckName]))
  }
}
