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
public enum HostFolderWatcher {
  /// The watcher of the process.
  public static let shared = FolderWatcher()
}
