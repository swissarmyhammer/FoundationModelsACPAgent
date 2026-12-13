import FolderWatch
import Foundation
import FoundationModelsExtras
import FoundationModelsRules
import FoundationModelsSkills

/// The folder watch rows of the rules of one working directory, for the `doctor` command (card
/// ^ae15rp3, Part C).
///
/// The command runs with no agent, thus no session holds a rule book. This component loads the
/// rule registry of the settings folders through the dotfolder watch service over the watcher of
/// the host, the same as an agent
/// (``RoutedACPAgent/loadRuleRegistry(settingsFolders:watchService:)``), opens the rule book of
/// the working directory one time, reads its diagnostics, and stops the watch of the book. The
/// rows are the rows of the starts of the watches of ``FolderWatchDoctor``: a warning for each
/// `FOLDER_WATCH_FAILED` diagnostic of the registry (a user folder) and of the book. The rows of
/// the counts of the process belong to the doctor of a running agent. It loads no model and makes
/// no network request.
public struct RuleFolderWatchDoctor: Doctorable {
  /// The session key of the rule book that the component opens.
  static let ruleBookKey = "doctor"

  /// The settings folders whose rules stack the registry reads.
  let settingsFolders: SettingsFolders

  /// The working directory whose rule book the component opens.
  let workingDirectory: URL

  /// The folder watcher of the host.
  let folderWatcher: FolderWatcher

  /// Returns when the start of the watch of a skills registry is complete. The default returns at
  /// once: the public API of Skills has no such wait, thus a report that reads the failures
  /// before the start task ends sees none. A test gives the wait of its package access.
  let awaitSkillsWatch: @Sendable (SkillsRegistry) async -> Void

  /// What this component is called in the doctor report.
  public let doctorName = FolderWatchDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = FolderWatchDoctor.category

  /// Makes the component.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders whose rules stack the registry reads.
  ///   - workingDirectory: The working directory whose rule book the component opens.
  ///   - folderWatcher: The folder watcher of the host.
  public init(settingsFolders: SettingsFolders, workingDirectory: URL, folderWatcher: FolderWatcher) {
    self.init(
      settingsFolders: settingsFolders, workingDirectory: workingDirectory,
      folderWatcher: folderWatcher, awaitSkillsWatch: { _ in })
  }

  /// Makes the component with a wait for the start of the skills watch.
  ///
  /// - Parameters:
  ///   - settingsFolders: The settings folders whose rules and skills stacks the component reads.
  ///   - workingDirectory: The working directory whose rule book the component opens.
  ///   - folderWatcher: The folder watcher of the host.
  ///   - awaitSkillsWatch: Returns when the start of the skills watch is complete.
  init(
    settingsFolders: SettingsFolders, workingDirectory: URL, folderWatcher: FolderWatcher,
    awaitSkillsWatch: @escaping @Sendable (SkillsRegistry) async -> Void
  ) {
    self.settingsFolders = settingsFolders
    self.workingDirectory = workingDirectory
    self.folderWatcher = folderWatcher
    self.awaitSkillsWatch = awaitSkillsWatch
  }

  /// Loads the registry, reads the diagnostics of the rule book of the working directory, and
  /// gives the rows of ``FolderWatchDoctor``. A registry or a book that does not load gives an
  /// error row with the error.
  ///
  /// - Returns: The findings.
  public func runHealthChecks() async -> [HealthCheck] {
    do {
      let registry = try await RoutedACPAgent.loadRuleRegistry(
        settingsFolders: settingsFolders,
        watchService: HostDotfolderWatch.service(over: folderWatcher))
      let book = try await registry.ruleBook(
        for: RuleBookContext(
          sessionKey: Self.ruleBookKey, workingFolder: workingDirectory, agent: nil))
      let diagnostics = book.diagnostics
      await book.stopWatching()
      let skillWatchFailures = await skillsWatchFailures()
      return FolderWatchDoctor(
        ruleRegistryDiagnostics: registry.catalog().diagnostics, ruleBookDiagnostics: diagnostics,
        skillWatchFailures: skillWatchFailures
      ).watchStartChecks()
    } catch {
      return [
        .error(
          name: FolderWatchDoctor.ruleFoldersWatchName,
          message: "The rules of the working directory could not load: \(error.localizedDescription)",
          fix: Self.loadFix, category: FolderWatchDoctor.category)
      ]
    }
  }

  /// The skills folders of the working directory whose watch does not start: the component makes
  /// the skills registry of the stack over the watcher of the host, reads its failures, and stops
  /// its watch. The catalog of the registry loads once, as in a session.
  ///
  /// - Returns: One failure for each folder.
  private func skillsWatchFailures() async -> [SkillsRegistry.WatchFailure] {
    let registry = SkillsRegistry(
      stack: settingsFolders.stack(for: .skills, workingDirectory: workingDirectory), mode: .open,
      watch: .service(HostDotfolderWatch.service(over: folderWatcher)))
    await awaitSkillsWatch(registry)
    let failures = await registry.watchFailures
    await registry.stopWatching()
    return failures
  }

  /// The fix of a registry or a book that does not load.
  static let loadFix = "correct the rule files that the error names, and run the doctor again"
}
