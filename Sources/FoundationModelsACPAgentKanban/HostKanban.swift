import FoundationModelsACPAgent
import FoundationModelsKanban

/// The one Kanban host of the process (decision of the user: ONE `FolderWatcher` for each process,
/// and the host of the boards over it; card `^qytf60q`).
///
/// Each `KanbanHost` loads its own copy of a board, and FoundationModelsKanban makes no host of its
/// own. Thus the process keeps this one host: the `kanban` tool of each session
/// (``KanbanOperationTool/sessionToolFactory``), the boards of the content catalog
/// (``KanbanBoardContentSource``) and the board views of an app read the boards through it. It
/// watches the folders with the one folder watcher of the process (`HostFolderWatcher.shared`). It
/// is made at its first use.
public enum HostKanban {
  /// The Kanban host of the process.
  public static let shared = KanbanHost(watchingWith: HostFolderWatcher.shared)
}
