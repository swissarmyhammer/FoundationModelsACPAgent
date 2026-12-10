import FolderWatch
import Foundation
import Synchronization

/// The one folder watcher of the process (decision of the user, 2026-12-07: the host makes ONE
/// `FolderWatcher` and gives it to each package that watches folders: the router, which watches
/// the inbox folder of each session, and the registries).
///
/// One watcher runs one FSEvents stream for each folder set, and fseventsd refuses a new stream
/// when a process asks for too many. Thus each agent of the process shares this watcher, and does
/// not make its own. Its grouping latency is `FolderWatcher.defaultGroupingLatency`, whose source
/// is a measurement of FolderWatch (`Measurements/grouping-latency.md`); the host names no number
/// of its own.
public enum HostFolderWatcher {
  /// The watcher of the process.
  public static let shared = FolderWatcher()
}

/// The owner of each live watch that this package starts on the folder watcher of the process
/// (card `^qytf60q`).
///
/// The process has one folder watcher, and a watch that no owner stops stays on it for the life of
/// the process. Each watch of this package names its owner with a short static name (for example
/// ``WatchOwner/settingsLevel``), and the table keeps the owner of each folder while the watch of
/// the folder runs. A host or a test reads ``owners(of:)`` to name the holder of a folder that
/// stays watched. A folder with no owner in the table is watched by a package that watches
/// through its own code (Skills, Rules, Agents, Marketplaces, Kanban, Router, Multitool).
public enum HostWatchOwners {
  /// The owners of each live watch, by its token.
  private static let table = Mutex<
    (owners: [UInt64: (folder: String, owner: WatchOwner)], next: UInt64)
  >(([:], 0))

  /// Records that `owner` watches `folder` now.
  ///
  /// - Parameters:
  ///   - folder: The watched folder.
  ///   - owner: The owner of the watch.
  /// - Returns: The token of the record, for ``remove(_:)``.
  static func add(_ folder: URL, owner: WatchOwner) -> UInt64 {
    table.withLock { table in
      defer { table.next += 1 }
      table.owners[table.next] = (key(of: folder), owner)
      return table.next
    }
  }

  /// Removes the record of a watch that stopped.
  ///
  /// - Parameter token: The token of ``add(_:owner:)``.
  static func remove(_ token: UInt64) {
    _ = table.withLock { $0.owners.removeValue(forKey: token) }
  }

  /// The owners of the live watches of `folder`, sorted, each one time.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The names of the owners, or none when no watch of this package watches the folder.
  public static func owners(of folder: URL) -> [String] {
    let path = key(of: folder)
    let owners = table.withLock { table in
      table.owners.values.filter { $0.folder == path }.map(\.owner.rawValue)
    }
    return Set(owners).sorted()
  }

  /// The key of a folder in the table.
  ///
  /// - Parameter folder: The folder.
  /// - Returns: The standardized path, with no slash at its end.
  private static func key(of folder: URL) -> String {
    let path = folder.standardizedFileURL.path
    return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
  }
}

/// The owner of a watch of this package on the folder watcher of the process
/// (``HostWatchOwners``).
public enum WatchOwner: String, Sendable {
  /// A level of the settings store: the user level or the session level of a folder.
  case settingsLevel = "settings.level"

  /// A `profiles` folder of the profile store.
  case profilesStore = "profiles.store"

  /// The folder of an agent domain of the library.
  case libraryAgents = "library.agents"

  /// The folder of a skill domain of the library.
  case librarySkills = "library.skills"
}
