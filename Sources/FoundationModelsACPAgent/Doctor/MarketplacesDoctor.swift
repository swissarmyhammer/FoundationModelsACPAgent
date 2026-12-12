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
///
/// The component also tells if libgit2 uses the cancellable socket stream of the
/// marketplaces, and, in the process of the host, the end of the sync at launch
/// (``MarketplaceLaunchSync``): a skip or an error is a warning.
public struct MarketplacesDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "marketplaces"

  /// The check of the state files.
  static let stateCheckName = "the marketplace state"

  /// The check of the socket stream of libgit2.
  static let streamCheckName = "the cancellable git stream"

  /// The check of the sync of the marketplaces at launch.
  static let launchCheckName = "the launch sync"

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

  /// The sync of the marketplaces at the launch of the host, or `nil` when the doctor runs
  /// in a process of its own.
  private let launch: MarketplaceLaunchSync?

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = MarketplacesDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = MarketplacesDoctor.category

  /// Makes the component over the cache of one home.
  ///
  /// - Parameters:
  ///   - home: The resolved home of the agent.
  ///   - launch: The sync of the marketplaces at the launch of the host, or `nil` (the
  ///     default) when the doctor runs in a process of its own, as the `doctor` command does.
  public init(home: AgentHome, launch: MarketplaceLaunchSync? = nil) {
    cacheDirectory = home.skillsMarketplaceCacheDirectory
    self.launch = launch
  }

  /// Reads the state file of the user list and of each project list, tells if libgit2 uses
  /// the cancellable stream, and tells the end of the launch sync of the host.
  ///
  /// - Returns: One warning for each damaged state file, or one pass; the check of the
  ///   stream; and the check of the launch sync when the doctor has a launch.
  public func runHealthChecks() async -> [HealthCheck] {
    stateChecks() + [Self.streamCheck()] + (launch.map { [Self.launchCheck(of: $0.state)] } ?? [])
  }

  /// Reads the state file of the user list and of each project list.
  ///
  /// - Returns: One warning for each damaged file, or one pass.
  private func stateChecks() -> [HealthCheck] {
    let damaged = listFolders().filter(Self.hasDamagedState(in:))
    guard !damaged.isEmpty else {
      return [
        .ok(
          name: Self.stateCheckName, message: "no state file in \(cacheDirectory.path) is damaged",
          category: Self.category)
      ]
    }
    return damaged.map { folder in
      let path = folder.appendingPathComponent(Self.stateFileName, isDirectory: false).path
      return .warning(
        name: Self.stateCheckName,
        message: "\(path) cannot be read, so each sync keeps the installed version of its marketplaces",
        fix: "correct \(path), or delete it; a pin that is only in this file goes away with it",
        category: Self.category)
    }
  }

  // MARK: - The stream and the launch

  /// Tells if libgit2 uses the cancellable socket stream of the Marketplace module. The
  /// check first makes the transport of the host, as each marketplace store of the host does.
  /// Thus the check also tells if a later stream of the host replaced it.
  ///
  /// - Returns: A pass, or a warning when a cancel cannot end a call to a silent server.
  private static func streamCheck() -> HealthCheck {
    _ = SettingsProfileMarketplaces.makeTransport()
    guard LibGit2Transport.isCancellableStreamRegistered else {
      return .warning(
        name: streamCheckName,
        message:
          "libgit2 does not use the cancellable stream, so a skip, a cancel or a stop cannot end a call to a server that sends nothing",
        fix: "register no libgit2 socket stream of the host after the first marketplace store; the log tells a failed registration",
        category: category)
    }
    return .ok(
      name: streamCheckName,
      message: "libgit2 uses the cancellable stream: a skip, a cancel and a stop end a call to a server that sends nothing",
      category: category)
  }

  /// The check of the sync of the marketplaces at the launch of the host.
  ///
  /// The text of each error is the person text of ``MarketplaceSyncPersonText/of(_:)``: the id
  /// of the marketplace and the text of the typed cause, never the git error text, which can
  /// hold a token in a URL.
  ///
  /// - Parameter state: The state of the launch sync.
  /// - Returns: A pass, or a warning after a skip or an error.
  static func launchCheck(of state: MarketplaceLaunchSync.State) -> HealthCheck {
    switch state {
    case .waiting:
      return .ok(
        name: launchCheckName, message: "the sync of the marketplaces at launch did not end yet",
        category: category)
    case .synced:
      return .ok(
        name: launchCheckName, message: "the sync of the marketplaces at launch ended with no error",
        category: category)
    case .skipped(let ids):
      return .warning(
        name: launchCheckName,
        message:
          "a person skipped the sync at launch, so the host uses the installed snapshots of these marketplaces: \(ids.joined(separator: ", "))",
        fix: "nothing to do now: the sync continues in the background, and the next launch syncs again",
        category: category)
    case .failed(let errors):
      return .warning(
        name: launchCheckName,
        message:
          "the sync of the marketplaces at launch had errors, so the host uses the snapshots on the disk: \(errors.map(MarketplaceSyncPersonText.of(_:)).joined(separator: "; "))",
        fix: "correct the marketplace list or the network connection, and launch the host again",
        category: category)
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
