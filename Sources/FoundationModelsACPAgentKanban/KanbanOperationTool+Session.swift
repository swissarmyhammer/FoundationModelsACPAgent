import FoundationModelsACPAgent
import FoundationModelsKanban

/// The session mount of the `kanban` tool of FoundationModelsKanban (`KanbanOperationTool`). The
/// tool has no model operation (Kanban 54dd0cf5): the mount gives its `kanban` group to the
/// `graphql` tool and to the tunnel.
extension KanbanOperationTool {
  /// The noun of the registry mount: the name of the tool, `kanban`.
  public static let noun = toolName

  /// The factory of the `kanban` tool of each session, over the one host of the process,
  /// ``HostKanban/shared``. See ``sessionToolFactory(host:)``.
  ///
  /// - Throws: An error of the schema builder of the schema-only `kanban` group.
  public static var sessionToolFactory: SessionToolFactory {
    get throws { try sessionToolFactory(host: HostKanban.shared) }
  }

  /// The factory of the `kanban` tool of each session. It asks `host` for a view of the board of
  /// the folder of the session. The host keeps one engine for each folder, and the view lives as
  /// long as the tool holds it. The close of the mount closes the view (`KanbanGraph.close()`):
  /// the close of the session awaits it, and the board then stops its watches when no other
  /// view holds it. The model
  /// writes through this view with the actor of the session. A tunnel call of a person reaches
  /// the same graph, and the graph records the actor of its viewer. The actor name has the tag of
  /// the session, so the `undoChange` of one session does not reverse the change of another
  /// session in the same folder. The `kanban` group is always on (card ^zrrkt8x): the rules gate
  /// each change of the board.
  ///
  /// The factory gives the schema-only `kanban` group of FoundationModelsKanban
  /// (`KanbanGraph.schemaOnlyGroup()`) for the start schema of the one endpoint `sah` (step 5).
  ///
  /// - Parameter host: The host of the boards.
  /// - Returns: The factory.
  /// - Throws: An error of the schema builder of the schema-only `kanban` group.
  public static func sessionToolFactory(host: KanbanHost) throws -> SessionToolFactory {
    SessionToolFactory(schemaOnlyGroup: try KanbanGraph.schemaOnlyGroup()) { context in
      let graph = try await host.session(
        workingDirectory: context.workingDirectory, actor: context.actorName)
      let tool: KanbanOperationTool
      do {
        tool = try KanbanOperationTool(graph: graph)
      } catch {
        await graph.close()
        throw error
      }
      return [SessionOperationMount(noun: noun, tool: tool) { await graph.close() }]
    }
  }
}
