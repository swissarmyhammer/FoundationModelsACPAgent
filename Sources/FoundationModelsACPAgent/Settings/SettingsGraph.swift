import Foundation
import FoundationModelsExtras
import GraphQL

/// The `settings` GraphQL endpoint (ACPA-17, D100, D75): the agent settings
/// of each level for the clients of the agent, over one ``SettingsStore``.
///
/// The endpoint has the server scope: one endpoint serves each session, and
/// a call names the working directory of its session (`cwd`). A call with no
/// `cwd` works on the user level only, for example the Settings scene of the
/// app, which has no working directory. A call of the ``SettingsTool`` of a
/// session can omit `cwd`: the folder of that session applies.
///
/// - `Query.setting` gives the merged value of a key for a session, and the
///   layer that set it. With no `cwd`, it gives the user level over the
///   builtin layers. `Query.sections` gives a page of the first key of each key path:
///   the sections of ``AgentConfiguration``.
/// - `Query.problems` gives the load error of each level whose file changed
///   from outside and does not read, render or parse
///   (``SettingsStore/loadErrors(cwd:)``): the level, the file path, the line
///   and a message with no text of the file. With no `cwd`, it gives the user
///   level only. While a file is bad, `Query.setting` gives the last good
///   values of its level.
/// - `Mutation.updateSetting(input:)` and `Mutation.clearSetting(input:)`
///   change one key on the level that the input names: `USER` or `SESSION`,
///   and give the changed `Setting`. A document is strict: an old name, such
///   as `set` or `clear`, fails validation, and its correction names the
///   field of the schema. A `USER` change needs no `cwd`.
///   A `SESSION` change with no `cwd` is refused with
///   ``SettingsGraphError/missingWorkingDirectory``. A clear on the session
///   level makes the user value apply again.
/// - `Subscription.changes(after:)` gives each change of the store after a
///   cursor, from a mutation, from ``SettingsTool``, or from a change of a
///   file, in the shape of EXTRAS-9 rule 9: `cursor`, `at`, and the dotted
///   key paths in `added`, `changed` and `removed` (``SettingsLoggedChange``).
///   A change with no key path also comes when the load error of a level
///   starts, changes or clears: then read `Query.problems` again.
///   `Query.cursor` gives the cursor of the newest change. With no `cwd`, the
///   subscription gives the changes of the user level only. A cursor far
///   behind gives the newest change of each key. A cursor of another run or
///   after the newest change ends it with `RESYNC_REQUIRED`.
/// - `Query.reasoningEffort` and `Mutation.setReasoningEffort(input:)` read
///   and set the reasoning effort level of the session of a ``SettingsTool``
///   call (D218): the agent changes the level of its own session. A call of
///   the endpoint has no session, and both give `NO_SESSION`
///   (``SettingsGraphError/noSessionReasoningEffort``).
///
/// The change log is the log of the store
/// (``SettingsStore/loggedChanges(after:where:)``), and the agent makes one
/// endpoint instance over its one store (``RoutedACPAgent/settingsEndpoint``)
/// next to the store: the ``SettingsTool`` of each session runs on that
/// instance, thus each one gives one cursor sequence and no tool builds a
/// schema of its own. The endpoint is a class, so that this one instance has
/// an identity.
///
/// Each client can read and change the settings: a device of the user, and a
/// call with no viewer (the agent, and the ``SettingsTool`` of a session).
///
/// A secret key holds a `keychain:<name>` reference to a Keychain item.
/// ``SettingsTool`` runs each call of the model on
/// this same endpoint.
public final class SettingsGraph: GraphQLEndpoint, Sendable {
  /// The name of the endpoint.
  public static let endpointName = "settings"

  /// The name of the endpoint.
  public let name = endpointName

  /// The version of the schema.
  public static let schemaVersion = "1"

  /// The version of the schema: ``schemaVersion``.
  public let version = schemaVersion

  /// The scope of each `settings` endpoint: the server.
  public static let endpointScope = GraphQLEndpointScope.server

  /// The scope of the endpoint: ``endpointScope``.
  public let scope = endpointScope

  /// The Graphiti engine of the endpoint.
  private let api: SettingsGraphAPI

  /// The reasoning effort control of the agent, which the agent binds after
  /// it makes the endpoint (``bind(reasoningEffort:)``).
  private let reasoningEffort = SessionReasoningEffortBinding()

  /// Makes the endpoint over a store.
  ///
  /// - Parameter store: The store of the agent settings.
  /// - Throws: An error of the schema builder, or a `GraphQLNameHintError` for a name hint that
  ///   does not agree with the schema.
  public init(store: SettingsStore) throws {
    api = try SettingsGraphAPI(engine: SettingsEngine(store: store))
    nameHints = try Self.builtNameHints.get()
    door = GraphQLToolDoor(schemaSource: api.sdl)
  }

  /// The door of Extras for a call of ``SettingsTool``. It builds the schema one time, when the
  /// first call needs it.
  let door: GraphQLToolDoor

  /// The schema of the endpoint in SDL.
  public var schema: String {
    api.sdl
  }

  /// The name hints of the correction of a wrong name on this endpoint (`GraphQLNameHints` of
  /// Extras): the real name of each old name that the endpoint rewrote before GraphQL was strict
  /// (Extras "GraphQL is strict"). An old name still fails validation; the correction names the
  /// field, the argument or the `input` field to use. The group `settings` has its own names, so
  /// it has its own hints (``groupNameHints``).
  public let nameHints: [String: String]

  /// The table of ``nameHints``, built one time for the process. The check of the hints builds a
  /// GraphQL schema from the SDL, and the GraphQL library never frees such a schema, so a table
  /// for each endpoint would grow the memory of the process with each agent (card ^68jh0c1). The
  /// SDL does not depend on the store, so all endpoints share the table.
  private static let builtNameHints = Result {
    try oldNameHints(schema: SettingsGraphAPI.schemaText())
  }

  /// The name hints of the endpoint with no store, for the schema-only group: the same table as
  /// ``nameHints``.
  public static let endpointNameHints = AgentGroupNameHints.orNone(group: endpointName) {
    try builtNameHints.get()
  }

  /// Builds the table of ``nameHints``: only the old names that the nearest-name search of Extras
  /// does not correct (`SettingsGraphTests.anOldNameGetsTheCorrection` is red with no hint for
  /// each one): `set`, `unset` and `remove`, the old names of the id of a setting (its key path),
  /// and the old names of the working directory at each position of `cwd`.
  ///
  /// - Parameter sdl: The SDL of the endpoint. The builder checks each hint against it.
  /// - Returns: The real name of each old name, by the key of the old name.
  /// - Throws: `GraphQLNameHintError` for a hint that does not agree with the schema.
  private static func oldNameHints(schema sdl: String) throws(GraphQLNameHintError)
    -> [String: String]
  {
    let inputs = ["UpdateSettingInput", "ClearSettingInput"]
    var hints = try GraphQLNameHints(schema: sdl)
    try hints.hint(["set"], to: "updateSetting", at: ["Mutation"])
    try hints.hint(["unset", "remove"], to: "clearSetting", at: ["Mutation"])
    try hints.hint(["key", "keys", "keyPath"], to: "id", at: ["Query.setting"] + inputs)
    try hints.hint(
      ["workingDirectory", "directory", "folder"], to: "cwd",
      at: ["Query.setting", "Query.problems", "Query.cursor", "Subscription.changes"] + inputs)
    return hints.table
  }

  /// Binds the reasoning effort control of the agent (D218), so that the
  /// ``SettingsTool`` of each session reads and sets the level of its
  /// session. The agent calls it one time, in its initializer.
  ///
  /// - Parameter control: The control of the agent.
  func bind(reasoningEffort control: any SessionReasoningEffortControl) {
    reasoningEffort.bind(control)
  }

  /// Runs one GraphQL document.
  ///
  /// - Parameters:
  ///   - query: The GraphQL document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - viewer: The client that makes the call, or `nil` for the agent.
  ///     Each client sees the same settings.
  /// - Returns: The GraphQL response as JSON text.
  /// - Throws: A fault that is not a GraphQL error.
  public func execute(
    query: String, variables: [String: Map], operationName: String?, viewer: GraphQLViewer?
  ) async throws -> String {
    if let refusal = try GraphQLCrashDoor.refusal(
      ofDocument: query, variables: variables, operationName: operationName,
      schema: api.schema.schema)
    {
      return refusal
    }
    return try await execute(
      query: query, variables: variables, operationName: operationName, sessionDirectory: nil,
      viewer: viewer)
  }

  /// Runs one GraphQL document for the folder of one session, or for no
  /// session.
  ///
  /// ``SettingsTool`` calls this with its session folder, after the door of its own call
  /// (``door``). Then a field with
  /// no `cwd` reads or writes the levels of that folder, and a field whose
  /// `cwd` names a different folder is refused
  /// (``SettingsGraphContext/workingDirectory(given:)``).
  ///
  /// - Parameters:
  ///   - query: The GraphQL document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - sessionDirectory: The absolute path of the session folder, or
  ///     `nil` for a call of the endpoint, where a field with no `cwd`
  ///     works on the user level only.
  ///   - viewer: The client that makes the call: a person gives a viewer, and
  ///     a model run (for example the ``SettingsTool`` of a session) gives
  ///     `nil`.
  /// - Returns: The GraphQL response as JSON text.
  /// - Throws: A fault that is not a GraphQL error.
  func execute(
    query: String, variables: [String: Map], operationName: String?, sessionDirectory: String?,
    viewer: GraphQLViewer?
  ) async throws -> String {
    return try await api.respond(
      to: query, variables: variables, operationName: operationName, nameHints: nameHints,
      formattedWith: .sortedKeys,
      context: SettingsGraphContext(
        viewer: viewer, sessionDirectory: sessionDirectory,
        reasoningEffort: reasoningEffort.access(sessionDirectory: sessionDirectory)))
  }

  /// Starts one GraphQL subscription.
  ///
  /// - Parameters:
  ///   - query: The subscription document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - viewer: The client that makes the call, or `nil` for the agent.
  /// - Returns: The GraphQL response of each event as JSON text.
  /// - Throws: A fault that is not a GraphQL error.
  public func subscribe(
    query: String, variables: [String: Map], operationName: String?, viewer: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    if let refusal = try GraphQLCrashDoor.refusal(
      ofDocument: query, variables: variables, operationName: operationName,
      schema: api.schema.schema)
    {
      return GraphQLCrashDoor.stream(refusing: refusal)
    }
    return try await api.subscribe(
      to: query, variables: variables, operationName: operationName, nameHints: nameHints,
      formattedWith: .sortedKeys,
      context: SettingsGraphContext(viewer: viewer, sessionDirectory: nil, reasoningEffort: nil))
  }
}
