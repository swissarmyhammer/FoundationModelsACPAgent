import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import MCP
import Testing

@testable import FoundationModelsACPAgent

/// A connect that a `disconnect()` replaced (card ^9pg6dpr). Multitool ends such a connect with
/// `CancellationError`, as it ends a connect that the caller cancelled. The agent tells the two
/// apart with `Task.isCancelled`: a replaced connect is not "the user cancelled".
@Suite struct MCPConnectReplacedTests {
  /// A gate for a transport factory that the test holds: the factory tells that it runs, and
  /// then waits until the test opens the gate.
  private struct FactoryGate: Sendable {
    /// Gets one value when the factory runs.
    let entered: AsyncStream<Void>

    /// The end of ``entered``.
    private let enter: AsyncStream<Void>.Continuation

    /// Gets one value when the test opens the gate.
    private let opened: AsyncStream<Void>

    /// The end of ``opened``.
    private let open: AsyncStream<Void>.Continuation

    /// Makes a closed gate.
    init() {
      (entered, enter) = AsyncStream.makeStream()
      (opened, open) = AsyncStream.makeStream()
    }

    /// The factory: it tells that it runs, waits for the gate, and then makes no transport.
    ///
    /// - Throws: `CancellationError` after the gate opens, so no transport comes.
    func factory() async throws -> any Transport {
      enter.yield()
      await TestWait.guarding("the stream loop over _ in opened") {
        for await _ in opened { break }
      }
      throw CancellationError()
    }

    /// Opens the gate, so the factory ends.
    func release() {
      open.yield()
    }
  }

  /// A connect that a `disconnect()` replaced throws the error of a replaced connect, and not
  /// the error of a cancel.
  @Test func aReplacedConnectIsNotACancelOfTheCaller() async throws {
    let server = MCPServer(name: "replaced", userPresence: .interactive)
    let gate = FactoryGate()
    let connect = Task {
      try await MCPComposition.connectUntilCancelled(server, via: { try await gate.factory() })
    }
    await TestWait.guarding("the stream loop over _ in gate.entered") {
      for await _ in gate.entered { break }
    }

    // The disconnect ends after the transport of the attempt closed, thus it waits for the
    // factory. The connect itself ends at once, before the gate opens.
    let disconnect = Task { await server.disconnect() }
    let result = await connect.result
    gate.release()
    await disconnect.value

    #expect(throws: MCPCompositionError.connectReplaced) { try result.get() }
  }

  /// The reason of a replaced connect is its own reason, not the reason of a cancel.
  @Test func aReplacedConnectHasItsOwnReason() {
    let reason = MCPComposition.ServerOutcome.FailureReason(
      connectError: MCPCompositionError.connectReplaced)

    #expect(reason == .connectReplaced)
  }
}
