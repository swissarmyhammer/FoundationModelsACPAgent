/// The mount orders of the session tools that the tool catalog gives the
/// model. `ToolCatalogTests` and `AgentsToolTests` assert the same orders, so
/// each list lives here one time, in the pattern of ``FilesVerbSupport``.
enum MountOrder {
  /// The mount order of a default context that has a person and no code context: the three
  /// doors of the Multitool mount, then the direct tool of each noun in the order of the
  /// registrations (`ask`, then `skills`), then the `agents` tool of the host.
  static let defaultToolNames = ["searchTools", "runCode", "graphql", "ask", "skills", "agents"]

  /// The mount order of the same context with the code context on: the `code` tool is a direct
  /// tool of the mount, after `skills`.
  static let withCodeToolNames = [
    "searchTools", "runCode", "graphql", "ask", "skills", "code", "agents",
  ]
}
