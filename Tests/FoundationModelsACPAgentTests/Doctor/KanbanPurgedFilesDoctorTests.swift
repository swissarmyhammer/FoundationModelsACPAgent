import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

import FoundationModelsACPAgentKanban

/// `KanbanPurgedFilesDoctor` (card ^wa32pg8): the doctor row of the kanban log files of the
/// working folder that Empty Trash removed, but that are on disk again (for example after a late
/// sync from another Mac).
///
/// Each test gives the component a reader of its own in place of `KanbanHost`, except the test of
/// the host reader, which reads a throwaway folder with no board.
struct KanbanPurgedFilesDoctorTests {
  // MARK: - Constants

  /// The names of the log files that a reader gives in the tests of a warning.
  private static let returnedFileNames = ["01M9AVNNBRNNK2RKCP3WA32PG8.jsonl", "01M9AW5YRFNHBMV9VGBPQKRXRW.jsonl"]

  /// The text of the error that a failed read gives.
  private static let readFailureText = "the log file does not read"

  // MARK: - Helpers

  /// An error of a read, with a text that the test can find in the message.
  private struct ReadFailure: LocalizedError {
    /// The text of the error.
    var errorDescription: String? { KanbanPurgedFilesDoctorTests.readFailureText }
  }

  /// The returned log files in a folder: one URL for each of ``returnedFileNames``.
  ///
  /// - Parameter folder: The working folder.
  /// - Returns: The URLs.
  private static func returnedFiles(in folder: URL) -> [URL] {
    returnedFileNames.map { folder.appendingPathComponent(".kanban/tasks/\($0)") }
  }

  /// The findings of the component over a reader that gives `files`.
  ///
  /// - Parameter files: The files that the reader gives.
  /// - Returns: The findings.
  private static func findings(givenFiles files: [URL]) async -> [HealthCheck] {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests")
    return await KanbanPurgedFilesDoctor(workingDirectory: folder) { _ in files }.runHealthChecks()
  }

  // MARK: - The rows

  /// A folder with no returned file is one pass.
  @Test func noReturnedFileIsAPass() async throws {
    let checks = await Self.findings(givenFiles: [])

    #expect(try checks.singleFinding(.ok).category == KanbanPurgedFilesDoctor.category)
  }

  /// Returned files are one warning whose message gives the count of the files.
  @Test func returnedFilesAreAWarningWithTheCount() async throws {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests-count")
    let checks = await KanbanPurgedFilesDoctor(workingDirectory: folder) { _ in
      Self.returnedFiles(in: folder)
    }.runHealthChecks()

    #expect(try checks.singleFinding(.warning).message.contains("\(Self.returnedFileNames.count)"))
  }

  /// The warning of returned files names the path of each file.
  @Test func theWarningNamesEachPath() async throws {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests-paths")
    let files = Self.returnedFiles(in: folder)
    let checks = await KanbanPurgedFilesDoctor(workingDirectory: folder) { _ in files }.runHealthChecks()

    let message = try checks.singleFinding(.warning).message
    #expect(files.allSatisfy { message.contains($0.path) })
  }

  /// The fix of the warning tells the user to empty the Trash again.
  @Test func theFixOfTheWarningIsToEmptyTheTrashAgain() async throws {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests-fix")
    let checks = await KanbanPurgedFilesDoctor(workingDirectory: folder) { _ in
      Self.returnedFiles(in: folder)
    }.runHealthChecks()

    #expect(try checks.singleFinding(.warning).fix?.contains("empty the Trash") == true)
  }

  /// The component asks the reader about the working folder, and about no other folder.
  @Test func theReaderReadsTheWorkingFolder() async throws {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests-folder")
    let checks = await KanbanPurgedFilesDoctor(workingDirectory: folder) { asked in
      asked == folder ? Self.returnedFiles(in: folder) : []
    }.runHealthChecks()

    #expect(try checks.singleFinding(.warning).category == KanbanPurgedFilesDoctor.category)
  }

  /// A read that fails is one error, and its message gives the reason.
  @Test func aFailedReadIsAnErrorWithTheReason() async throws {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests-failure")
    let checks = await KanbanPurgedFilesDoctor(workingDirectory: folder) { _ in
      throw ReadFailure()
    }.runHealthChecks()

    #expect(try checks.singleFinding(.error).message.contains(Self.readFailureText))
  }

  /// The component over the Kanban host of the process passes for a folder with no board.
  @Test func theHostReaderPassesForAFolderWithNoBoard() async throws {
    let folder = makeResolvedDirectory(label: "KanbanPurgedFilesDoctorTests-host")

    let checks = await KanbanPurgedFilesDoctor(workingDirectory: folder).runHealthChecks()

    #expect(try checks.singleFinding(.ok).category == KanbanPurgedFilesDoctor.category)
  }
}
