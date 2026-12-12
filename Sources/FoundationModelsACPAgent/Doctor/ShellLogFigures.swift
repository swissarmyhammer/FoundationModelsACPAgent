import Darwin
import Foundation

/// The number and the size of the shell output files in the local root of a home, for the `doctor`
/// command.
///
/// The shell store of each project keeps the output of each command in its own files in
/// `<store>/output/`, and nothing removes them; the file `log` of an earlier version can also be
/// there. So the person sees here how much disk they use. The read takes the size of each file
/// from the file system. It reads no content and removes nothing.
struct ShellLogFigures: Equatable {
  /// The name of the file with the output of the commands of an earlier version of Multitool.
  /// Nothing reads it now, and nothing removes it.
  static let logName = "log"

  /// The name of the folder with the output of each command. Multitool gives the name
  /// (`ShellState.allOutputDirectory`), and gives no public way to read it.
  static let outputName = "output"

  /// The folder that holds the store of each project.
  let directory: URL

  /// The number of output files.
  private(set) var count = 0

  /// The size of the output files together, in bytes.
  private(set) var byteCount: Int64 = 0

  /// The folders that could not be read.
  private(set) var unreadable: [URL] = []

  /// Reads the figures of a home. An absent folder has no output file.
  ///
  /// - Parameter home: The home.
  /// - Returns: The figures.
  static func read(of home: AgentHome) -> ShellLogFigures {
    var figures = ShellLogFigures(directory: home.projectStatesDirectory)
    for project in figures.items(of: figures.directory) {
      let store = project.appendingPathComponent(AgentHome.shellFolderName, isDirectory: true)
      for item in figures.items(of: store) {
        switch item.lastPathComponent {
        case logName:
          figures.add(item)
        case outputName:
          figures.addEachFile(in: item)
        default:
          continue
        }
      }
    }
    return figures
  }

  /// The text of the figures for the report.
  var message: String {
    let size = byteCount.formatted(
      .byteCount(style: .file, spellsOutZero: false).locale(Locale(identifier: "en_US_POSIX")))
    let logs =
      "shell output files: \(count), total size: \(size), "
      + "in the folder of each project in \(directory.path)"
    guard !unreadable.isEmpty else {
      return logs
    }
    return logs + "; not readable: " + unreadable.map(\.path).joined(separator: ", ")
  }

  /// The items of a folder. A folder that does not read goes to ``unreadable``.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The items, or an empty list for an absent folder and for a folder that does not
  ///   read.
  private mutating func items(of folder: URL) -> [URL] {
    do {
      return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        .map { folder.appendingPathComponent($0) }
    } catch CocoaError.fileReadNoSuchFile {
      return []
    } catch {
      unreadable.append(folder)
      return []
    }
  }

  /// Adds each regular file below an output folder. A folder that does not read goes to
  /// ``unreadable``. A symbolic link is not followed.
  ///
  /// - Parameter folder: The output folder of a store.
  private mutating func addEachFile(in folder: URL) {
    for item in items(of: folder) {
      var status = stat()
      guard lstat(item.path, &status) == 0 else {
        unreadable.append(item)
        continue
      }
      switch status.st_mode & S_IFMT {
      case S_IFDIR: addEachFile(in: item)
      case S_IFREG: add(item)
      default: continue
      }
    }
  }

  /// Adds one output file. A file that does not read goes to ``unreadable``.
  ///
  /// - Parameter log: The file.
  private mutating func add(_ log: URL) {
    guard let size = try? log.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
      unreadable.append(log)
      return
    }
    count += 1
    byteCount += Int64(size)
  }
}
