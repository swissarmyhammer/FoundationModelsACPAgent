import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The folder watch rows of the `doctor` command for one working directory (card ^ae15rp3, Part
/// C): the component loads the rule registry, opens the rule book of the working directory one
/// time, and gives the rows of ``FolderWatchDoctor`` with the diagnostics of the book.
///
/// Each watcher here has fake folder events, thus each test waits for no event of the system.
@Suite struct RuleFolderWatchDoctorTests {
  /// Makes the component over a new settings tree and working directory.
  ///
  /// - Parameters:
  ///   - label: The label of the folders of the test.
  ///   - refusesStarts: `true` for a watcher whose each start fails.
  /// - Returns: The component.
  /// - Throws: The error of the settings folders.
  private static func doctor(label: String, refusesStarts: Bool) throws -> RuleFolderWatchDoctor {
    RuleFolderWatchDoctor(
      settingsFolders: try SettingsFoldersFixture.make(label: "RuleFolderWatchDoctorTests-\(label)"),
      workingDirectory: makeResolvedDirectory(label: "RuleFolderWatchDoctorTests-\(label)-cwd"),
      folderWatcher: FolderWatcher(
        events: QuietFolderEvents(refusingStarts: refusesStarts), clock: GivenClock()))
  }

  /// With each watch started, the component gives the one pass of ``FolderWatchDoctor``.
  @Test func eachWatchThatStartsGivesThePass() async throws {
    let doctor = try Self.doctor(label: "pass", refusesStarts: false)

    let checks = await doctor.runHealthChecks()

    #expect(checks.map(\.status) == [.ok], "\(checks)")
  }

  /// A watch of the rule folders that cannot start gives the warning of the watch of the rule
  /// folders.
  @Test func aWatchThatCannotStartGivesItsWarning() async throws {
    let doctor = try Self.doctor(label: "refused", refusesStarts: true)

    let checks = await doctor.runHealthChecks()

    #expect(
      checks.contains { $0.name == FolderWatchDoctor.ruleFoldersWatchName && $0.status == .warning },
      "\(checks)")
  }

  /// The component reports in the group of ``FolderWatchDoctor``.
  @Test func theComponentIsInTheFolderWatchGroup() throws {
    let doctor = try Self.doctor(label: "group", refusesStarts: false)

    #expect(doctor.doctorCategory == FolderWatchDoctor.category)
  }
}
