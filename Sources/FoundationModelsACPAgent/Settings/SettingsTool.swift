import Foundation
import FoundationModels
import FoundationModelsExtras

/// A payload that ``SettingsTool/perform(_:)`` refuses.
public enum SettingsToolError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The payload has no `op` string.
  case missingOperation

  /// The `op` of the payload is not an operation of the tool. The value is
  /// that `op`.
  case unknownOperation(String)

  /// A human-readable reason that names the operation of the tool.
  public var description: String {
    switch self {
    case .missingOperation:
      "the payload has no op; the settings tool has the one op \"\(SettingsTool.queryOperation)\""
    case .unknownOperation(let operation):
      "\"\(operation)\" is not an op of the settings tool; it has the one op \"\(SettingsTool.queryOperation)\""
    }
  }
}

/// The session mount of the `settings` group (ACPA-17, D75): one GraphQL
/// document goes in, and one `{data, errors}` response comes out, over the
/// same engine as the `settings` endpoint (``SettingsGraph``).
///
/// It is no model tool and no verb of `runCode` (card ^hz0xypm): its one operation has the
/// exposure `.graphQL`, as each operation of the kanban tool has. A model reads and changes the
/// settings with the `graphql` tool and the group `settings`. The tool gives its endpoint through
/// `GraphQLEndpointTool`, so a host registers the same engine for its clients, and it gives its
/// one operation through `OperationDescribing`, so that Multitool mounts the group of the noun
/// (`MultiTool.Builder.withOperationTool`). A call through the tool has no viewer, and the tool
/// does not run a subscription.
public struct SettingsTool: GraphQLEndpointTool, GraphQLCatalogGroupProviding, OperationDescribing {
  /// The op string of the one operation of the tool.
  public static let queryOperation = "query settings"

  /// The verb of ``queryOperation``.
  private static let queryVerb = "query"

  /// The noun of ``queryOperation``.
  private static let queryNoun = "settings"

  /// The key of the op string in a payload of ``perform(_:)``.
  private static let operationKey = "op"

  /// The keys of a payload that `GraphQLArguments` reads. They are the
  /// names of the parameters of ``queryOperation``.
  private enum ArgumentKey {
    /// The key of the GraphQL document.
    static let query = "query"

    /// The key of the values of the variables.
    static let variables = "variables"

    /// The key of the name of the operation to run.
    static let operationName = "operationName"
  }

  /// What the agent can do in place of a subscription.
  private static let subscriptionHint = "Query the setting again to read a change."

  /// The description of the tool for the model.
  static let toolDescription = """
    Reads and changes the agent settings with GraphQL. Query `sections { items { name } nextCursor }` for the first key of each key \
    path, in pages of 10. The id of a setting is its dotted key path, such as compaction.trigger. Query `setting(id:)` \
    for the merged value of a key in the session folder and the level that set it. Change a key with \
    the mutation `updateSetting(input: {id:, value:, level:})` or `clearSetting(input: {id:, level:})`, \
    where level is USER or SESSION. SESSION changes the settings of the session folder only, and an \
    update with no level changes SESSION. In a session, do not give `cwd`: the session folder applies. \
    A secret key takes only a keychain:<name> reference. Select a model profile with the id profile and \
    the name of a profile, such as "large" or "small"; the operation list profiles of the models tool \
    gives the profiles, and a change applies at the next launch. The id sessions.recap takes true or \
    false: \(SessionsConfiguration.recapDescription) \
    \(SpotlightConfiguration.help) \
    \(ClusterConfiguration.help) \
    \(StatusLineConfiguration.help) \
    \(ProfilesConfiguration.help) \
    \(SettingsTool.reasoningEffortHelp)
    """

  /// The help of the reasoning effort of the session of the tool (D218).
  static let reasoningEffortHelp =
    "Query `reasoningEffort { level levels defaultLevel }` for the reasoning effort level of this session "
    + "and the levels of its model. Change it with the mutation `setReasoningEffort(input: {level:})` and one of "
    + "those levels; the change applies from the next turn of this session."

  /// The name of the tool: `settings`.
  public let name = SettingsGraph.endpointName

  /// The description of the tool for the model.
  public let description = Self.toolDescription

  /// The schema of the arguments: a GraphQL document, its variables and the
  /// name of its operation.
  public var parameters: GenerationSchema {
    GraphQLArguments.generationSchema
  }

  /// The endpoint that runs each document.
  private let endpoint: SettingsGraph

  /// The absolute path of the folder of the session that owns the tool, or
  /// `nil` for a tool of no session.
  private let sessionDirectory: String?

  /// Makes the tool over the one `settings` endpoint of a store.
  ///
  /// The session composition gives each session its own tool with the
  /// working directory of that session, over the one endpoint of the agent
  /// (``RoutedACPAgent/settingsEndpoint``), thus no tool builds a schema of
  /// its own and each tool gives one cursor sequence. Then a call that
  /// gives no `cwd` reads the merged value for that folder and writes the
  /// session level of that folder, and a `cwd` of a different folder is
  /// refused (``SettingsGraphError/otherSessionWorkingDirectory(path:)``).
  ///
  /// - Parameters:
  ///   - endpoint: The `settings` endpoint of the store.
  ///   - sessionDirectory: The working directory of the session that owns
  ///     the tool, or `nil` (the default) for a tool of no session, where a
  ///     call with no `cwd` works on the user level only, the same as the
  ///     endpoint.
  public init(endpoint: SettingsGraph, sessionDirectory: URL? = nil) {
    self.endpoint = endpoint
    self.sessionDirectory = sessionDirectory?.path
  }

  /// The endpoint of the tool: a list of one, the `settings` endpoint.
  public var graphQLEndpoints: [any GraphQLEndpoint] {
    [endpoint]
  }

  /// The group `settings` of the one endpoint `sah`: the mount of the tool gives it to the
  /// registry, so a model reaches the settings with the `graphql` tool. The tool has no verb, so
  /// the group is the one way of a model to the settings.
  public var graphQLGroups: [GraphQLCatalogGroup] {
    [endpoint.catalogGroup]
  }

  /// Runs the document of the arguments on the endpoint, with no viewer and
  /// for the session folder of the tool. A document that the door of Extras refuses
  /// does not run (``GraphQLToolDoor``).
  ///
  /// - Parameter arguments: The decoded arguments of the call.
  /// - Returns: The GraphQL response (`{data, errors}`) as JSON text.
  /// - Throws: A fault of the endpoint that is not a GraphQL error.
  public func call(arguments: GraphQLArguments) async throws -> String {
    return try await GraphQLTool.answer(
      arguments, admittingAgainst: endpoint.door, subscriptionHint: Self.subscriptionHint
    ) {
      query, variables, operationName in
      return try await endpoint.execute(
        query: query, variables: variables, operationName: operationName,
        sessionDirectory: sessionDirectory, viewer: nil)
    }
  }

  // MARK: - OperationDescribing

  /// The one operation of the tool: ``queryOperation``, whose parameters
  /// are the parts of a GraphQL call.
  public var operationDescriptors: [OperationDescriptor] {
    [
      OperationDescriptor(
        verb: Self.queryVerb, noun: Self.queryNoun, opString: Self.queryOperation,
        description: Self.toolDescription,
        parameters: [
          OperationParameterDescriptor(
            name: ArgumentKey.query, type: .string, required: true,
            description: "The GraphQL document: a query or a mutation.", aliases: [],
            allowedValues: nil),
          OperationParameterDescriptor(
            name: ArgumentKey.variables, type: .string, required: false,
            description:
              "The values of the variables: a JSON object, or text that holds a JSON object.",
            aliases: [], allowedValues: nil),
          OperationParameterDescriptor(
            name: ArgumentKey.operationName, type: .string, required: false,
            description:
              "The operation of the document to run, when the document has more than one.",
            aliases: [], allowedValues: nil),
        ],
        exposure: .graphQL, statesExposure: true)
    ]
  }

  /// Runs the document of one `op` payload on the endpoint.
  ///
  /// - Parameter arguments: The payload: `op` is ``queryOperation``, and the
  ///   other keys are the arguments of ``call(arguments:)``.
  /// - Returns: The GraphQL response as JSON text.
  /// - Throws: ``SettingsToolError`` when the payload has no `op` or an
  ///   other `op`; `GraphQLArguments.MissingQueryError` when it has no
  ///   `query`; a fault of the endpoint.
  public func perform(_ arguments: GeneratedContent) async throws -> String {
    guard case .structure(let properties, _) = arguments.kind,
      case .string(let operation)? = properties[Self.operationKey]?.kind
    else {
      throw SettingsToolError.missingOperation
    }
    guard operation == Self.queryOperation else {
      throw SettingsToolError.unknownOperation(operation)
    }
    return try await call(arguments: GraphQLArguments(arguments))
  }
}
