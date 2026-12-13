import FoundationModelsACPAgentTestSupport

/// One scripted arrival of a signal watch, which also tells when the reader of the watch handled
/// it.
///
/// The reader of a watch asks for the next arrival after it did its work for the arrival before.
/// So the second ask proves that the work of the first arrival is done. Thus a test waits for that
/// proof, and a reader that did not do its work makes the test fail, not wait.
///
/// It is for a reader that reads each arrival, for example the watches of `ProcessEndWindow`.
struct ScriptedSignal<Element: Sendable>: Sendable {
  /// The arrivals that the watch gives: the one arrival, and then the end.
  let arrivals: AsyncStream<Element>

  /// Finishes when the reader asked for the arrival after the first one.
  private let handled: AsyncStream<Never>

  /// Makes the script.
  ///
  /// - Parameters:
  ///   - arrival: The one arrival.
  ///   - ready: Returns when the arrival can come.
  init(_ arrival: Element, after ready: @escaping @Sendable () async -> Void = {}) {
    let (handled, isHandled) = AsyncStream<Never>.makeStream()
    let pending = PendingArrival(arrival)
    self.handled = handled
    arrivals = AsyncStream(unfolding: {
      await ready()
      let next = await pending.take()
      if case .none = next {
        isHandled.finish()
      }
      return next
    })
  }

  /// Returns when the reader handled the arrival, or at once when the task of the caller is
  /// cancelled.
  func waitUntilHandled() async {
    await TestWait.guarding("the stream loop over _ in handled") {
      for await _ in handled {}
    }
  }

  /// The arrival that did not come yet.
  private actor PendingArrival {
    /// The arrival, or `nil` after it came.
    private var arrival: Element?

    /// Makes the pending arrival.
    ///
    /// - Parameter arrival: The arrival.
    init(_ arrival: Element) {
      self.arrival = arrival
    }

    /// Gives the arrival one time.
    ///
    /// - Returns: The arrival at the first call, and then `nil`.
    func take() -> Element? {
      defer { arrival = nil }
      return arrival
    }
  }
}
