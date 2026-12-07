import Darwin
import Foundation

@testable import FoundationModelsACPAgent

/// The output files of a shell store, for the suites that read what Multitool stored: each regular
/// file below `<store>/output/` (``ShellStorePermissions/outputName``). A symbolic link is not a
/// file here.
enum ShellOutputFiles {
  /// Each regular file below the `output` folder of a store.
  ///
  /// - Parameter store: The store folder.
  /// - Returns: The files.
  /// - Throws: When the output folder does not read.
  static func files(in store: URL) throws -> [URL] {
    let output = store.appendingPathComponent(ShellStorePermissions.outputName)
    return try FileManager.default.subpathsOfDirectory(atPath: output.path)
      .map { output.appendingPathComponent($0) }
      .filter { item in
        var status = stat()
        return lstat(item.path, &status) == 0 && status.st_mode & S_IFMT == S_IFREG
      }
  }
}
