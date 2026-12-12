import FolderWatch
import FoundationModelsExtras

/// The one dotfolder watch service of the process (decision of the user: ONE `FolderWatcher` for
/// each process; card `^qytf60q`).
///
/// Each package that watches the layers of a dotfolder stack (Skills, Rules, Marketplaces, Agents,
/// and the stores of the settings, the profiles and the library of this package) gets the service
/// and calls `watch(with:)` on its stack. The service watches through the one folder watcher of the
/// process (``HostFolderWatcher/shared``), thus the process has one FSEvents stream. It is made at
/// its first use.
public enum HostDotfolderWatch {
  /// The dotfolder watch service of the process, over ``HostFolderWatcher/shared``.
  public static let shared = DotfolderWatchService(folderWatcher: HostFolderWatcher.shared)

  /// The dotfolder watch service over a folder watcher: ``shared`` for the watcher of the process,
  /// or a new service for another watcher, for example a watcher over fake events of a test.
  ///
  /// - Parameter folderWatcher: The folder watcher of the caller.
  /// - Returns: The service that watches through `folderWatcher`.
  public static func service(over folderWatcher: FolderWatcher) -> DotfolderWatchService {
    folderWatcher === HostFolderWatcher.shared
      ? shared : DotfolderWatchService(folderWatcher: folderWatcher)
  }
}
