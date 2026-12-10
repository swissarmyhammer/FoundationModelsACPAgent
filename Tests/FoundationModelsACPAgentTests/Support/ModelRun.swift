import Foundation
import FoundationModelsExtras
import ULID

@testable import FoundationModelsACPAgent

/// The tool call of a model run, for a test that calls an endpoint of the agent directly as a
/// model (card `^xh0zmsz`).
///
/// The caller of an endpoint says who it is: a person gives a viewer (``PersonViewer``), and a
/// model run calls with no viewer inside its `ToolContext`. A test that changes a setting as a
/// model runs the call in ``context``. A write of a model records no address of a secret (card
/// ^m9df7c5).
enum ModelRun {
  /// The context of one tool call of a root model run in an interactive session.
  static let context = ToolContext(
    sessionID: ULID(), runPlane: RunPlane(userPresence: .interactive),
    sink: DroppingEventSink(), tool: "settings", op: "query settings",
    completionToken: RunPlane.makeCompletionToken(), isCancelled: { false },
    inlineSettleGrace: CatalogContext.defaultInlineSettleGrace, correctiveRetryCap: nil,
    personNoticeSink: DroppingPersonNoticeSink())

  /// Runs `body` as the tool call of a model run (``context``).
  ///
  /// - Parameter body: The call.
  /// - Returns: The result of the call.
  /// - Throws: What the call throws.
  static func run<Result: Sendable>(
    _ body: @Sendable () async throws -> Result
  ) async rethrows -> Result {
    try await ToolContext.$current.withValue(context, operation: body)
  }

  /// A sink that drops each event of the tool call: the tests read the response only.
  private struct DroppingEventSink: OperationEventSink {
    /// Drops `event`.
    ///
    /// - Parameter event: The event to drop.
    func post(event: OperationEvent) async {}
  }
}

extension SettingsTool {
  /// Calls the tool as the tool call of a model run (``ModelRun/context``), as a session of the
  /// agent calls it.
  ///
  /// - Parameter arguments: The arguments of the call.
  /// - Returns: The GraphQL response as JSON text.
  /// - Throws: What ``call(arguments:)`` throws.
  func callAsModel(arguments: GraphQLArguments) async throws -> String {
    try await ModelRun.run { [self] in
      try await call(arguments: arguments)
    }
  }
}
