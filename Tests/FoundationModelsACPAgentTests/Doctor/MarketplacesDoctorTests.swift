import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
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

  /// A cache with no file, and a cache with a good state file, give one pass.
  @Test func aGoodStateOrNoStateIsOnePass() async throws {
    let home = AgentHomeFixture.make(label: "MarketplacesDoctorTests-good")
    let empty = await MarketplacesDoctor(home: home).runHealthChecks()
    _ = try Self.writeState(
      #"{"version": 1, "marketplaces": {}}"#, in: home.skillsMarketplaceCacheDirectory)

    let good = await MarketplacesDoctor(home: home).runHealthChecks()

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

    let checks = await MarketplacesDoctor(home: home).runHealthChecks()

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
}
