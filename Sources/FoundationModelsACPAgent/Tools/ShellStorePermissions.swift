import Darwin
import Foundation

/// The file modes of one shell store folder: only the user can read the output of the commands.
///
/// The output of a command can have secrets. The shell capability of Multitool writes the output
/// of each command to its own files in `<store>/output/<folder of the state>/`, and makes a new
/// folder and a new file there for the user only. It keeps the mode of a folder that is there. So
/// the agent makes the store folder itself, with its mode, before the store opens
/// (``prepare()``), and corrects the mode of an `output` folder that is there, also in a folder of
/// the user. The file `log` of an earlier version holds the output of earlier commands; nothing
/// reads or removes it, and the agent also corrects its mode.
///
/// A symbolic link is never followed for a change of a mode. A change that fails gives a warning,
/// and the session continues.
struct ShellStorePermissions {
  /// Whose folder the store folder is.
  enum FolderOwner {
    /// The folder holds only the store: the default folder in the local root of the home, or the
    /// temporary folder that Multitool uses when the named folder does not prepare. Its mode and
    /// the mode of each item in it can change.
    case agent

    /// An other folder that `tools.shell.storeDirectory` names. It can have other files of the user, so
    /// only the modes of the output folder and of an old log can change.
    case user
  }

  /// The mode of a folder that only the user can open.
  static let folderMode: mode_t = 0o700

  /// The mode of a file that only the user can read and write.
  static let fileMode: mode_t = 0o600

  /// The name of the file with the output of the commands of an earlier version of Multitool.
  /// Nothing reads it now, and nothing removes it.
  static let logName = "log"

  /// The name of the folder with the output of each command. Multitool gives the name
  /// (`ShellState.allOutputDirectory`), and gives no public way to read it.
  static let outputName = "output"

  /// The store folder.
  let directory: URL

  /// Whose folder it is.
  let owner: FolderOwner

  /// The old log of the store.
  private var log: URL {
    directory.appendingPathComponent(Self.logName, isDirectory: false)
  }

  /// The output folder of the store.
  private var output: URL {
    directory.appendingPathComponent(Self.outputName, isDirectory: true)
  }

  /// Makes the folder with its mode when it is absent, and corrects the modes of the folder of the
  /// agent, of the output folder and of an old log when they are there. Call it before the store
  /// opens, so the output of a new command never has a moment when other users can read it.
  func prepare() {
    makeFolder()
    if owner == .agent {
      setMode(Self.folderMode, of: directory)
    }
    setMode(Self.folderMode, of: output)
    setMode(Self.fileMode, of: log)
  }

  /// Corrects the modes of the other items in a folder of the agent. Call it after the store
  /// opened, because the store also makes files. Before that, the mode of the folder protects them.
  func protectOtherItems() {
    guard owner == .agent, Self.fileType(of: directory) == S_IFDIR else {
      return
    }
    // The enumerator gives a symbolic link as an item, and does not go into it.
    let names = FileManager.default.enumerator(atPath: directory.path)?.compactMap { $0 as? String }
    for name in names ?? [] where name != Self.logName {
      let item = directory.appendingPathComponent(name)
      switch Self.fileType(of: item) {
      case S_IFREG: setMode(Self.fileMode, of: item)
      case S_IFDIR: setMode(Self.folderMode, of: item)
      default: break
      }
    }
  }

  /// Makes the folder with ``folderMode`` when it is absent. The folders above it get the default
  /// mode.
  private func makeFolder() {
    try? FileManager.default.createDirectory(
      at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
    if mkdir(directory.path, Self.folderMode) != 0, errno != EEXIST {
      warn(directory, errno)
    }
  }

  /// Sets the mode of one item, when it has an other mode. A symbolic link gives a warning and no
  /// change, and an absent item gives nothing: the old log and the output folder can be absent.
  ///
  /// - Parameters:
  ///   - mode: The mode.
  ///   - item: The item.
  private func setMode(_ mode: mode_t, of item: URL) {
    guard let status = Self.status(of: item) else {
      return
    }
    guard status.st_mode & S_IFMT != S_IFLNK else {
      warn(item, ELOOP)
      return
    }
    // `lchmod` does not follow a link that takes the place of the item after the read.
    if status.st_mode & ~S_IFMT != mode, lchmod(item.path, mode) != 0 {
      warn(item, errno)
    }
  }

  /// The status of an item. A symbolic link gives the status of the link.
  ///
  /// - Parameter item: The item.
  /// - Returns: The status, or `nil` when the item does not read.
  private static func status(of item: URL) -> stat? {
    var status = stat()
    return lstat(item.path, &status) == 0 ? status : nil
  }

  /// The type of an item, as the `S_IFMT` bits of its mode.
  ///
  /// - Parameter item: The item.
  /// - Returns: The type, or `nil` when the item does not read.
  private static func fileType(of item: URL) -> mode_t? {
    status(of: item).map { $0.st_mode & S_IFMT }
  }

  /// Writes the warning of an item that other users can possibly read. It has the path and the
  /// error of the system, and no content of a file.
  ///
  /// - Parameters:
  ///   - item: The item.
  ///   - code: The `errno` of the failed change.
  private func warn(_ item: URL, _ code: Int32) {
    ACPAgentTelemetry.logger(.shellStore).warning(
      "The agent cannot limit an item of the shell store to the user. Other users can possibly read it.",
      metadata: [
        "path": "\(item.path)", "errno": "\(code)", "error": "\(String(cString: strerror(code)))",
      ])
  }
}
