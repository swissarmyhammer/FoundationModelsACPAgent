import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Marketplace
import Testing

@testable import FoundationModelsACPAgent

/// `MarketplacesDoctor`: `doctor` shows each damaged `state.json` of the
/// marketplace cache, tells what to do, and changes nothing.
struct MarketplacesDoctorTests {
  /// The text of a damaged state file.
  private static let damagedText = "{ not json"

  /// Writes a state file.
  ///
  /// - Parameters:
  ///   - text: The text of the file.
  ///   - folder: The folder of the list.
  /// - Returns: The file.
  /// - Throws: The error of the folder or of the write.
  private static func writeState(_ text: String, in folder: URL) throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(
      MarketplacesDoctor.stateFileName, isDirectory: false)
    try Data(text.utf8).write(to: file)
    return file
  }

  /// The checks of the state files of a doctor.
  ///
  /// - Parameter doctor: The doctor.
  /// - Returns: The checks of the state files, in order.
  private static func stateChecks(of doctor: MarketplacesDoctor) async -> [HealthCheck] {
    await doctor.runHealthChecks().filter { $0.name == MarketplacesDoctor.stateCheckName }
  }

  /// The check of one name of a doctor.
  ///
  /// - Parameters:
  ///   - name: The name of the check.
  ///   - doctor: The doctor.
  /// - Returns: The check, or `nil` when the doctor has none of that name.
  private static func check(named name: String, of doctor: MarketplacesDoctor) async -> HealthCheck? {
    await doctor.runHealthChecks().first { $0.name == name }
  }

  /// A cache with no file, and a cache with a good state file, give one pass.
  @Test func aGoodStateOrNoStateIsOnePass() async throws {
    let home = AgentHomeFixture.make(label: "MarketplacesDoctorTests-good")
    let empty = await Self.stateChecks(of: MarketplacesDoctor(home: home))
    _ = try Self.writeState(
      #"{"version": 1, "marketplaces": {}}"#, in: home.skillsMarketplaceCacheDirectory)

    let good = await Self.stateChecks(of: MarketplacesDoctor(home: home))

    #expect(empty.map(\.status) == [.ok])
    #expect(good.map(\.status) == [.ok])
  }

  /// A damaged state of the user list and of a project list give one warning
  /// each. The warning names the file and the fix, and the file stays.
  @Test func eachDamagedStateIsAWarningAndStays() async throws {
    let home = AgentHomeFixture.make(label: "MarketplacesDoctorTests-damaged")
    let cache = home.skillsMarketplaceCacheDirectory
    let lists = cache.appendingPathComponent(
      MarketplacesDoctor.projectListsFolderName, isDirectory: true)
    let files = [
      try Self.writeState(Self.damagedText, in: cache),
      try Self.writeState(
        Self.damagedText, in: lists.appendingPathComponent("0123456789abcdef", isDirectory: true)),
    ]

    let checks = await Self.stateChecks(of: MarketplacesDoctor(home: home))

    #expect(
      checks.map(\.message)
        == files.map {
          "\($0.path) cannot be read, so each sync keeps the installed version of its marketplaces"
        })
    #expect(
      checks.map(\.fix)
        == files.map {
          "correct \($0.path), or delete it; a pin that is only in this file goes away with it"
        })
    #expect(checks.map(\.status) == [.warning, .warning])
    #expect(try files.map { try String(contentsOf: $0, encoding: .utf8) } == [Self.damagedText, Self.damagedText])
  }

  /// The doctor tells that libgit2 uses the cancellable stream of the host: a skip, a cancel
  /// and a stop then end a call to a server that sends nothing.
  @Test func theCancellableStreamIsRegistered() async {
    let doctor = MarketplacesDoctor(home: AgentHomeFixture.make(label: "MarketplacesDoctorTests-stream"))

    let check = await Self.check(named: MarketplacesDoctor.streamCheckName, of: doctor)

    #expect(check?.status == .ok)
  }

  /// A skip of the launch sync is a warning of the doctor, which names the marketplaces
  /// that use their installed snapshot.
  @Test func aSkippedLaunchSyncIsAWarning() async {
    let launch = MarketplaceLaunchSync()
    launch.skip()
    await launch.run(over: MarketplaceLaunchSyncTests.ScriptedLaunchStore(), syncing: ["skipped-one"])
    let doctor = MarketplacesDoctor(
      home: AgentHomeFixture.make(label: "MarketplacesDoctorTests-skip"), launch: launch)

    let check = await Self.check(named: MarketplacesDoctor.launchCheckName, of: doctor)

    #expect(check?.status == .warning)
    #expect(check?.message.contains("skipped-one") == true)
  }

  /// A failed launch sync is a warning of the doctor with the line of the typed cause of each
  /// marketplace, and no git error text: a token in a URL never reaches the text
  /// that a person sees.
  @Test func aFailedLaunchSyncShowsTheIdAndTheCauseOfEachMarketplace() async throws {
    let steps = MarketplaceSyncPersonTextTests.failedSteps.map { ProfileMarketplaceProgress.finished($0) }
    let launch = MarketplaceLaunchSync()
    await launch.run(
      over: MarketplaceLaunchSyncTests.ScriptedLaunchStore(steps: steps),
      syncing: MarketplaceSyncPersonTextTests.failedIds)
    let doctor = MarketplacesDoctor(
      home: AgentHomeFixture.make(label: "MarketplacesDoctorTests-failed"), launch: launch)

    let check = try #require(await Self.check(named: MarketplacesDoctor.launchCheckName, of: doctor))

    #expect(check.status == .warning)
    #expect(!check.message.contains(MarketplaceSyncPersonTextTests.token))
    #expect(!check.message.contains(MarketplaceSyncPersonTextTests.gitErrorStart))
    for id in MarketplaceSyncPersonTextTests.failedIds {
      let line = MarketplaceSyncPersonText.line(
        of: id, cause: MarketplaceSyncPersonTextTests.failedCause, keepsInstalledVersion: false)
      #expect(check.message.contains(line))
    }
  }

  /// A doctor with no launch, as in the `doctor` command, has no check of the launch sync.
  @Test func aDoctorWithNoLaunchHasNoLaunchCheck() async {
    let doctor = MarketplacesDoctor(home: AgentHomeFixture.make(label: "MarketplacesDoctorTests-none"))

    #expect(await Self.check(named: MarketplacesDoctor.launchCheckName, of: doctor) == nil)
  }
}
