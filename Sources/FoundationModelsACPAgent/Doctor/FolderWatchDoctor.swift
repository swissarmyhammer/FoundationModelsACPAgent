import FolderWatch
import Foundation
import FoundationModelsExtras
import FoundationModelsRules

/// The `doctor` component of the folder watches of one agent: it names each watch that could not
/// start, and its folder (card `^4nkzmfx`).
///
/// A watch that cannot start does not stop the agent: the registry reads its files one time with
/// no watch, and the agent records the failure here. Then a change of a file in that folder is not
/// read until the agent starts again. The agent makes the component when it starts
/// (``RoutedACPAgent/folderWatchDoctor``), thus the rows tell the state of that one process. The
/// component reads no file and starts no watch.
public struct FolderWatchDoctor: Doctorable {
  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "folder watch"

  /// The name of the watch of the user rule folders of the rule registry.
  public static let ruleFoldersWatchName = "the watch of the rule folders"

  /// The name of the row of a folder of a rule book of an open session whose watch did not start.
  public static let ruleBookWatchName = "the watch of the rule folders of a session"

  /// The name of the pass row, when each watch started.
  private static let checkName = "the folder watches"

  /// The action that answers a watch that could not start. FSEvents gives no reason, and its
  /// likely cause is too many FSEvents streams on the computer (`FolderWatchError`).
  private static let fix =
    "start the agent again; if the watch stays off, stop other programs that watch many folders"

  // MARK: - Stored state

  /// One watch that could not start.
  public struct FailedWatch: Sendable, Equatable {
    /// What the watch is called in the doctor report, for example ``ruleFoldersWatchName``.
    public let name: String

    /// The error of the start. Its path is the folder that the watch could not start.
    public let error: FolderWatchError

    /// Makes the record of one watch that could not start.
    ///
    /// - Parameters:
    ///   - name: What the watch is called in the doctor report.
    ///   - error: The error of the start.
    public init(name: String, error: FolderWatchError) {
      self.name = name
      self.error = error
    }
  }

  /// Each watch that could not start, in the order of the starts.
  public let failedWatches: [FailedWatch]

  /// The diagnostics of the rule books of the open sessions. Each `FOLDER_WATCH_FAILED` diagnostic
  /// (Rules abd76bd) names a folder of a book whose watch did not start; the other diagnostics give
  /// no row here.
  public let ruleBookDiagnostics: [RuleDiagnostic]

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = FolderWatchDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = FolderWatchDoctor.category

  /// Makes the component over the watches that could not start.
  ///
  /// - Parameters:
  ///   - failedWatches: Each watch that could not start. None when each watch started.
  ///   - ruleBookDiagnostics: The diagnostics of the rule books of the open sessions. The default
  ///     is none.
  public init(failedWatches: [FailedWatch], ruleBookDiagnostics: [RuleDiagnostic] = []) {
    self.failedWatches = failedWatches
    self.ruleBookDiagnostics = ruleBookDiagnostics
  }

  /// The `FOLDER_WATCH_FAILED` diagnostics of the rule books, one for each folder, in the order of
  /// the first diagnostic of each folder: two sessions on one folder give one row.
  private var failedBookWatches: [RuleDiagnostic] {
    var folders: Set<String> = []
    return ruleBookDiagnostics.filter { diagnostic in
      diagnostic.kind == .folderWatchFailed && folders.insert(diagnostic.url?.path ?? diagnostic.message).inserted
    }
  }

  /// Gives one warning for each watch that could not start, or one pass.
  ///
  /// - Returns: The findings.
  public func runHealthChecks() async -> [HealthCheck] {
    let failedBookWatches = failedBookWatches
    guard !failedWatches.isEmpty || !failedBookWatches.isEmpty else {
      return [
        .ok(name: Self.checkName, message: "each folder watch started", category: Self.category)
      ]
    }
    let registryRows = failedWatches.map { failed in
      HealthCheck.warning(
        name: failed.name,
        message: "\(failed.error.description) The files were read one time, and a change is not "
          + "read until the agent starts again.",
        fix: Self.fix, category: Self.category)
    }
    let bookRows = failedBookWatches.map { diagnostic in
      HealthCheck.warning(
        name: Self.ruleBookWatchName,
        message: "\(diagnostic.message) A change is not read until the session starts again.",
        fix: Self.fix, category: Self.category)
    }
    return registryRows + bookRows
  }
}
