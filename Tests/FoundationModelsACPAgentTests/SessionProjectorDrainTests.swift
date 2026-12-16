import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The drain of the inboxes at the start of a shutdown costs one bound, not one for each session.
///
/// The tests prove it by order, not by time: a loaded Mac made the wall time of four bounds of
/// 0.5 s read 34 s (CI, 2026-12-16), with no fault of the product.
@Suite("SessionProjector drain")
struct SessionProjectorDrainTests {
  /// A projector whose sink never returns until `gate` ends: its inbox cannot drain. The call
  /// returns when the sink holds the first item, so a barrier after it waits behind that item.
  private static func makeStuck(gate: AsyncStream<Void>, named name: String = "stuck") async throws
    -> SessionProjector
  {
    let isHeld = WatchedValue(false)
    let projector = SessionProjector(
      sessionId: SessionId(rawValue: name), modelName: "stub",
      send: { _ in
        isHeld.update { $0 = true }
        for await _ in gate {}
      }, relay: nil, runCallJoins: RunCallJoinTable())
    Task {
      await projector.commandSink(
        .toolCallUpdate(ToolCallUpdate(toolCallId: ToolCallId(rawValue: "call"))))
    }
    _ = try await isHeld.wait(for: "the sink of \(name) holds its item") { $0 }
    return projector
  }

  /// The number of stuck sessions of ``theBoundsOfStuckSessionsRunAtTheSameTime()``.
  private static let stuckCount = 4

  @Test("stuck sessions cost one bound together: the bound of each runs at the same time")
  func theBoundsOfStuckSessionsRunAtTheSameTime() async throws {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    defer { release.finish() }
    var projectors: [SessionProjector] = []
    for index in 0..<Self.stuckCount {
      projectors.append(try await Self.makeStuck(gate: gate, named: "stuck-\(index)"))
    }
    // Each bound waits at the hold. A drain that takes the sessions one after the other starts
    // the second bound only after the first ended, so it never has more than one at the hold.
    let bound = HeldBound()
    let drain = Task {
      await SessionProjector.drain(projectors, within: .seconds(1), bound: bound.wait)
    }

    try await bound.waitForArrivals(Self.stuckCount)
    bound.release()

    #expect(await drain.value == [Bool](repeating: false, count: Self.stuckCount))
  }

  @Test("a session that is not stuck drains while a stuck one still waits for its bound")
  func aFreeSessionDrainsBesideAStuckOne() async throws {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    defer { release.finish() }
    let stuck = try await Self.makeStuck(gate: gate)
    let free = SessionProjector(
      sessionId: SessionId(rawValue: "free"), modelName: "stub", send: { _ in }, relay: nil,
      runCallJoins: RunCallJoinTable())
    // No bound ends before the release, so the free session drains by its inbox alone.
    let bound = HeldBound()
    let stuckDrain = Task { await stuck.drain(within: .seconds(1), bound: bound.wait) }
    try await bound.waitForArrivals(1)

    let isFreeDrained = await free.drain(within: .seconds(1), bound: bound.wait)
    bound.release()

    #expect(isFreeDrained)
    #expect(await stuckDrain.value == false)
  }

  @Test("the drain of stuck sessions on the clock ends at its limit, and prints its time")
  func theDrainOnTheClockEndsAtItsLimit() async throws {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    defer { release.finish() }
    var projectors: [SessionProjector] = []
    for index in 0..<Self.stuckCount {
      projectors.append(try await Self.makeStuck(gate: gate, named: "clock-\(index)"))
    }
    let limit = Duration.milliseconds(500)

    let clock = ContinuousClock()
    let start = clock.now
    let drained = await SessionProjector.drain(projectors, within: limit)

    print(
      "SessionProjectorDrainTests: \(Self.stuckCount) stuck sessions, limit \(limit), "
        + "drain \(clock.now - start)")
    #expect(drained == [Bool](repeating: false, count: Self.stuckCount))
  }
}

/// A bound of a drain that ends when the test releases it, for each drain that waits at it.
private struct HeldBound: Sendable {
  /// The number of drains whose bound started.
  private let arrivals = WatchedValue(0)

  /// Whether the test released the bound.
  private let isReleased = WatchedValue(false)

  /// The bound: it records its start, and returns at the release.
  var wait: SessionProjector.DrainBound {
    { [arrivals, isReleased] _ in
      arrivals.update { $0 += 1 }
      _ = try? await isReleased.wait(for: "the release of the bound") { $0 }
    }
  }

  /// Waits until the bounds of `count` drains run at the same time.
  ///
  /// - Parameter count: The number of bounds.
  /// - Throws: ``ConditionWaitTimedOut`` when fewer bounds start.
  func waitForArrivals(_ count: Int) async throws {
    _ = try await arrivals.wait(for: "\(count) bound(s) of a drain run at the same time") { $0 >= count }
  }

  /// Ends each bound.
  func release() {
    isReleased.update { $0 = true }
  }
}
