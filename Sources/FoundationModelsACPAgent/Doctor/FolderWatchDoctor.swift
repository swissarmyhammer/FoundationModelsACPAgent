import FolderWatch
import Foundation
import FoundationModelsExtras
import FoundationModelsRules
import FoundationModelsSkills

/// The `doctor` component of the folder watches of one agent: it names each watch that could not
/// start, and its folder (card `^4nkzmfx`). It also proves that the process has ONE folder watcher
/// of the system (card `^qytf60q`).
///
/// A watch that cannot start does not stop the agent: the rule registry reads its files one time,
/// and its catalog has one `FOLDER_WATCH_FAILED` diagnostic for each folder whose watch did not
/// start (Rules 28eefb1). The component gives a row for each such folder. Then a change of a file
/// in that folder is not read until the agent starts again. The agent makes the component when it
/// starts
/// (``RoutedACPAgent/folderWatchDoctor``), thus the rows tell the state of that one process. The
/// component reads no file and starts no watch.
///
/// The decision of the user is ONE `FolderWatcher` for each process: each package that watches
/// folders gets the host watcher (``HostFolderWatcher/shared``). The component reads the counts of
/// FolderWatch when the report runs (``ProcessCounts/live``): it gives an error when more than one
/// watcher of the system is alive, and a row with the number of the live FSEvents streams.
public struct FolderWatchDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "folder watch"

  /// The name of the watch of the user rule folders of the rule registry.
  public static let ruleFoldersWatchName = "the watch of the rule folders"

  /// The name of the row of a folder of a rule book of an open session whose watch did not start.
  public static let ruleBookWatchName = "the watch of the rule folders of a session"

  /// The name of the row of a skills folder whose watch did not start.
  public static let skillFoldersWatchName = "the watch of the skills folders"

  /// The name of the pass row, when each watch started.
  private static let checkName = "the folder watches"

  /// The name of the row of the number of the folder watchers of the system in the process.
  public static let processWatcherCheckName = "the one folder watcher of the process"

  /// The name of the row of the number of the live FSEvents streams of the process.
  public static let streamCountCheckName = "the FSEvents streams of the process"

  /// The action that answers more than one folder watcher of the system. Each watcher has its own
  /// FSEvents streams, and FolderWatch logs a warning when a second watcher starts.
  private static let oneWatcherFix =
    "give the one FolderWatcher of the host to each package that watches folders; "
    + "the log of FolderWatch names the second watcher"

  /// The action that answers a watch that could not start. FSEvents gives no reason, and its
  /// likely cause is too many FSEvents streams on the computer (`FolderWatchError`).
  private static let fix =
    "start the agent again; if the watch stays off, stop other programs that watch many folders"

  // MARK: - Stored state

  /// The counts of FolderWatch that tell how many folder watchers and FSEvents streams the process
  /// has.
  public struct ProcessCounts: Sendable, Equatable {
    /// The number of live `FolderWatcher` instances whose service is the system service
    /// (`FolderWatcher.liveSystemWatcherCount`). It is 1 at steady state.
    public let systemWatchers: Int

    /// The number of the FSEvents streams that started and did not end, in all the watchers of the
    /// process (`SystemFolderEvents.liveStreamCount`).
    public let streams: Int

    /// Makes the counts.
    ///
    /// - Parameters:
    ///   - systemWatchers: The number of live folder watchers of the system service.
    ///   - streams: The number of live FSEvents streams.
    public init(systemWatchers: Int, streams: Int) {
      self.systemWatchers = systemWatchers
      self.streams = streams
    }

    /// The counts of the process now, from FolderWatch.
    ///
    /// A watcher that was just released can stay alive for a moment while a job on one of its
    /// queues holds it, so read the counts after the host is up, not during a release.
    public static var live: ProcessCounts {
      ProcessCounts(
        systemWatchers: FolderWatcher.liveSystemWatcherCount, streams: SystemFolderEvents.liveStreamCount)
    }
  }

  /// The diagnostics of the catalog of the rule registry of the process. Each
  /// `FOLDER_WATCH_FAILED` diagnostic names a user folder of the registry whose watch did not
  /// start; the other diagnostics give no row here.
  public let ruleRegistryDiagnostics: [RuleDiagnostic]

  /// The diagnostics of the rule books of the open sessions. Each `FOLDER_WATCH_FAILED` diagnostic
  /// (Rules abd76bd) names a folder of a book whose watch did not start; the other diagnostics give
  /// no row here.
  public let ruleBookDiagnostics: [RuleDiagnostic]

  /// The skills folders whose watch did not start (`SkillsRegistry.watchFailures`). Each entry
  /// names a folder and the reason; a registry whose watch runs gives none.
  public let skillWatchFailures: [SkillsRegistry.WatchFailure]

  /// Reads the counts of the folder watchers and the streams of the process when the report runs.
  private let processCounts: @Sendable () -> ProcessCounts

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = FolderWatchDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = FolderWatchDoctor.category

  /// Makes the component over the diagnostics of the rule registry and of the rule books.
  ///
  /// - Parameters:
  ///   - ruleRegistryDiagnostics: The diagnostics of the catalog of the rule registry of the
  ///     process. The default is none.
  ///   - ruleBookDiagnostics: The diagnostics of the rule books of the open sessions. The default
  ///     is none.
  ///   - skillWatchFailures: The skills folders whose watch did not start. The default is none.
  ///   - processCounts: Reads the counts of the folder watchers and the streams of the process. The
  ///     default reads FolderWatch (``ProcessCounts/live``). A test gives fixed counts.
  public init(
    ruleRegistryDiagnostics: [RuleDiagnostic] = [], ruleBookDiagnostics: [RuleDiagnostic] = [],
    skillWatchFailures: [SkillsRegistry.WatchFailure] = [],
    processCounts: @escaping @Sendable () -> ProcessCounts = { .live }
  ) {
    self.ruleRegistryDiagnostics = ruleRegistryDiagnostics
    self.ruleBookDiagnostics = ruleBookDiagnostics
    self.skillWatchFailures = skillWatchFailures
    self.processCounts = processCounts
  }

  /// The `FOLDER_WATCH_FAILED` diagnostics of `diagnostics`, one for each folder, in the order of
  /// the first diagnostic of each folder: two sessions on one folder give one row.
  ///
  /// - Parameter diagnostics: The diagnostics of the registry or of the rule books.
  /// - Returns: One diagnostic for each folder whose watch did not start.
  private static func failedFolderWatches(in diagnostics: [RuleDiagnostic]) -> [RuleDiagnostic] {
    var folders: Set<String> = []
    return diagnostics.filter { diagnostic in
      diagnostic.kind == .folderWatchFailed
        && folders.insert(diagnostic.url?.path ?? diagnostic.message).inserted
    }
  }

  /// The warning rows of the folders whose watch did not start.
  ///
  /// - Parameters:
  ///   - diagnostics: The diagnostics of the registry or of the rule books.
  ///   - name: The name of each row.
  ///   - restart: What starts again before a change is read: the agent or the session.
  /// - Returns: One warning for each folder.
  private static func failedFolderRows(
    in diagnostics: [RuleDiagnostic], name: String, restart: String
  ) -> [HealthCheck] {
    failedFolderWatches(in: diagnostics).map { diagnostic in
      HealthCheck.warning(
        name: name,
        message: "\(diagnostic.message) A change is not read until the \(restart) starts again.",
        fix: fix, category: category)
    }
  }

  /// Gives the rows of the starts of the watches (``watchStartChecks()``), then the rows of the
  /// counts of the process (``processCountChecks()``).
  ///
  /// - Returns: The findings.
  public func runHealthChecks() async -> [HealthCheck] {
    watchStartChecks() + processCountChecks()
  }

  /// Gives one warning for each watch that could not start, or one pass.
  ///
  /// - Returns: The rows of the starts of the watches.
  func watchStartChecks() -> [HealthCheck] {
    let rows =
      Self.failedFolderRows(in: ruleRegistryDiagnostics, name: Self.ruleFoldersWatchName, restart: "agent")
      + Self.failedFolderRows(in: ruleBookDiagnostics, name: Self.ruleBookWatchName, restart: "session")
      + skillWatchFailures.map { failure in
        HealthCheck.warning(
          name: Self.skillFoldersWatchName,
          message:
            "The watch of the skills folder \(failure.folder.path) did not start: \(failure.reason). "
            + "A change is not read until the session starts again.",
          fix: Self.fix, category: Self.category)
      }
    guard rows.isEmpty else { return rows }
    return [.ok(name: Self.checkName, message: "each folder watch started", category: Self.category)]
  }

  /// Gives the row of the folder watchers of the system, an error when more than one is alive, and
  /// the row of the number of the live FSEvents streams.
  ///
  /// - Returns: The rows of the counts of the process.
  func processCountChecks() -> [HealthCheck] {
    let counts = processCounts()
    return [Self.watcherCheck(counts.systemWatchers), Self.streamCheck(counts.streams)]
  }

  /// The row of the folder watchers of the system: a pass for one or none, an error for more.
  ///
  /// - Parameter systemWatchers: The number of live folder watchers of the system service.
  /// - Returns: The row.
  private static func watcherCheck(_ systemWatchers: Int) -> HealthCheck {
    let message = "folder watchers of the system in the process: \(systemWatchers)"
    guard systemWatchers > 1 else {
      return .ok(name: processWatcherCheckName, message: message, category: category)
    }
    return .error(
      name: processWatcherCheckName,
      message: "\(message). The process must have one, because each watcher has its own FSEvents streams.",
      fix: oneWatcherFix, category: category)
  }

  /// The row of the number of the live FSEvents streams of the process.
  ///
  /// - Parameter streams: The number of live FSEvents streams.
  /// - Returns: The row.
  private static func streamCheck(_ streams: Int) -> HealthCheck {
    .ok(
      name: streamCountCheckName, message: "live FSEvents streams in the process: \(streams)",
      category: category)
  }
}
