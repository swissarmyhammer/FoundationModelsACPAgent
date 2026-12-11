import Foundation
import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool
import Graphiti
import GraphQL
import Synchronization

@testable import FoundationModelsACPAgent

// The test package `ledger`: one GraphQL catalog group with the shapes that a
// document needs to hide a value from the rule gate: an input object, a custom
// scalar (`JSON`), a nullable `Int`, and a query with a nullable argument.
// Each root field is marked, so a deny rule applies to each one.

/// Each root field of the `ledger` package that ran.
final class LedgerProbe: Sendable {
  /// The names, behind a lock: the resolvers run in child tasks.
  private let names = Mutex<[String]>([])

  /// The arguments that each resolver got, as JSON text with sorted keys.
  private let received = Mutex<[String]>([])

  /// The root fields that ran, in the order of the runs.
  var ranFields: [String] {
    names.withLock { $0 }
  }

  /// The arguments of each resolver that ran, as JSON text with sorted keys,
  /// in the order of the runs.
  var receivedArguments: [String] {
    received.withLock { $0 }
  }

  /// Records that a root field ran.
  ///
  /// - Parameters:
  ///   - field: The root field.
  ///   - arguments: The arguments that the resolver got.
  func record(_ field: String, arguments: some Encodable) {
    names.withLock { $0.append(field) }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let text = (try? encoder.encode(arguments)).map { String(decoding: $0, as: UTF8.self) }
    received.withLock { $0.append(text ?? "") }
  }
}

/// The names and the marks of the `ledger` package.
enum LedgerTestGroup {
  /// The name of the group, of the noun of the tool, and of the package.
  static let name = "ledger"

  /// The root query field.
  static let boardField = "board"

  /// The root mutation fields.
  static let trashField = "trash"
  static let columnField = "column"
  static let taskField = "task"

  /// The operations of the root fields.
  static let operations: [OperationDescriptor] = [
    descriptor("trash", "item", isReadOnly: false, facts: [.delete]),
    descriptor("add", "column", isReadOnly: false, facts: [.change]),
    descriptor("add", "task", isReadOnly: false, facts: [.change]),
    descriptor("show", "board", isReadOnly: true, facts: [.read]),
  ]

  /// The marks of the root fields, in the order of ``operations``.
  static let marks = GraphQLFieldMarks(
    Dictionary(
      uniqueKeysWithValues: zip(
        [
          "Mutation.\(trashField)", "Mutation.\(columnField)", "Mutation.\(taskField)",
          "Query.\(boardField)",
        ], operations
      ).map { coordinate, descriptor in
        (
          coordinate,
          GraphQLFieldMark(
            operation: GraphQLFieldOperation(tool: name, descriptor: descriptor),
            parentOnly: false,
            personOnly: false)
        )
      }))

  /// The commands of a rule that applies to each field.
  static let ruleCommands = operations.map { "\(name) \($0.opString)" }

  /// The session factory that mounts the package in each session.
  ///
  /// - Parameter probe: The probe of the test.
  /// - Returns: The factory.
  static func sessionToolFactory(probe: LedgerProbe) -> SessionToolFactory {
    SessionToolFactory(schemaOnlyGroup: LedgerTestTool.schemaOnlyGroup(probe: probe)) { _ in
      [SessionOperationMount(noun: name, tool: LedgerTestTool(probe: probe))]
    }
  }

  /// The one composed endpoint `sah` over the group of this package alone,
  /// with the checks of a gate. The document of a call of it selects
  /// `ledger { ... }`.
  ///
  /// - Parameters:
  ///   - probe: The probe of the test.
  ///   - checks: The field checks of the gate.
  /// - Returns: The endpoint.
  /// - Throws: A composition error.
  static func composedEndpoint(probe: LedgerProbe, checks: [any GraphQLFieldCheck]) throws
    -> ComposedGraphQLEndpoint
  {
    try ComposedGraphQLEndpoint(
      groups: LedgerTestTool(probe: probe).graphQLGroups,
      gate: ComposedGraphQLGate(
        checks: checks, isChildRun: false, sessionGroups: nil, folderCheck: nil))
  }

  /// One operation of the package.
  ///
  /// - Parameters:
  ///   - verb: The verb.
  ///   - noun: The noun.
  ///   - isReadOnly: `true` for a read.
  ///   - facts: The facts.
  /// - Returns: The descriptor.
  private static func descriptor(
    _ verb: String, _ noun: String, isReadOnly: Bool, facts: [OperationFact]
  ) -> OperationDescriptor {
    OperationDescriptor(
      verb: verb, noun: noun, opString: "\(verb) \(noun)", description: "\(verb) a \(noun).",
      parameters: [], isReadOnly: isReadOnly, facts: facts)
  }
}

/// The tool of the `ledger` package, which gives its endpoint and its group.
struct LedgerTestTool: GraphQLEndpointTool, OperationDescribing, GraphQLCatalogGroupProviding {
  /// The arguments of the tool.
  @Generable
  struct Arguments {
    /// The operation.
    let op: String
  }

  let name = LedgerTestGroup.name

  let description = "Changes the ledger."

  /// The probe of the test.
  let probe: LedgerProbe

  var operationDescriptors: [OperationDescriptor] { LedgerTestGroup.operations }

  var graphQLEndpoints: [any GraphQLEndpoint] { [LedgerEndpoint(probe: probe)] }

  var graphQLGroups: [GraphQLCatalogGroup] {
    let probe = probe
    return [Self.group(probe: probe) { _ in LedgerEndpoint(probe: probe) }]
  }

  /// The schema-only group of the package, for the start schema of `sah`.
  ///
  /// - Parameter probe: The probe of the test.
  /// - Returns: The group, whose endpoint refuses each call.
  static func schemaOnlyGroup(probe: LedgerProbe) -> GraphQLCatalogGroup {
    let live = LedgerEndpoint(probe: probe)
    let endpoint = SchemaOnlyEndpointWithSchema(
      SchemaOnlyGraphQLEndpoint(
        name: live.name, version: live.version, scope: live.scope, schema: live.schema,
        fieldMarks: live.fieldMarks, nameHints: live.nameHints),
      executableSchema: live.executableSchema!)
    return group(probe: probe) { _ in endpoint }
  }

  /// Makes the group. The live group and the schema-only group come from here.
  ///
  /// - Parameters:
  ///   - probe: The probe of the test.
  ///   - endpoint: Gives the endpoint for the id of a session, or for `nil`.
  /// - Returns: The group.
  private static func group(
    probe: LedgerProbe, endpoint: @escaping @Sendable (String?) -> any GraphQLEndpoint
  ) -> GraphQLCatalogGroup {
    let mutations = [
      LedgerTestGroup.trashField, LedgerTestGroup.columnField, LedgerTestGroup.taskField,
    ]
    return GraphQLCatalogGroup(
      name: LedgerTestGroup.name, scope: .server, hasChanges: false,
      sdl: LedgerEndpoint(probe: probe).schema,
      standardFields: GraphQLCatalogGroup.Fields(query: [:], mutation: [:]),
      extraFields: GraphQLCatalogGroup.Fields(
        query: [LedgerTestGroup.boardField: LedgerTestGroup.boardField],
        mutation: Dictionary(uniqueKeysWithValues: mutations.map { ($0, $0) })),
      feeds: [:], fieldMarks: LedgerTestGroup.marks, endpoint: endpoint)
  }

  /// The tool runs no operation by itself.
  func call(arguments _: Arguments) async throws -> String {
    "the ledger runs only documents"
  }

  /// The tool runs no operation by itself.
  func perform(_: GeneratedContent) async throws -> String {
    try await call(arguments: Arguments(op: ""))
  }
}

/// The input of `Mutation.trash`.
struct LedgerItem: Codable, Sendable {
  /// The id of the item.
  let id: String
}

/// The arguments of `Mutation.trash`.
struct LedgerTrashArguments: Codable, Sendable {
  /// The item.
  let input: LedgerItem
}

/// The arguments of `Mutation.column`.
struct LedgerColumnArguments: Codable, Sendable {
  /// The name of the column.
  let name: String

  /// The place of the column.
  let order: Int?

  /// The id of the owner of the column.
  let owner: ToolkitID?

  /// The tags of the column.
  let tags: [String]?

  /// `true` for a column that is not shown.
  let hidden: Bool?
}

/// The arguments of `Mutation.task`.
struct LedgerTaskArguments: Codable, Sendable {
  /// The title of the task.
  let title: String

  /// Any value.
  let priority: Map?
}

/// The arguments of `Query.board`.
struct LedgerBoardArguments: Codable, Sendable {
  /// The id of the board.
  let id: String?
}

/// The context of one call of the `ledger` package.
struct LedgerContext: GraphQLRunContext {
  /// The warnings of the call.
  let warnings = ResponseWarnings()
}

/// The resolver of the `ledger` package.
struct LedgerResolver: Sendable {
  /// The probe of the test.
  let probe: LedgerProbe

  /// Resolves `Query.board`.
  func board(context _: LedgerContext, arguments: LedgerBoardArguments) -> String {
    probe.record(LedgerTestGroup.boardField, arguments: arguments)
    return "board"
  }

  /// Resolves `Mutation.trash`.
  func trash(context _: LedgerContext, arguments: LedgerTrashArguments) -> Bool {
    probe.record(LedgerTestGroup.trashField, arguments: arguments)
    return true
  }

  /// Resolves `Mutation.column`.
  func column(context _: LedgerContext, arguments: LedgerColumnArguments) -> Bool {
    probe.record(LedgerTestGroup.columnField, arguments: arguments)
    return true
  }

  /// Resolves `Mutation.task`.
  func task(context _: LedgerContext, arguments: LedgerTaskArguments) -> Bool {
    probe.record(LedgerTestGroup.taskField, arguments: arguments)
    return true
  }
}

/// The Graphiti engine of the `ledger` package.
struct LedgerAPI: API {
  /// The schema, built one time.
  static let builtSchema = Result { try makeSchema() }

  /// The root resolver.
  let resolver: LedgerResolver

  /// The schema.
  let schema: Schema<LedgerResolver, LedgerContext>

  /// Builds the schema of the package.
  ///
  /// - Returns: The schema.
  /// - Throws: An error of the schema builder.
  private static func makeSchema() throws -> Schema<LedgerResolver, LedgerContext> {
    try SchemaBuilder(LedgerResolver.self, LedgerContext.self)
      .addToolkitScalars()
      .addToolkitIDScalar()
      .add {
        Input(LedgerItem.self, as: "ItemInput") {
          InputField("id", at: \.id)
        }
      }
      .addQuery {
        Field(LedgerTestGroup.boardField, at: LedgerResolver.board) {
          Argument("id", at: \.id)
        }
      }
      .addMutation {
        Field(LedgerTestGroup.trashField, at: LedgerResolver.trash) {
          Argument("input", at: \.input)
        }
        Field(LedgerTestGroup.columnField, at: LedgerResolver.column) {
          Argument("name", at: \.name)
          Argument("order", at: \.order)
          Argument("owner", at: \.owner)
          Argument("tags", at: \.tags)
          Argument("hidden", at: \.hidden)
        }
        Field(LedgerTestGroup.taskField, at: LedgerResolver.task) {
          Argument("title", at: \.title)
          Argument("priority", at: \.priority)
        }
      }
      .build()
  }
}

/// The endpoint of the `ledger` package.
struct LedgerEndpoint: GraphQLEndpoint {
  let name = LedgerTestGroup.name

  let version = "1"

  let scope = GraphQLEndpointScope.server

  /// The probe of the test.
  let probe: LedgerProbe

  var fieldMarks: GraphQLFieldMarks { LedgerTestGroup.marks }

  /// The built schema, so that the gate reads each value with the scalars of
  /// the endpoint.
  var executableSchema: GraphQLSchema? { try? LedgerAPI.builtSchema.get().schema }

  /// The package has no old names.
  let nameHints: [String: String] = [:]

  /// The engine of the package.
  private var engine: LedgerAPI {
    get throws {
      LedgerAPI(resolver: LedgerResolver(probe: probe), schema: try LedgerAPI.builtSchema.get())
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
      to: query, variables: variables, operationName: operationName, nameHints: nameHints,
      context: LedgerContext())
  }

  /// The package has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}
