import FolderWatch

/// The one folder watcher of the process (decision of the user, 2026-12-07: the host makes ONE
/// `FolderWatcher` and gives it to each package that watches folders: the router, which watches
/// the inbox folder of each session, and the registries).
///
/// One watcher runs one FSEvents stream for each folder set, and fseventsd refuses a new stream
/// when a process asks for too many. Thus each agent of the process shares this watcher, and does
/// not make its own. Its grouping latency is `FolderWatcher.defaultGroupingLatency`, whose source
/// is a measurement of FolderWatch (`Measurements/grouping-latency.md`); the host names no number
/// of its own.
///
/// The watcher gets its events through ``StoppableFolderEvents``, so that the host can stop each
/// event of the process at its end (``stopAll()``; card ^30w4z4s).
public enum HostFolderWatcher {
  /// The FSEvents service of ``shared``: the service of the system, with a stop.
  static let events = StoppableFolderEvents(wrapping: SystemFolderEvents())

  /// The watcher of the process.
  public static let shared = FolderWatcher(events: events)

  /// Stops each watch of ``shared`` at the end of the process: each FSEvents stream ends, no
  /// later folder event gets to a receiver, and each new watch is refused. A second call does
  /// nothing.
  ///
  /// This also stops the watches that the packages keep themselves (Extras, Kanban, Rules, Skills,
  /// Multitool, CodeContext): FolderWatch has no public stop of a `FolderWatcher`, and the host
  /// cannot reach the `WatchedFolder` values of a package. Call it last, after the packages
  /// stopped their work (``RoutedACPAgent/shutdownProcess()``), and only when no agent of the
  /// process watches a folder again.
  public static func stopAll() async {
    await events.stopAll()
  }
}
