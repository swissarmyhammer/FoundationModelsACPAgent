import FolderWatch
import FolderWatchTestSupport

/// A folder watcher for a test that needs a registry that watches, but no folder event: the
/// fake service gives no event (`QuietFolderEvents`), and the clock of the markers moves only
/// when a test moves it (`GivenClock`).
enum QuietFolderWatcher {
  /// Makes a watcher with no folder events.
  ///
  /// - Returns: The watcher.
  static func make() -> FolderWatcher {
    FolderWatcher(events: QuietFolderEvents(), clock: GivenClock())
  }
}
