import FoundationModelsExtras

/// The mark of a write of the settings that a person makes (card ^m9df7c5):
/// a call through the GraphQL tunnel with a viewer of a device of the user,
/// such as the app. Only such a write records the address of a secret
/// (``SecretAddressBook``).
///
/// The `settings` endpoint and the tunnel set the mark for the length of one
/// call (``run(as:_:)``). The tunnel sets it for each group of a call, so a
/// change of an MCP server by the app records the address of its secrets. A model tool call has no viewer, so it never sets
/// the mark. A tool call never reads the mark as set either
/// (``isCurrent``): a task that a person call starts can run a tool call of
/// a model, and that tool call is not a person.
enum SettingsPersonWrite {
  /// `true` inside a call of a person.
  @TaskLocal private static var isPerson = false

  /// Tells if the current write is a write of a person: the mark is set, and
  /// no tool call of a model or of a child run is current.
  static var isCurrent: Bool {
    isPerson && ToolContext.current == nil
  }

  /// Tells if a viewer is a person: a client with the trust of a device of
  /// the user.
  ///
  /// - Parameter viewer: The viewer of the call, or `nil` for the agent.
  /// - Returns: `true` for a device of the user.
  static func isPerson(_ viewer: GraphQLViewer?) -> Bool {
    viewer?.trust == .userDevice
  }

  /// Runs one call with the mark of `viewer`.
  ///
  /// - Parameters:
  ///   - viewer: The viewer of the call, or `nil` for the agent.
  ///   - body: The call. It runs in the isolation of the caller.
  /// - Returns: The result of the call.
  /// - Throws: What the call throws.
  nonisolated(nonsending) static func run<Result>(
    as viewer: GraphQLViewer?, _ body: nonisolated(nonsending) () async throws -> Result
  ) async rethrows -> Result {
    try await $isPerson.withValue(isPerson(viewer), operation: body)
  }
}
