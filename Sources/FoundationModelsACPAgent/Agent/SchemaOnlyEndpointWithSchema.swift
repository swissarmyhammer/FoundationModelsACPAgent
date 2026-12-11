import FoundationModelsExtras
import GraphQL

/// The endpoint of no session of a schema-only group of the agent: the
/// `SchemaOnlyGraphQLEndpoint` of Extras, which answers the schema and refuses each call, with
/// the built schema of the live endpoint as its ``executableSchema`` (card ^yw97563).
///
/// A composer asks the endpoint of no session for that schema, so that its gate reads the
/// arguments that a resolver gets. The SDL cannot express each default of a schema that is built
/// in Swift. `SchemaOnlyGraphQLEndpoint` of Extras gives no built schema, so this endpoint goes
/// when it does.
struct SchemaOnlyEndpointWithSchema: GraphQLEndpoint {
  /// The endpoint that answers each other requirement.
  private let base: SchemaOnlyGraphQLEndpoint

  /// The built schema of the live endpoint.
  let executableSchema: GraphQLSchema?

  /// Makes the endpoint.
  ///
  /// - Parameters:
  ///   - base: The schema-only endpoint.
  ///   - executableSchema: The built schema of the live endpoint.
  init(_ base: SchemaOnlyGraphQLEndpoint, executableSchema: GraphQLSchema) {
    self.base = base
    self.executableSchema = executableSchema
  }

  /// The name of the endpoint.
  var name: String { base.name }

  /// The version of the schema.
  var version: String { base.version }

  /// The scope of the endpoint.
  var scope: GraphQLEndpointScope { base.scope }

  /// The schema of the endpoint in SDL.
  var schema: String { base.schema }

  /// The marks of the root fields.
  var fieldMarks: GraphQLFieldMarks { base.fieldMarks }

  /// The name hints of the endpoint.
  var nameHints: [String: String] { base.nameHints }

  /// Refuses the call, as the schema-only endpoint does.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The variables.
  ///   - operationName: The name of the operation.
  ///   - viewer: The client.
  /// - Returns: The response with `STORE_NOT_BOUND`.
  /// - Throws: An error from the JSON encoder.
  func execute(
    query: String, variables: [String: Map], operationName: String?, viewer: GraphQLViewer?
  ) async throws -> String {
    try await base.execute(
      query: query, variables: variables, operationName: operationName, viewer: viewer)
  }

  /// Refuses the subscription, as the schema-only endpoint does.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The variables.
  ///   - operationName: The name of the operation.
  ///   - viewer: The client.
  /// - Returns: The stream with one response with `STORE_NOT_BOUND`.
  /// - Throws: An error from the JSON encoder.
  func subscribe(
    query: String, variables: [String: Map], operationName: String?, viewer: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    try await base.subscribe(
      query: query, variables: variables, operationName: operationName, viewer: viewer)
  }

  /// The count of the stored responses of a refused subscription.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The variables.
  ///   - operationName: The name of the operation.
  /// - Returns: The count of the schema-only endpoint.
  func storedResponseCount(
    ofSubscription query: String, variables: [String: Map], operationName: String?
  ) async -> Int? {
    await base.storedResponseCount(
      ofSubscription: query, variables: variables, operationName: operationName)
  }
}
