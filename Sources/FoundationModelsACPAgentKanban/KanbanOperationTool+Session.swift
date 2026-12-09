import FoundationModelsACPAgent
import FoundationModelsKanban

/// The session mount of the `kanban` tool of FoundationModelsKanban (`KanbanOperationTool`). The
/// tool has no model operation (Kanban 54dd0cf5): the mount gives its `kanban` group to the
/// `graphql` tool, and its endpoint to the tunnel.
extension KanbanOperationTool {
  /// The noun of the registry mount: the name of the tool, `kanban`.
  public static let noun = toolName

  /// The factory of the `kanban` tool of each session, over the one host of the process,
  /// ``HostKanban/shared``. See ``sessionToolFactory(host:)``.
  public static let sessionToolFactory: SessionToolFactory = sessionToolFactory(host: HostKanban.shared)

  /// The factory of the `kanban` tool of each session. It asks `host` for a view of the board of
  /// the folder of the session. The host keeps one engine for each folder, and the view lives as
  /// long as the tool holds it, so the release of the session releases the view. The model
  /// writes through this view with the actor of the session. A tunnel call of a person reaches
  /// the same graph, and the graph records the actor of its viewer. The actor name has the tag of
  /// the session, so the `undoChange` of one session does not reverse the change of another
  /// session in the same folder. The factory makes no tool when `tools.kanban` is off.
  ///
  /// - Parameter host: The host of the boards.
  /// - Returns: The factory.
  public static func sessionToolFactory(host: KanbanHost) -> SessionToolFactory {
    { context in
      guard context.tools.kanban.mountedOptions != nil else { return [] }
      let graph = try await host.session(
        workingDirectory: context.workingDirectory, actor: context.actorName)
      return [SessionOperationMount(noun: noun, tool: try KanbanOperationTool(graph: graph))]
    }
  }
}
