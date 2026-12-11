import FoundationModelsExtras
import GraphQL

/// The gate of an endpoint of this package that a host or a tool calls directly, with no tunnel
/// before it (the user's rule "the gate fails closed"; card `^xh0zmsz`).
///
/// The caller says who it is: a person gives a viewer, and a model run calls inside its
/// `ToolContext`. A mutation whose caller is neither gets `UNKNOWN_CALLER` from `GraphQLGate`
/// (`refusesUnknownCaller: true`), and runs no field. The gate also applies the marks of the
/// endpoint, as the tunnel does: each endpoint here marks each of its fields, and gives the name
/// hints of the endpoint (``GraphQLEndpoint/nameHints``) to the correction of a wrong name.
///
/// Before the gate, a document in which one response key names two fields is refused
/// (``OverlappingFields``), because the gate does not see each field of such a document.
enum KnownCallerGate {
  /// The response of the denial of a call, or `nil` when the call can run.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The values of the variables of the document.
  ///   - operationName: The operation of the document to run, or `nil`.
  ///   - endpoint: The endpoint that runs the document.
  ///   - schema: The gate schema of the endpoint, which the endpoint built one time at its init.
  ///   - viewer: The viewer of the call, or `nil` for a model run (in a `ToolContext`).
  ///   - isChildRun: `true` when the call runs in a child agent run.
  /// - Returns: The GraphQL response of the denial as JSON text, or `nil`.
  /// - Throws: The error of the encoder of the response.
  static func denial(
    of query: String, variables: [String: Map], operationName: String?,
    on endpoint: any GraphQLEndpoint, schema: GraphQLGateSchema, viewer: GraphQLViewer?,
    isChildRun: Bool
  ) async throws -> String? {
    if let refusal = OverlappingFields.refusal(of: query, variables: variables, on: endpoint) {
      return try refusal.responseJSON()
    }
    guard
      let denial = await GraphQLGate.check(
        query: query, variables: variables, operationName: operationName, endpoint: endpoint,
        schema: schema, viewer: viewer, checks: [], isChildRun: isChildRun,
        refusesUnknownCaller: true, nameHints: endpoint.nameHints)
    else {
      return nil
    }
    return try denial.responseJSON()
  }
}
