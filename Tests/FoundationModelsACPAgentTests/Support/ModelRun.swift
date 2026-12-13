import Foundation
import GraphQL
import FoundationModelsACP
import FoundationModelsExtras
import Testing
import ULID

@testable import FoundationModelsACPAgent

/// The tool call of a model run, for a test that calls an endpoint of the agent directly as a
/// model (card `^xh0zmsz`).
///
/// The caller of an endpoint says who it is: a person gives a viewer (``PersonViewer``), and a
/// model run calls with no viewer inside its `ToolContext`. A test that changes a setting as a
/// model runs the call in ``context``.
enum ModelRun {
  /// The context of one tool call of a root model run in an interactive session.
  static let context = context(of: ULID())

  /// The context of one tool call of a root model run in one interactive session.
  ///
  /// The context has no working directory (`nil` on purpose): the endpoint that a test calls
  /// holds the folder of its session, and no test of this run reads the folder of the call.
  ///
  /// - Parameter session: The session of the run.
  /// - Returns: The context.
  static func context(of session: ULID) -> ToolContext {
    ToolContext(
      sessionID: session, runPlane: RunPlane(userPresence: .interactive),
      sink: DroppingEventSink(), tool: "settings", op: "query settings",
      completionToken: RunPlane.makeCompletionToken(), isCancelled: { false },
      inlineSettleGrace: CatalogContext.defaultInlineSettleGrace, correctiveRetryCap: nil,
      personNoticeSink: DroppingPersonNoticeSink(), workingDirectory: nil)
  }

  /// Runs `body` as the tool call of a model run (``context``).
  ///
  /// - Parameter body: The call.
  /// - Returns: The result of the call.
  /// - Throws: What the call throws.
  static func run<Result: Sendable>(
    _ body: @Sendable () async throws -> Result
  ) async rethrows -> Result {
    try await ToolContext.$current.withValue(context) { try await body() }
  }

  /// Runs `body` as the tool call of a model run of one session of the agent, so a tool of
  /// that session (for example its `graphql` tool) calls the groups of that session.
  ///
  /// - Parameters:
  ///   - session: The session of the run.
  ///   - body: The call.
  /// - Returns: The result of the call.
  /// - Throws: An expectation failure when the id of the session is not a ULID, or what the
  ///   call throws.
  static func run<Result: Sendable>(
    in session: SessionId, _ body: @Sendable () async throws -> Result
  ) async throws -> Result {
    let id = try #require(ULID(ulidString: session.rawValue))
    return try await ToolContext.$current.withValue(context(of: id)) { try await body() }
  }

  /// A sink that drops each event of the tool call: the tests read the response only.
  private struct DroppingEventSink: OperationEventSink {
    /// Drops `event`.
    ///
    /// - Parameter event: The event to drop.
    func post(event: OperationEvent) async {}
  }
}

extension SettingsGraph {
  /// Calls the endpoint as the tool call of a model run (``ModelRun/context``), as a session of
  /// the agent calls it through the `graphql` tool: with no viewer.
  ///
  /// - Parameter arguments: The arguments of the call.
  /// - Returns: The GraphQL response as JSON text.
  /// - Throws: What ``execute(query:variables:operationName:viewer:)`` throws.
  func callAsModel(arguments: GraphQLArguments) async throws -> String {
    let query = arguments.query
    let variables = arguments.variables
    let operationName = arguments.operationName
    return try await ModelRun.run { [self] in
      try await execute(
        query: query, variables: variables, operationName: operationName, viewer: nil)
    }
  }
}
