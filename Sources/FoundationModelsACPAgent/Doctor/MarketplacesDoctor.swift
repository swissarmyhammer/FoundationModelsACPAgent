import Foundation
import FoundationModelsExtras
import FoundationModelsSkills

/// The `doctor` component of the marketplaces: it shows each `state.json` of the
/// marketplace cache that the agent cannot read.
///
/// The file can have a pin of a marketplace. While it is damaged, each sync
/// keeps the installed version, because an install could replace a pinned
/// commit. The agent cannot know the lost pins, thus a person must correct or
/// delete the file. The component only reads the cache: it repairs nothing and
/// deletes nothing.
public struct MarketplacesDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "marketplaces"

  /// The check of the state files.
  private static let checkName = "the marketplace state"

  /// The name of the state file of a list.
  static let stateFileName = "state.json"

  /// The folder in the cache that has one folder for each project list. The
  /// marketplace package gives no name for it.
  static let projectListsFolderName = ".lists"

  /// A marketplace that no cache has. Its listing has no failure of its own,
  /// thus a failure in it is the failure of the state file.
  private static let probe = MarketplaceSource("https://marketplace.invalid/doctor.git")

  // MARK: - Stored state

  /// The skills marketplace cache.
  private let cacheDirectory: URL

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = MarketplacesDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = MarketplacesDoctor.category

  /// Makes the component over the cache of one home.
  ///
  /// - Parameter home: The resolved home of the agent.
  public init(home: AgentHome) {
    cacheDirectory = home.skillsMarketplaceCacheDirectory
  }

  /// Reads the state file of the user list and of each project list.
  ///
  /// - Returns: One warning for each damaged file, or one pass.
  public func runHealthChecks() async -> [HealthCheck] {
    let damaged = listFolders().filter(Self.hasDamagedState(in:))
    guard !damaged.isEmpty else {
      return [
        .ok(
          name: Self.checkName, message: "no state file in \(cacheDirectory.path) is damaged",
          category: Self.category)
      ]
    }
    return damaged.map { folder in
      let path = folder.appendingPathComponent(Self.stateFileName, isDirectory: false).path
      return .warning(
        name: Self.checkName,
        message: "\(path) cannot be read, so each sync keeps the installed version of its marketplaces",
        fix: "correct \(path), or delete it; a pin that is only in this file goes away with it",
        category: Self.category)
    }
  }

  // MARK: - The state files

  /// The folder of the user list, which is the cache itself, and then the folder
  /// of each project list, in the order of their names.
  ///
  /// - Returns: The folders.
  private func listFolders() -> [URL] {
    let lists = cacheDirectory.appendingPathComponent(Self.projectListsFolderName, isDirectory: true)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: lists.path)) ?? []
    return [cacheDirectory]
      + names.sorted().map { lists.appendingPathComponent($0, isDirectory: true) }
  }

  /// Tells if the marketplace package cannot read the state file of a list. The
  /// read opens no connection and writes nothing.
  ///
  /// - Parameter folder: The folder of the list.
  /// - Returns: `true` for a damaged file, and `false` for a good file or no file.
  private static func hasDamagedState(in folder: URL) -> Bool {
    MarketplaceStore.listings(of: [probe], cacheDirectory: folder).contains { $0.lastError != nil }
  }
}
