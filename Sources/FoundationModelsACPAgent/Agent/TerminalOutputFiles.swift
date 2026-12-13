import Foundation
import FoundationModelsACP
import FoundationModelsExtras

/// The one place that makes a `SessionMergeEngine` of the agent, with the output of each terminal in a
/// private file and not in memory.
///
/// A terminal can write much output, for example a build log. An engine with no file source keeps each byte in memory,
/// so the memory of the agent grows with the size of the output. Each engine of the agent comes from
/// ``engine(replaying:in:)``, and none uses the default engine.
///
/// The files are in `terminal-output` in the folder of this process (``ProcessThrowawayFolder``). The engine
/// deletes a file when no copy of the engine or of its entries uses it, so a file never lives longer than the history
/// that holds it, and the history never lives longer than its session. A crash can leave files. The first use of
/// ``ProcessThrowawayFolder`` in the next process removes the folder of each process that does not run now. Only the
/// user can use the folder and each file (`ToolOutputFile`).
enum TerminalOutputFiles {
  /// The name of the folder of the files, in the folder of the process.
  static let folderName = "terminal-output"

  /// The folder of the files of this process.
  ///
  /// - Throws: The error of the folder of the process.
  static func folder() throws -> URL {
    try ProcessThrowawayFolder.current().appendingPathComponent(folderName, isDirectory: true)
  }

  /// The function that gives the engine a new empty file for the output of a terminal. Each call gives another file.
  ///
  /// - Parameter folder: The folder of the files, or `nil` for ``folder()``.
  /// - Returns: The function. It throws when the file cannot be made; the engine then shows the loss in
  ///   `AccumulatedTerminal.outputFailure`.
  static func factory(in folder: URL? = nil) -> @Sendable (TerminalId) throws -> URL {
    { terminal in
      let place = try folder ?? Self.folder()
      return try ToolOutputFile.create(in: place, named: terminal.rawValue).url
    }
  }

  /// Makes an engine that keeps the output of each terminal in files.
  ///
  /// - Parameters:
  ///   - updates: The updates that the engine applies first, in order.
  ///   - folder: The folder of the files, or `nil` for ``folder()``.
  /// - Returns: The engine.
  static func engine(
    replaying updates: some Sequence<SessionUpdate>,
    in folder: URL? = nil
  ) -> SessionMergeEngine {
    SessionMergeEngine(replaying: updates, terminalOutputFile: factory(in: folder))
  }

  /// Makes an empty engine that keeps the output of each terminal in files.
  ///
  /// - Parameter folder: The folder of the files, or `nil` for ``folder()``.
  /// - Returns: The engine.
  static func engine(in folder: URL? = nil) -> SessionMergeEngine {
    SessionMergeEngine(terminalOutputFile: factory(in: folder))
  }
}
