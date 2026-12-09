import FoundationModelsExtras

/// The viewer of a person, for a test that calls an endpoint of the agent directly (card
/// `^xh0zmsz`).
///
/// The caller of an endpoint says who it is: a person gives a viewer, and a model run calls inside
/// its `ToolContext`. A mutation with neither gets `UNKNOWN_CALLER`. A test that changes a setting
/// or a profile as the user gives this viewer.
enum PersonViewer {
  /// A person on a device of the user.
  static let device = GraphQLViewer(clientId: "person", trust: .userDevice)
}
