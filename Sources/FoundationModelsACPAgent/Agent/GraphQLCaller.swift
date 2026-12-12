import FoundationModelsExtras

/// Who makes a call on an endpoint of this package (card ^xh0zmsz, the rule "the gate fails
/// closed"): a person with a viewer, or a model run.
///
/// The entry points of this package that are not part of `GraphQLEndpoint` take this value, so a
/// caller must say who it is. The `viewer: GraphQLViewer?` of the protocol `GraphQLEndpoint` is
/// fixed by Extras: its `nil` means a model run, and the gate refuses a call with a `nil` viewer
/// that does not run inside a model run (`UNKNOWN_CALLER`, ``KnownCallerGate``).
enum GraphQLCaller: Sendable {
  /// A person: a client of the agent with its viewer.
  case person(GraphQLViewer)

  /// A model run: a tool call of a session. The call runs inside its `ToolContext`.
  case modelRun

  /// The caller of a call of the protocol `GraphQLEndpoint`.
  ///
  /// - Parameter viewer: The viewer of the call, or `nil` for a model run.
  init(viewer: GraphQLViewer?) {
    self = viewer.map(GraphQLCaller.person) ?? .modelRun
  }

  /// The viewer for the gate and the resolvers: the viewer of a person, or `nil` for a model run.
  var viewer: GraphQLViewer? {
    switch self {
    case .person(let viewer): viewer
    case .modelRun: nil
    }
  }
}
