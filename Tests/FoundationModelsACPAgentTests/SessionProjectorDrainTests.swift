import FoundationModelsACP
import Testing

@testable import FoundationModelsACPAgent

/// The drain of the inboxes at the start of a shutdown costs one bound, not one for each session.
@Suite("SessionProjector drain")
struct SessionProjectorDrainTests {
  /// A projector whose sink never returns until `gate` ends: its inbox cannot drain.
  private static func makeStuck(gate: AsyncStream<Void>) async -> SessionProjector {
    let projector = SessionProjector(
      sessionId: SessionId(rawValue: "stuck"), modelName: "stub",
      send: { _ in for await _ in gate {} }, relay: nil, runCallJoins: RunCallJoinTable())
    Task {
      await projector.commandSink(
        .toolCallUpdate(ToolCallUpdate(toolCallId: ToolCallId(rawValue: "call"))))
    }
    return projector
  }

  @Test("stuck sessions cost one bound together, not one bound each")
  func stuckSessionsCostOneBound() async {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    var projectors: [SessionProjector] = []
    for _ in 0..<4 {
      projectors.append(await Self.makeStuck(gate: gate))
    }
    // Let each projector take its item, so the barrier waits behind it.
    for _ in 0..<50 { await Task.yield() }
    let limit = Duration.milliseconds(500)

    let clock = ContinuousClock()
    let start = clock.now
    let drained = await SessionProjector.drain(projectors, within: limit)
    let elapsed = clock.now - start

    #expect(drained == [false, false, false, false])
    // Four bounds one after another would take 2 s.
    #expect(elapsed < .milliseconds(1500))
    release.finish()
  }

  @Test("a session that is not stuck drains at once beside a stuck one")
  func aFreeSessionDrainsBesideAStuckOne() async {
    let (gate, release) = AsyncStream.makeStream(of: Void.self)
    let stuck = await Self.makeStuck(gate: gate)
    let free = SessionProjector(
      sessionId: SessionId(rawValue: "free"), modelName: "stub", send: { _ in }, relay: nil,
      runCallJoins: RunCallJoinTable())
    for _ in 0..<50 { await Task.yield() }

    let drained = await SessionProjector.drain([stuck, free], within: .milliseconds(300))

    #expect(drained == [false, true])
    release.finish()
  }
}
