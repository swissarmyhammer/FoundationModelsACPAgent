import FoundationModelsExtras

/// The viewer of a person, for a test that calls an endpoint of the agent directly. A test that
/// changes a setting or a profile as the user gives this viewer.
enum PersonViewer {
  /// A person on a device of the user.
  static let device = GraphQLViewer(clientId: "person")
}
