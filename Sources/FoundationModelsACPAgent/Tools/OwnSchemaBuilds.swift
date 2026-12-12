import Synchronization

/// The count of the builds of the GraphQL schemas of the agent itself (card ^68jh0c1).
///
/// The GraphQL library never frees a schema that it builds. The agent builds two Graphiti schemas
/// (from Swift types, so they are not shared by SDL source), and each must build one time for the
/// process, and never for each agent, session or endpoint. The checks of the name hints read the
/// SDL through `GraphQLSharedSchema` of Extras, which builds one schema for each distinct source,
/// so the agent builds no schema from SDL text itself. Each build records itself here, and a test
/// opens and closes sessions and proves that no count grows. The count has no other use.
enum OwnSchemaBuilds {
  /// The build of the Graphiti schema of the `models` endpoint.
  static let modelsSchema = "schema of models"

  /// The build of the Graphiti schema of the `settings` endpoint.
  static let settingsSchema = "schema of settings"

  /// The build of the name hints of the `models` endpoint with no store.
  static let modelsEndpointNameHints = "name hints of the endpoint models"

  /// The name of the build of the name hints of a group of the agent.
  ///
  /// - Parameter group: The name of the group.
  /// - Returns: The name of the build.
  static func nameHints(ofGroup group: String) -> String {
    "name hints of the group \(group)"
  }

  /// The builds so far, by name.
  private static let counts = Mutex<[String: Int]>([:])

  /// Records one build.
  ///
  /// - Parameter build: The name of the build.
  static func record(_ build: String) {
    counts.withLock { $0[build, default: 0] += 1 }
  }

  /// The count of all builds so far, by name.
  static var snapshot: [String: Int] {
    counts.withLock { $0 }
  }
}
