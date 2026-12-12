import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport

@testable import FoundationModelsACPAgent

// The model calls of the `graphql` tool of a script. A session has no model tool for an
// operation that is in GraphQL only, such as a fork or a share, so a script calls it here.

/// The model calls of the `graphql` tool.
enum GraphQLCall {
  /// The step that runs `query`.
  ///
  /// - Parameter query: The document.
  /// - Returns: The step.
  /// - Throws: The error of the encode.
  static func step(_ query: String) throws -> ScriptedPassStep {
    .toolCall(
      name: ToolCatalog.graphQLToolName,
      argumentsJSON: String(decoding: try arguments(of: query), as: UTF8.self))
  }

  /// The arguments of a call that runs `query`.
  ///
  /// - Parameter query: The document.
  /// - Returns: The arguments, as JSON.
  /// - Throws: The error of the encode.
  fileprivate static func arguments(of query: String) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["query": query])
  }
}

/// The file of one `graphql` call whose document holds a value that exists only while the test
/// runs, such as the id of the session. The script holds the path, and the test writes the
/// document before the prompt.
struct GraphQLCallFile: Sendable {
  /// The file of the arguments.
  let url: URL

  /// Makes the file of a call, in a new folder.
  ///
  /// - Parameter label: The label of the folder.
  init(label: String) {
    url = makeResolvedDirectory(label: label).appendingPathComponent("call.json")
  }

  /// The step that runs the document of the file.
  var step: ScriptedPassStep {
    .toolCallFromFile(name: ToolCatalog.graphQLToolName, path: url.path)
  }

  /// Writes the document of the call.
  ///
  /// - Parameter query: The document.
  /// - Throws: The error of the encode or of the write.
  func write(_ query: String) throws {
    try GraphQLCall.arguments(of: query).write(to: url, options: .atomic)
  }
}
