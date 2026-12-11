import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool
import Graphiti
import GraphQL
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

// The test package `remotes`: one GraphQL catalog group that the Multitool
// registry of a session mounts, so that the model tool `graphql` of the
// session has a group (card ^z8700f2). No package of the agent gives a group
// to the registry yet.
//
// The group has one field for each rule of the gate: `push` runs the
// operation `push branch`, which the rule gate checks; `pin` only a person can
// select; `add` a child run cannot select; `forget` is a mutation with no mark;
// and the query `session` gives the session of the endpoint resolver.

/// What the endpoint of the `remotes` package saw: each field that ran, and
/// the session of each endpoint resolver.
final class RemotesProbe: Sendable {
  /// The records, behind a lock: the resolvers run in child tasks.
  private let records = Mutex(Records())

  /// The records of the probe.
  struct Records: Sendable {
    /// Each root field that ran, in the order of the runs.
    var ranFields: [String] = []

    /// The session of each call of the endpoint resolver of the group.
    var sessions: [String?] = []
  }

  /// The records now.
  var current: Records {
    records.withLock { $0 }
  }

  /// Records one change of the records.
  ///
  /// - Parameter change: The change.
  func record(_ change: (inout Records) -> Void) {
    records.withLock { change(&$0) }
  }
}

/// The names and the marks of the `remotes` package.
enum RemotesTestGroup {
  /// The name of the group, of the noun of the tool, and of the package.
  static let name = "remotes"

  /// The root field of the endpoint that pushes a branch: the field `push`
  /// of the group.
  static let pushField = "pushBranch"

  /// The root field of the endpoint that only a person can select: the field
  /// `pin` of the group.
  static let pinField = "pinRemote"

  /// The root field of the endpoint that a child run cannot select: the
  /// standard field `add` of the group.
  static let addField = "addRemote"

  /// The root field of the endpoint with no mark: the field `forget` of the
  /// group.
  static let forgetField = "forgetRemote"

  /// The root field of the endpoint that gives the session of the endpoint
  /// resolver: the field `session` of the group.
  static let sessionField = "session"

  /// The root field of the endpoint that lists the remotes: the standard
  /// field `list` of the group.
  static let listField = "remotes"

  /// The operation of ``pushField``: it changes a remote, over the network.
  static let pushDescriptor = OperationDescriptor(
    verb: "push", noun: "branch", opString: "push branch", description: "Push a branch.",
    parameters: [], isReadOnly: false, facts: [.change, .network])

  /// The marks of the root fields of the endpoint. The group gives the same
  /// marks, as the gate needs.
  static let marks = GraphQLFieldMarks([
    "Mutation.\(pushField)": GraphQLFieldMark(
      operation: GraphQLFieldOperation(tool: name, descriptor: pushDescriptor), parentOnly: false,
      personOnly: false),
    "Mutation.\(pinField)": GraphQLFieldMark(parentOnly: false, personOnly: true),
    "Mutation.\(addField)": GraphQLFieldMark(parentOnly: true, personOnly: false),
  ])

  /// The session factory that mounts the `remotes` package in the registry
  /// of each session.
  ///
  /// - Parameter probe: The probe of the test.
  /// - Returns: The factory.
  static func sessionToolFactory(probe: RemotesProbe) -> SessionToolFactory {
    SessionToolFactory(schemaOnlyGroup: RemotesTestTool.schemaOnlyGroup(probe: probe)) { _ in
      [SessionOperationMount(noun: name, tool: RemotesTestTool(probe: probe))]
    }
  }
}

/// The tool of the `remotes` package: one operation, `push branch`, and the
/// group of its endpoint.
struct RemotesTestTool: GraphQLEndpointTool, OperationDescribing, GraphQLCatalogGroupProviding {
  /// The arguments of the tool.
  @Generable
  struct Arguments {
    /// The operation.
    let op: String
  }

  let name = RemotesTestGroup.name

  let description = "Pushes the branches of the remotes."

  /// The probe of the test.
  let probe: RemotesProbe

  var operationDescriptors: [OperationDescriptor] { [RemotesTestGroup.pushDescriptor] }

  var graphQLEndpoints: [any GraphQLEndpoint] { [RemotesEndpoint(probe: probe, session: nil)] }

  /// The group of the endpoint: `list`, `add`, the extra `session`, `push`
  /// and `pin`, and no feed.
  var graphQLGroups: [GraphQLCatalogGroup] {
    let probe = probe
    return [
      Self.group(probe: probe) { session in
        probe.record { $0.sessions.append(session) }
        return RemotesEndpoint(probe: probe, session: session)
      }
    ]
  }

  /// The schema-only form of the group, for the start schema of `sah`: the same group, with an
  /// endpoint that refuses each call (`SchemaOnlyGraphQLEndpoint`).
  ///
  /// - Parameter probe: The probe of the test.
  /// - Returns: The group.
  static func schemaOnlyGroup(probe: RemotesProbe) -> GraphQLCatalogGroup {
    let live = RemotesEndpoint(probe: probe, session: nil)
    let endpoint = SchemaOnlyGraphQLEndpoint(
      name: live.name, version: live.version, scope: live.scope, schema: live.schema,
      executableSchema: live.executableSchema, fieldMarks: live.fieldMarks,
      nameHints: live.nameHints)
    return group(probe: probe) { _ in endpoint }
  }

  /// Makes the group. The live group and the schema-only group come from here.
  ///
  /// - Parameters:
  ///   - probe: The probe of the test.
  ///   - endpoint: Gives the endpoint for the id of a session, or for `nil`.
  /// - Returns: The group.
  private static func group(
    probe: RemotesProbe, endpoint: @escaping @Sendable (String?) -> any GraphQLEndpoint
  ) -> GraphQLCatalogGroup {
      GraphQLCatalogGroup(
        name: RemotesTestGroup.name, scope: .server, hasChanges: false,
        sdl: RemotesEndpoint(probe: probe, session: nil).schema,
        standardFields: GraphQLCatalogGroup.Fields(
          query: [GraphQLCatalogGroup.Standard.list: RemotesTestGroup.listField],
          mutation: [GraphQLCatalogGroup.Standard.add: RemotesTestGroup.addField]),
        extraFields: GraphQLCatalogGroup.Fields(
          query: [RemotesTestGroup.sessionField: RemotesTestGroup.sessionField],
          mutation: [
            "push": RemotesTestGroup.pushField, "pin": RemotesTestGroup.pinField,
            "forget": RemotesTestGroup.forgetField,
          ]),
        feeds: [:], fieldMarks: RemotesTestGroup.marks, endpoint: endpoint)
  }

  /// Records the direct run of the operation.
  func call(arguments _: Arguments) async throws -> String {
    probe.record { $0.ranFields.append(RemotesTestGroup.pushDescriptor.opString) }
    return "pushed"
  }

  /// Records the direct run of the operation.
  func perform(_: GeneratedContent) async throws -> String {
    try await call(arguments: Arguments(op: RemotesTestGroup.pushDescriptor.opString))
  }
}

/// One remote of the `remotes` package.
struct RemotesTestRemote: Codable, Sendable {
  /// The name of the remote.
  let name: String
}

/// The arguments of ``RemotesTestGroup/pushField``.
struct RemotesPushArguments: Codable, Sendable {
  /// The remote.
  let remote: String

  /// The branch.
  let branch: String
}

/// The arguments of the mutations with one remote name.
struct RemotesNameArguments: Codable, Sendable {
  /// The name of the remote.
  let name: String
}

/// The context of one call of the `remotes` package.
struct RemotesContext: GraphQLRunContext {
  /// The warnings of the call.
  let warnings = ResponseWarnings()
}

/// The resolver of the `remotes` package.
struct RemotesResolver: Sendable {
  /// The one remote of the package.
  static let origin = RemotesTestRemote(name: "origin")

  /// The probe of the test.
  let probe: RemotesProbe

  /// The session of the endpoint resolver of the group.
  let session: String?

  /// Resolves `Query.remotes`.
  func remotes(context _: RemotesContext, arguments _: NoArguments) -> [RemotesTestRemote] {
    ran(RemotesTestGroup.listField)
    return [Self.origin]
  }

  /// Resolves `Query.session`.
  func session(context _: RemotesContext, arguments _: NoArguments) -> String? {
    ran(RemotesTestGroup.sessionField)
    return session
  }

  /// Resolves `Mutation.pushBranch`.
  func pushBranch(context _: RemotesContext, arguments _: RemotesPushArguments) -> Bool {
    ran(RemotesTestGroup.pushField)
    return true
  }

  /// Resolves `Mutation.pinRemote`.
  func pinRemote(context _: RemotesContext, arguments: RemotesNameArguments) -> RemotesTestRemote {
    ran(RemotesTestGroup.pinField)
    return RemotesTestRemote(name: arguments.name)
  }

  /// Resolves `Mutation.addRemote`.
  func addRemote(context _: RemotesContext, arguments: RemotesNameArguments) -> RemotesTestRemote {
    ran(RemotesTestGroup.addField)
    return RemotesTestRemote(name: arguments.name)
  }

  /// Resolves `Mutation.forgetRemote`.
  func forgetRemote(context _: RemotesContext, arguments: RemotesNameArguments)
    -> RemotesTestRemote
  {
    ran(RemotesTestGroup.forgetField)
    return RemotesTestRemote(name: arguments.name)
  }

  /// Records that a root field ran.
  ///
  /// - Parameter field: The root field.
  private func ran(_ field: String) {
    probe.record { $0.ranFields.append(field) }
  }
}

/// The Graphiti engine of the `remotes` package.
struct RemotesAPI: API {
  /// The schema, built one time.
  static let builtSchema = Result { try makeSchema() }

  /// The root resolver.
  let resolver: RemotesResolver

  /// The schema.
  let schema: Schema<RemotesResolver, RemotesContext>

  /// Builds the schema of the package.
  ///
  /// - Returns: The schema.
  /// - Throws: An error of the schema builder.
  private static func makeSchema() throws -> Schema<RemotesResolver, RemotesContext> {
    try SchemaBuilder(RemotesResolver.self, RemotesContext.self)
      .add {
        Type(RemotesTestRemote.self, as: "Remote") {
          Field("name", at: \.name)
        }
      }
      .addQuery {
        Field(RemotesTestGroup.listField, at: RemotesResolver.remotes)
        Field(RemotesTestGroup.sessionField, at: RemotesResolver.session)
      }
      .addMutation {
        Field(RemotesTestGroup.pushField, at: RemotesResolver.pushBranch) {
          Argument("remote", at: \.remote)
          Argument("branch", at: \.branch)
        }
        Field(RemotesTestGroup.pinField, at: RemotesResolver.pinRemote) {
          Argument("name", at: \.name)
        }
        Field(RemotesTestGroup.addField, at: RemotesResolver.addRemote) {
          Argument("name", at: \.name)
        }
        Field(RemotesTestGroup.forgetField, at: RemotesResolver.forgetRemote) {
          Argument("name", at: \.name)
        }
      }
      .build()
  }
}

/// The endpoint of the `remotes` package for one session.
struct RemotesEndpoint: GraphQLEndpoint {
  let name = RemotesTestGroup.name

  let version = "1"

  let scope = GraphQLEndpointScope.server

  /// The probe of the test.
  let probe: RemotesProbe

  /// The session of the endpoint resolver of the group, or `nil`.
  let session: String?

  var fieldMarks: GraphQLFieldMarks { RemotesTestGroup.marks }

  /// The test package states no name hints.
  let nameHints: [String: String] = [:]

  /// The engine of the package.
  private var engine: RemotesAPI {
    get throws {
      RemotesAPI(
        resolver: RemotesResolver(probe: probe, session: session),
        schema: try RemotesAPI.builtSchema.get())
    }
  }

  var schema: String {
    (try? engine.sdl) ?? ""
  }

  /// Runs one document.
  func execute(
    query: String, variables: [String: Map], operationName: String?, viewer _: GraphQLViewer?
  ) async throws -> String {
    try await engine.respond(
      to: query, variables: variables, operationName: operationName, nameHints: nameHints, context: RemotesContext())
  }

  /// The package has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}

/// The model tool `graphql` of an open session, for a direct call with no
/// hook of a model tool call.
enum GraphQLToolCalls {
  /// The `graphql` tool of the one session of a fixture.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The tool.
  /// - Throws: An expectation failure when the agent has no such session, or
  ///   the session has no `graphql` tool.
  static func tool(of fixture: ScriptedPromptFixture) async throws -> UnifiedGraphQLTool {
    let session = try #require(await fixture.harness.agent.sessions[fixture.sessionId])
    return try #require(session.surface.tools.compactMap { $0 as? UnifiedGraphQLTool }.first)
  }
}
