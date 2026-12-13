import Foundation
import Logging
import MCP
import MCPTestServer

/// Wraps the server transport of a ``LoopbackHTTPServer``, and drops each question (`elicitation/create`)
/// that the server sends. A server with an old SDK stores a question that comes before the event
/// stream of the client is open and never sends it. This double plays that server: the call that
/// waits for the answer then does not end by itself.
actor QuestionDroppingTransport: WrappingTransport, HTTPContextProviding {
  /// The server transport that gets each other operation.
  private let serverTransport: StatefulHTTPServerTransport

  /// The transport that gets each operation: the server transport.
  var wrapped: any Transport { serverTransport }

  /// The receive stream of ``wrapped``, cached by the connect.
  var wrappedReceiveStream: AsyncThrowingStream<Data, Swift.Error>?

  /// The logger of this double. It logs nothing.
  nonisolated let logger = Logger(label: "mcp.transport.question-dropping") { _ in SwiftLogNoOpLogHandler() }

  /// The method of a question of a server.
  private static let questionMethod = Data("elicitation/create".utf8)

  /// Makes the double.
  ///
  /// - Parameter serverTransport: The server transport of the loopback.
  init(wrapping serverTransport: StatefulHTTPServerTransport) {
    self.serverTransport = serverTransport
  }

  /// Delegates the connect to the server transport.
  ///
  /// - Throws: What the connect of the server transport throws.
  func connect() async throws {
    try await connectWrapped()
  }

  /// Sends `data` to the client, unless it is a question.
  ///
  /// - Parameter data: The message of the server.
  /// - Throws: What the send of the server transport throws.
  func send(_ data: Data) async throws {
    guard data.range(of: Self.questionMethod) == nil else {
      return
    }
    try await serverTransport.send(data)
  }

  /// Delegates to the server transport, so the server sees the same HTTP context.
  ///
  /// - Parameter id: The id of a request of the client.
  /// - Returns: The HTTP request of `id`, or `nil`.
  func httpRequestContext(for id: ID) async -> HTTPRequest? {
    await serverTransport.httpRequestContext(for: id)
  }
}
