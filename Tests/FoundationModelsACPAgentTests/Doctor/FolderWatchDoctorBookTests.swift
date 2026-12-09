import FolderWatch
import Foundation
import FoundationModelsExtras
import FoundationModelsRules
import Testing

@testable import FoundationModelsACPAgent

/// The doctor rows of the folder watches of the rule books of the open sessions (card `^ae15rp3`).
///
/// A rule book whose folder watch cannot start gives the warning diagnostic `FOLDER_WATCH_FAILED`
/// for each of its folders (Rules abd76bd), with the folder in `url`. The doctor gives one warning
/// row for each such folder, beside the row of the watch of the registry.
@Suite struct FolderWatchDoctorBookTests {
  /// The diagnostic of a rule book whose watch of `folder` did not start.
  ///
  /// - Parameter folder: The folder of the watch.
  /// - Returns: The diagnostic.
  private static func failedWatch(of folder: String) -> RuleDiagnostic {
    RuleDiagnostic(
      severity: .warning, kind: .folderWatchFailed, rule: nil, url: URL(fileURLWithPath: folder),
      message: "The rules folder \(folder) is read, but it does not reload live: its folder watch did not start.")
  }

  /// A diagnostic of a rule book that is not about a folder watch.
  private static let otherDiagnostic = RuleDiagnostic(
    severity: .advisory, kind: .noHint, rule: nil, url: nil, message: "A rule has no hint.")

  /// The rows of a doctor with no failed watch of the registry and the book diagnostics `diagnostics`.
  ///
  /// - Parameter diagnostics: The diagnostics of the rule books.
  /// - Returns: The rows.
  private static func rows(_ diagnostics: [RuleDiagnostic]) async -> [HealthCheck] {
    await FolderWatchDoctor(failedWatches: [], ruleBookDiagnostics: diagnostics).runHealthChecks()
  }

  /// A failed watch of a rule book gives a warning that names its folder, in the category of the
  /// folder watches, with the fix.
  @Test
  func aFailedWatchOfABookGivesAWarningThatNamesTheFolder() async {
    let rows = await Self.rows([Self.failedWatch(of: "/work/repo/.sah/rules")])

    #expect(rows.count == 1)
    let row = rows.first
    #expect(row?.status == .warning)
    #expect(row?.name == FolderWatchDoctor.ruleBookWatchName)
    #expect(row?.message.contains("/work/repo/.sah/rules") == true)
    #expect(row?.category == FolderWatchDoctor.category)
    #expect(row?.fix?.isEmpty == false)
  }

  /// Two open sessions on one folder give one row for the folder, and a second folder gives a row of
  /// its own.
  @Test
  func eachFolderGivesOneRow() async {
    let rows = await Self.rows([
      Self.failedWatch(of: "/work/repo/.sah/rules"), Self.failedWatch(of: "/work/repo/.sah/rules"),
      Self.failedWatch(of: "/work/other/.sah/rules"),
    ])

    #expect(rows.count == 2)
    #expect(rows.allSatisfy { $0.status == .warning })
    #expect(rows.contains { $0.message.contains("/work/repo/.sah/rules") })
    #expect(rows.contains { $0.message.contains("/work/other/.sah/rules") })
  }

  /// A diagnostic that is not about a folder watch gives no row, so the doctor gives its one pass row.
  @Test
  func anotherDiagnosticGivesNoRow() async {
    let rows = await Self.rows([Self.otherDiagnostic])

    #expect(rows.count == 1)
    #expect(rows.first?.status == .ok)
  }

  /// A failed watch of the registry and of a book give a row each.
  @Test
  func theRegistryAndABookGiveARowEach() async {
    let registry = FolderWatchDoctor.FailedWatch(
      name: FolderWatchDoctor.ruleFoldersWatchName,
      error: .streamNotStarted(path: "/home/me/.sah/rules"))
    let rows = await FolderWatchDoctor(
      failedWatches: [registry], ruleBookDiagnostics: [Self.failedWatch(of: "/work/repo/.sah/rules")]
    ).runHealthChecks()

    #expect(rows.map(\.name) == [FolderWatchDoctor.ruleFoldersWatchName, FolderWatchDoctor.ruleBookWatchName])
    #expect(rows.allSatisfy { $0.status == .warning })
  }
}
