import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsRouter
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// A cancelled embed through ``ProfileEmbedding`` returns at the cancel, also
/// when the model under it holds the call and does not see the cancel (card
/// ^z8700f2). A code context stops its index pass with a cancel, and its
/// `stop()` waits for that pass; an embed that waits on a model lock or a
/// queue that ignores the cancel would block the stop, the release of the
/// lease, and each later start of that root.
///
/// The container of the test holds each embed until the test opens its gate,
/// and does not read the cancel. The test cancels the embed while the gate is
/// closed, then opens the gate. An embed that returns at the cancel gives the
/// cancel: the cancel handler resumes it inside `cancel()`, before the gate
/// opens. An embed that does not return at the cancel gives the vectors of
/// the model after the gate opens. So the test ends in both cases, with no
/// time limit.
///
/// Today the embed does not return at the cancel. Extras (^2rk04ry) checks
/// the cancel before each sub-batch, at the wait for the Core ML lock and at
/// the start of the MLX perform, but the hold of this test is inside the
/// call of the model, after those checks: the same case as the embed lock of
/// mlx-swift-lm (`AsyncMutex.lock` has no cancel handler), where a cancelled
/// embed waits for the current holder of the lock. The test is a known issue
/// until a call of the model ends on a cancel.
@Suite struct ProfileEmbeddingCancelTests {
  /// A cancelled embed returns with a cancel before the model lets the call
  /// go.
  @Test func aCancelledEmbedReturnsWhileTheModelHoldsTheCall() async throws {
    let gate = EmbedGate()
    let loader = StubModelLoader(makeEmbeddingContainer: { _ in HoldingEmbeddingContainer(gate: gate) })
    let profile = try await makeStubProfile(
      cacheDirectory: makeResolvedDirectory(label: "ProfileEmbeddingCancelTests-cache"),
      loader: loader)
    let embedding = ProfileEmbedding(embedder: profile.embedding)
    let embed = Task { try await embedding.embed(texts: ["held"]) }
    await gate.waitUntilHeld()

    embed.cancel()
    gate.open()
    let result = await embed.result

    withKnownIssue(
      "An embed does not return at a cancel (Extras ^2rk04ry; mlx-swift-lm AsyncMutex has no cancel handler)"
    ) {
      #expect(throws: CancellationError.self) { try result.get() }
    }
  }
}

/// The gate that holds each embed of a ``HoldingEmbeddingContainer``.
private final class EmbedGate: Sendable {
  /// The state of the gate.
  private struct State {
    /// `true` after ``open()``.
    var isOpen = false

    /// The embeds that wait at the gate.
    var waiting: [CheckedContinuation<Void, Never>] = []

    /// The waits for the first held embed.
    var heldWaits: [CheckedContinuation<Void, Never>] = []

    /// `true` after the first embed reached the gate.
    var isHeld = false
  }

  /// The guarded state.
  private let state = Mutex(State())

  /// Holds the caller until ``open()``. It does not read the cancel of the
  /// task, as a model lock that ignores the cancel.
  func pass() async {
    await withCheckedContinuation { continuation in
      let held = state.withLock { state -> [CheckedContinuation<Void, Never>]? in
        guard !state.isOpen else {
          return nil
        }
        state.waiting.append(continuation)
        state.isHeld = true
        defer { state.heldWaits = [] }
        return state.heldWaits
      }
      guard let held else {
        continuation.resume()
        return
      }
      held.forEach { $0.resume() }
    }
  }

  /// Waits until an embed is held at the gate.
  func waitUntilHeld() async {
    await withCheckedContinuation { continuation in
      let isHeld = state.withLock { state in
        if !state.isHeld {
          state.heldWaits.append(continuation)
        }
        return state.isHeld
      }
      if isHeld {
        continuation.resume()
      }
    }
  }

  /// Lets each held embed and each later embed go.
  func open() {
    let waiting = state.withLock { state in
      state.isOpen = true
      defer { state.waiting = [] }
      return state.waiting
    }
    waiting.forEach { $0.resume() }
  }
}

/// An embedding container that holds each embed at a gate, and does not read
/// the cancel of the task.
private struct HoldingEmbeddingContainer: LoadedEmbeddingContainer {
  /// The gate of the test.
  let gate: EmbedGate

  /// An arbitrary vector length.
  let dimension = 8

  /// Waits at the gate, then gives one vector for each text.
  func embed(texts: [String]) async throws -> [[Float]] {
    await gate.pass()
    return texts.map { _ in [Float](repeating: 0, count: dimension) }
  }
}
