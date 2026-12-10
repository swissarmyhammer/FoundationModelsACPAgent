import Foundation
import FoundationModelsExtras
import FoundationModelsKanban

/// The `doctor` component of the kanban files that Empty Trash removed, but that are on disk
/// again (card ^wa32pg8).
///
/// `emptyTrash` removes the log file of each purged task and comment for good. A late sync from
/// another Mac can put such a file back. The board reads each event of the file as purged, so the
/// file changes nothing on the board, but it stays on disk. Kanban gives the files
/// (`KanbanHost.purgedFiles(inFolder:)`) and prints nothing; this component prints the row.
///
/// The component reads the board of the working folder only: Kanban does not go up to a parent
/// folder. The read opens no session, takes no lock, and writes no file.
public struct KanbanPurgedFilesDoctor: Doctorable {
  /// Gives the log files of the board of a folder that Empty Trash removed, but that are on disk
  /// again: the seam of the component over `KanbanHost.purgedFiles(inFolder:)`.
  public typealias PurgedFilesReader = @Sendable (URL) async throws -> [URL]

  // MARK: - Constants

  /// The group every finding of this component belongs to.
  public static let category = "kanban"

  /// The one check this component states.
  private static let checkName = "the files that Empty Trash removed"

  /// The text between two paths in the message of a warning.
  private static let pathSeparator = ", "

  // MARK: - Stored state

  /// The working folder, which holds the board.
  private let workingDirectory: URL

  /// The reader of the returned files.
  private let purgedFiles: PurgedFilesReader

  // MARK: - Doctorable

  /// What this component is called in the doctor report.
  public let doctorName = KanbanPurgedFilesDoctor.category

  /// The group its findings belong to.
  public let doctorCategory = KanbanPurgedFilesDoctor.category

  /// Makes the component over a reader of its own.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working folder, which holds the board.
  ///   - purgedFiles: The reader of the returned files. A test gives a reader with fixed files.
  public init(workingDirectory: URL, purgedFiles: @escaping PurgedFilesReader) {
    self.workingDirectory = workingDirectory
    self.purgedFiles = purgedFiles
  }

  /// Makes the component over a Kanban host.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working folder, which holds the board.
  ///   - host: The host of the boards. The default is the one host of the process,
  ///     ``HostKanban/shared``.
  public init(workingDirectory: URL, host: KanbanHost = HostKanban.shared) {
    self.init(workingDirectory: workingDirectory) { try await host.purgedFiles(inFolder: $0) }
  }

  /// Reports the one finding of the returned files.
  ///
  /// - Returns: A pass when no file is on disk again, a warning that names each file, or an
  ///   error when the board does not read.
  public func runHealthChecks() async -> [HealthCheck] {
    do {
      return [Self.check(of: try await purgedFiles(workingDirectory), in: workingDirectory)]
    } catch {
      return [Self.failure(of: error, in: workingDirectory)]
    }
  }

  /// The finding of the returned files of one folder.
  ///
  /// - Parameters:
  ///   - files: The log files that Empty Trash removed, but that are on disk again.
  ///   - folder: The working folder.
  /// - Returns: A pass for no file, else a warning with the count and the path of each file.
  private static func check(of files: [URL], in folder: URL) -> HealthCheck {
    guard !files.isEmpty else {
      return .ok(
        name: checkName,
        message: "no kanban file that Empty Trash removed is on disk again in \(folder.path)",
        category: category)
    }
    return .warning(
      name: checkName,
      message: "\(files.count) kanban file(s) that Empty Trash removed are on disk again, for example "
        + "after a late sync from another Mac. The board ignores them: "
        + files.map(\.path).joined(separator: pathSeparator),
      fix: "empty the Trash of the board in \(folder.path) again, so that these files go away",
      category: category)
  }

  /// The finding of a board that does not read.
  ///
  /// - Parameters:
  ///   - error: The error of the read.
  ///   - folder: The working folder.
  /// - Returns: The error finding, with the reason.
  private static func failure(of error: any Error, in folder: URL) -> HealthCheck {
    .error(
      name: checkName,
      message: "the kanban board in \(folder.path) does not read: \(error.localizedDescription)",
      fix: "make the .kanban folder in \(folder.path) readable, or move a board of the old kanban "
        + "out of it",
      category: category)
  }
}
