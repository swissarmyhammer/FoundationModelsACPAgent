import Foundation
import FoundationModelsExtras
import FoundationModelsRouter

@testable import FoundationModelsACPAgent

/// Runs a call of a test as a tool call of a model run: the call has a `ToolContext`, as each
/// tool call of a session has. The gate of an endpoint refuses a change with no viewer and no
/// `ToolContext` (`UNKNOWN_CALLER`), so a test that means a model's change makes it here.
enum TestModelRun {
  /// Runs `body` with the `ToolContext` of one model run of a session with no user and no
  /// folder: the tests that use it name their folder in each call (`cwd`).
  ///
  /// - Parameters:
  ///   - tool: The name of the tool of the call.
  ///   - op: The op of the call.
  ///   - body: The call.
  /// - Returns: What `body` returns.
  /// - Throws: What `body` throws.
  static func run<Value: Sendable>(
    tool: String, op: String, _ body: () async throws -> Value
  ) async throws -> Value {
    let context = ToolContext(
      sessionID: ULID(), runPlane: RunPlane(userPresence: .headless),
      sink: DroppingOperationEventSink(), tool: tool, op: op,
      completionToken: ToolContext.makeCompletionToken(), isCancelled: { false },
      inlineSettleGrace: CatalogContext.defaultInlineSettleGrace,
      correctiveRetryCap: CatalogContext.correctiveRetryCap,
      personNoticeSink: DroppingPersonNoticeSink(),
      // The model run of the test has no session folder.
      workingDirectory: nil)
    return try await ToolContext.$current.withValue(context) {
      try await body()
    }
  }
}

/// An event sink that drops each event: the tests of ``TestModelRun`` read the answer of the
/// call, not its events. The protocol drops each other kind of record by default.
private struct DroppingOperationEventSink: OperationEventSink {
  /// Drops an event.
  ///
  /// - Parameter event: The event.
  func post(event _: OperationEvent) async {}
}
