import FoundationModelsACPAgentTestSupport
import Testing

/// The deadline of the body of a test with the `.closesHarnesses` trait. A body that waits on a
/// product call that never returns must end the test with a failure that names it, and not hold
/// its slot of the gate for ever.
@Suite struct ClosesHarnessesDeadlineTests {
  /// The deadline of the body in these tests. SOURCE: none is needed for its size: the body of
  /// the test never ends by itself, so any value ends the wait. It is the shortest value that is
  /// still a timer and not an immediate expiry.
  private static let shortDeadline = Duration.milliseconds(100)

  /// The text that the recorded issue carries.
  private static let expiryText = "did not end in"

  @Test
  func aBodyThatDoesNotEndGetsAFailureAndItsEndActionsRun() async throws {
    let trait = ClosesHarnessesTrait(gate: SlotQueue(width: 1), deadline: Self.shortDeadline)

    await withKnownIssue {
      try? await trait.run {
        // The body waits for an event that only the end actions of the scope give.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          HarnessRegistry.runAtTheEndOfTheCurrentTest { continuation.resume() }
        }
      }
    } matching: { issue in
      issue.description.contains(Self.expiryText)
    }
  }

  @Test
  func aBodyThatEndsInItsDeadlineFailsNothing() async throws {
    let trait = ClosesHarnessesTrait(gate: SlotQueue(width: 1), deadline: TestWait.limit)

    try await trait.run {}
  }
}
