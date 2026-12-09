import Foundation
import FoundationModels
import FoundationModelsExtras
import Operations

/// The `models` tool of a session (TestudoApp D250, D251): the model lists,
/// shows, adds, edits and removes the model profiles, and lists the model of
/// each slot of the selected profile and the findings of the profile files.
///
/// The tool gives the one `models` endpoint of the agent
/// (``RoutedACPAgent/modelsEndpoint``) to the clients of the session. The
/// operations and the endpoint use one ``ModelsEngine``, and the operations
/// read the alias table ``ModelsNouns``. The project layer of each operation
/// is the folder of the session: the scope of the endpoint is the server,
/// thus only the endpoint has a `cwd`.
struct ModelsTool: GraphQLEndpointTool {
  /// The arguments: one operation and its parameters.
  typealias Arguments = GeneratedContent

  /// The answer: JSON text.
  typealias Output = String

  /// The description of the tool for the model.
  private static let toolDescription =
    "Read and change the model profiles, and read the model of each slot of the selected profile. A profile is a "
    + "file profiles/<id>.yaml in the project layer (the folder of this session), the user layer, or the "
    + "marketplace layer (the read-only default profiles large, medium and small of the skills marketplace); the "
    + "first layer of an id wins. " + ModelsGraphAPI.profileDefaultsText
    + " To select a profile, use the settings tool with the key path [\"profile\"] and the id of the profile. A "
    + "change of a profile, or of the selected profile, applies at the next launch of the agent."

  /// The operation tool that resolves and runs each call.
  let operationTool: OperationTool<ModelsToolContext>

  /// The `models` endpoint of the agent.
  private let endpoint: ModelsGraph

  /// Makes the tool of a session.
  ///
  /// - Parameters:
  ///   - endpoint: The `models` endpoint of the agent.
  ///   - sessionDirectory: The folder of the session, whose project layer the
  ///     operations read and write.
  /// - Throws: The error of the schema of the operations.
  init(endpoint: ModelsGraph, sessionDirectory: URL) throws {
    self.endpoint = endpoint
    operationTool = try OperationTool(
      name: ModelsGraph.endpointName, description: Self.toolDescription,
      context: ModelsToolContext(engine: endpoint.engine, sessionDirectory: sessionDirectory),
      operations: [
        AnyOperation(ListProfiles.self), AnyOperation(ShowProfile.self),
        AnyOperation(AddProfile.self), AnyOperation(EditProfile.self),
        AnyOperation(RemoveProfile.self), AnyOperation(ListModels.self),
        AnyOperation(ListDiagnostics.self),
      ],
      resolver: OperationResolver(nouns: ModelsNouns.all))
  }

  /// The name of the tool: `models`.
  var name: String { operationTool.name }

  /// The description of the tool for the model.
  var description: String { operationTool.description }

  /// The schema of the operations.
  var parameters: GenerationSchema { operationTool.parameters }

  /// The endpoint of the tool: a list of one, the `models` endpoint.
  var graphQLEndpoints: [any GraphQLEndpoint] { [endpoint] }

  /// Runs one operation.
  ///
  /// - Parameter arguments: The operation and its parameters.
  /// - Returns: The JSON answer, or a text that tells how to correct a call
  ///   that names no operation, or that has no value for a required parameter.
  /// - Throws: Each `CodedError` of an operation as it is. The host gives its
  ///   code and its message to the model.
  func call(arguments: GeneratedContent) async throws -> String {
    do {
      return try await operationTool.call(arguments: arguments)
    } catch OperationError.executionFailed(let cause as any CodedError) {
      throw cause
    }
  }
}
