import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool

@testable import FoundationModelsACPAgent

/// The tool of a test package that gives one group of `sah` over one test
/// endpoint. The agent reaches a test endpoint only through such a group: the
/// start schema has the group of each session tool factory, and the registry of
/// each session mounts the tool under the name of the endpoint.
///
/// The group has no standard field. Its name is the name of the endpoint.
struct EndpointGroupTool: GraphQLEndpointTool, OperationDescribing, GraphQLCatalogGroupProviding {
  /// The wire arguments; the tool reads nothing from them.
  @Generable
  struct Arguments {}

  /// The endpoint of the group.
  let endpoint: any GraphQLEndpoint

  /// The fields of the group, by the name in the group.
  let fields: GraphQLCatalogGroup.Fields

  /// The feeds of the group: the field of `Subscription` of `sah`, then the
  /// field of the endpoint.
  var feeds: [String: String] = [:]

  var name: String { endpoint.name }

  let description = "a test tool that gives one GraphQL group"

  /// The test tool has no operation.
  let operationDescriptors: [OperationDescriptor] = []

  var graphQLEndpoints: [any GraphQLEndpoint] { [endpoint] }

  var graphQLGroups: [GraphQLCatalogGroup] {
    let endpoint = endpoint
    return [group { _ in endpoint }]
  }

  /// The factory that mounts this tool in each session, with the schema-only
  /// group for the start schema.
  var sessionToolFactory: SessionToolFactory {
    let schemaOnly = SchemaOnlyGraphQLEndpoint(
      name: endpoint.name, version: endpoint.version, scope: endpoint.scope,
      schema: endpoint.schema, executableSchema: endpoint.executableSchema,
      fieldMarks: endpoint.fieldMarks, nameHints: endpoint.nameHints)
    return SessionToolFactory(schemaOnlyGroup: group { _ in schemaOnly }) { _ in
      [SessionOperationMount(noun: name, tool: self)]
    }
  }

  /// Makes the group. The live group and the schema-only group come from here.
  ///
  /// - Parameter resolve: Gives the endpoint for the id of a session, or for `nil`.
  /// - Returns: The group.
  private func group(
    resolve: @escaping @Sendable (String?) -> any GraphQLEndpoint
  ) -> GraphQLCatalogGroup {
    GraphQLCatalogGroup(
      name: endpoint.name, scope: endpoint.scope, hasChanges: false, sdl: endpoint.schema,
      standardFields: GraphQLCatalogGroup.Fields(query: [:]), extraFields: fields, feeds: feeds,
      fieldMarks: endpoint.fieldMarks, endpoint: resolve)
  }

  /// No test calls the tool.
  func call(arguments _: Arguments) async throws -> String {
    ""
  }

  /// The tool has no operation, so no caller runs one.
  func perform(_: GeneratedContent) async throws -> String {
    ""
  }
}
