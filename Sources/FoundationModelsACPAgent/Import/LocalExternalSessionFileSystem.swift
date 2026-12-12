import ACPImport
import FolderWatch
import Foundation
import Synchronization
import Logging

/// The file system of the agent for ``ExternalSessionIndex``: the disk of the Mac, and the one
/// folder watcher of the host for each watch (``HostFolderWatcher``). The index makes no
/// FSEvents stream of its own, and it has no latency of its own: the grouping latency is the
/// one of the host watcher (`FolderWatcher.defaultGroupingLatency`, with its measurement as its
/// source).
///
/// A directory read gets the size, the date and the kind of each item from the resource keys
/// of the read. It opens no file. A session file is read with `pread`
/// (`FileByteSource`), never mapped.
struct LocalExternalSessionFileSystem: ExternalSessionFileSystem {
  /// The folder watcher that gives the watches. The one watcher of the host.
  private let folderWatcher: FolderWatcher

  /// Makes the file system.
  ///
  /// - Parameter folderWatcher: The folder watcher of the watches. The one watcher of the host
  ///   by default.
  init(folderWatcher: FolderWatcher = HostFolderWatcher.shared) {
    self.folderWatcher = folderWatcher
  }

  /// The resource keys of a directory read.
  private static let resourceKeys: [URLResourceKey] = [
    .isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
  ]

  /// The items of one folder, with no item whose name starts with a dot.
  ///
  /// The read skips by name, not with `.skipsHiddenFiles`. That option also drops each item
  /// with the macOS hidden flag, and iCloud Drive sets that flag on each item under a dot
  /// folder: a root such as `~/.claude/projects` in a synced home gave no file.
  /// FoundationModelsRouter 2e74f703 fixed the same defect in its transcript discovery.
  ///
  /// The read gets the state of the folder with `stat`, not with `FileManager.fileExists`. In
  /// the sandbox, `fileExists` is false for a folder with no access, thus a folder with no
  /// access looked the same as a folder that does not exist, and the find gave no file and no
  /// log line.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The items. No item when the folder does not exist.
  /// - Throws: ``ExternalSessionNoAccessError`` when the process has no access to the folder
  ///   (`EPERM` or `EACCES`), after a warning with the path and the error number. The error
  ///   of a different folder that exists and that the read cannot read.
  func items(in folder: URL) throws -> [ExternalSessionDirectoryItem] {
    switch Self.pathState(of: folder) {
    case .missing:
      ACPAgentTelemetry.logger(.session).debug(
        "A folder of a root of external sessions does not exist. It has no session files.",
        metadata: ["path": "\(folder.path)"])
      return []
    case .noAccess(let code):
      throw Self.noAccess(to: folder, code: code)
    case .failed(let code):
      throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    case .directory, .other:
      break
    }
    do {
      return try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: Self.resourceKeys, options: []
      )
      .filter { !$0.lastPathComponent.hasPrefix(".") }
      .compactMap(Self.item(of:))
    } catch {
      guard let code = Self.noAccessCode(of: error) else { throw error }
      throw Self.noAccess(to: folder, code: code)
    }
  }

  /// The item at one URL.
  ///
  /// - Parameter url: The URL.
  /// - Returns: The item, or `nil` when no item is at the URL, or when the process has no
  ///   access to the URL.
  func item(at url: URL) -> ExternalSessionDirectoryItem? {
    switch Self.pathState(of: url) {
    case .directory, .other: Self.item(of: url)
    case .missing, .noAccess, .failed: nil
    }
  }

  /// Opens one file for `pread` reads.
  ///
  /// - Parameter file: The file.
  /// - Returns: The byte source of the file.
  /// - Throws: The error of the open.
  func openForReading(_ file: URL) throws -> any SessionByteSource {
    try FileByteSource(forReadingFrom: file)
  }

  /// The bytes of one small file of the agent.
  ///
  /// - Parameter file: The file.
  /// - Returns: The bytes, or `nil` when the file does not exist or cannot be read.
  func contents(of file: URL) -> Data? {
    try? Data(contentsOf: file)
  }

  /// Replaces the bytes of one file of the agent with an atomic write.
  ///
  /// - Parameters:
  ///   - file: The file.
  ///   - data: The new bytes.
  /// - Throws: The error of the write.
  func replaceContents(of file: URL, with data: Data) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file, options: .atomic)
  }

  /// Removes one file of the agent. A removal that fails for a file that exists is logged.
  ///
  /// - Parameter file: The file.
  func removeItem(at file: URL) {
    guard PathKind.of(file) != .missing else { return }
    do {
      try FileManager.default.removeItem(at: file)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The index of external sessions cannot remove its index file.",
        metadata: ["path": "\(file.path)", "error": "\(error)"])
    }
  }

  /// Watches the folders that exist through the folder watcher of the host.
  ///
  /// - Parameters:
  ///   - folders: The folders.
  ///   - onChange: Called with the URLs of the items that changed.
  /// - Returns: The watch, or `nil` when no folder exists or the watcher cannot start its
  ///   stream. The failure is logged with the path of the first folder.
  func watch(
    _ folders: [URL], onChange: @escaping @Sendable ([URL]) -> Void
  ) async -> (any ExternalSessionWatch)? {
    let existing = folders.filter { Self.pathState(of: $0) == .directory }
    guard !existing.isEmpty else { return nil }
    do {
      let watched = try await folderWatcher.watch(folders: existing)
      return FolderWatchExternalSessionWatch(folders: watched, onChange: onChange)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The index of external sessions cannot watch its folders. A query reads the folders.",
        metadata: ["error": "\(error)"])
      return nil
    }
  }

  /// The state of the item at one path, from `stat`. `ENOENT` and `ENOTDIR` are
  /// ``ExternalSessionPathState/missing``; `EPERM` and `EACCES` are
  /// ``ExternalSessionPathState/noAccess(_:)``.
  ///
  /// - Parameter url: The URL of the path.
  /// - Returns: The state of the path.
  static func pathState(of url: URL) -> ExternalSessionPathState {
    var info = stat()
    guard stat(url.path, &info) != 0 else {
      return info.st_mode & S_IFMT == S_IFDIR ? .directory : .other
    }
    let code = errno
    switch code {
    case ENOENT, ENOTDIR: return .missing
    case EPERM, EACCES: return .noAccess(code)
    default: return .failed(code)
    }
  }

  /// The error number of no access in an error of a directory read, or `nil` for a different
  /// error.
  ///
  /// - Parameter error: The error of the read.
  /// - Returns: `EPERM` or `EACCES`, or `nil`.
  static func noAccessCode(of error: any Error) -> Int32? {
    let nsError = error as NSError
    let posix =
      nsError.domain == NSPOSIXErrorDomain
      ? nsError : nsError.userInfo[NSUnderlyingErrorKey] as? NSError
    if let posix, posix.domain == NSPOSIXErrorDomain {
      let code = Int32(posix.code)
      return code == EPERM || code == EACCES ? code : nil
    }
    let isNoPermission =
      nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileReadNoPermission.rawValue
    return isNoPermission ? EACCES : nil
  }

  /// The error of a folder with no access, after a warning with its path and its error number.
  ///
  /// - Parameters:
  ///   - folder: The folder.
  ///   - code: The error number, `EPERM` or `EACCES`.
  /// - Returns: The error.
  private static func noAccess(to folder: URL, code: Int32) -> ExternalSessionNoAccessError {
    let error = ExternalSessionNoAccessError(path: folder.path, code: code)
    ACPAgentTelemetry.logger(.session).warning(
      "The index of external sessions has no access to a folder of a root. The find skips the folder.",
      metadata: ["path": "\(folder.path)", "errno": "\(code)", "error": "\(error)"])
    return error
  }

  /// The item of a URL from its resource values. An item whose values the read cannot get
  /// gives a warning with its path, and no item.
  ///
  /// - Parameter url: The URL.
  /// - Returns: The item, or `nil`.
  static func item(of url: URL) -> ExternalSessionDirectoryItem? {
    do {
      let values = try url.resourceValues(forKeys: Set(resourceKeys))
      let kind: ExternalSessionItemKind =
        values.isRegularFile == true ? .file : values.isDirectory == true ? .directory : .other
      return ExternalSessionDirectoryItem(
        url: url, kind: kind, size: Int64(values.fileSize ?? 0),
        modified: values.contentModificationDate ?? .distantPast)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The index of external sessions cannot read the size or the date of an item. It skips the item.",
        metadata: ["path": "\(url.path)", "error": "\(error)"])
      return nil
    }
  }
}

/// The watch of some folders through the one folder watcher of the host. It holds the watch of
/// each folder and the task that gives their batches to the change action.
///
/// A batch that asks for a compare (``FolderChanges/compareReason``) holds the watched folder
/// itself as its last path. The index reads a folder path as "find the files below it", so the
/// batch goes on as it is.
final class FolderWatchExternalSessionWatch: ExternalSessionWatch, Sendable {
  /// The watches of the folders. The folder watcher stops a watch when the last reference to
  /// it goes, and ``stop()`` stops each one.
  private let folders: [WatchedFolder]

  /// The task of the batches of all folders.
  private let task: Task<Void, Never>

  /// The task that stops each watch of ``folders``, after the first ``stop()``.
  private let stopTask = Mutex<Task<Void, Never>?>(nil)

  /// Starts the task of the batches of `folders`.
  ///
  /// - Parameters:
  ///   - folders: The watches of the folders.
  ///   - onChange: Called with the URLs of the items that changed.
  init(folders: [WatchedFolder], onChange: @escaping @Sendable ([URL]) -> Void) {
    self.folders = folders
    task = Task {
      await withTaskGroup(of: Void.self) { group in
        for folder in folders {
          group.addTask {
            for await batch in folder.changes {
              onChange(batch.paths)
            }
          }
        }
      }
    }
  }

  /// Ends the task of the batches, and stops each watch. A batch that is in the task now can
  /// still reach the change action; the index drops it with the generation of its root.
  func stop() {
    task.cancel()
    let folders = folders
    stopTask.withLock { stopTask in
      guard stopTask == nil else { return }
      stopTask = Task {
        for folder in folders {
          await folder.stop()
        }
      }
    }
  }

  /// Waits until the folder watcher released each folder of the watch. A host that ends the index
  /// waits for it, so that no folder stays watched after the end (card ^68jh0c1).
  func waitForStop() async {
    await stopTask.withLock { $0 }?.value
  }

  /// Stops the watch when it goes away with no stop, for example the index of an agent that had
  /// no shutdown.
  deinit {
    task.cancel()
  }
}
