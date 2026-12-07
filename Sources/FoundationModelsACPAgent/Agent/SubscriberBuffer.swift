import Synchronization

/// An event of a ``SubscriberBuffer``. It tells what a newer event makes needless.
protocol SubscriberEvent: Sendable {
  /// The name of one part of an event that a newer event can replace.
  associatedtype ReplacementKey: Hashable, Sendable = Never

  /// The parts of this event that a newer event can replace. A newer event with the same key
  /// replaces that part, and an event with no common key replaces nothing. So the buffer finds the
  /// events to change by the key, and does not look at each waiting event.
  var replacementKeys: [ReplacementKey] { get }

  /// The part of this event that a subscriber must still read when `newer` comes before the
  /// subscriber read this event.
  ///
  /// A newer event replaces an older event of the same kind about the same thing, for example
  /// the older record of one session. Then the subscriber that reads the remaining events in
  /// order still ends with the newest state of each thing.
  ///
  /// - Parameter newer: An event that came after this one, with at least one common key.
  /// - Returns: The remaining part, or `nil` when `newer` replaces the whole event.
  func remainder(after newer: Self) -> Self?
}

extension SubscriberEvent where ReplacementKey == Never {
  /// No part: no newer event replaces a part of this event.
  var replacementKeys: [Never] {
    []
  }

  /// The whole event: no newer event replaces it. This is the default.
  func remainder(after newer: Self) -> Self? {
    self
  }
}

/// The events that one subscriber did not read yet, behind an `AsyncStream`.
///
/// The source never waits for the subscriber, and the subscriber loses no state. The buffer has no
/// limit on the number of events. It does not need one: a new event replaces each waiting event
/// that it makes needless (``SubscriberEvent/remainder(after:)``). So the buffer of a subscriber
/// that does not read grows with the number of things that changed, and not with the number of
/// changes. The cost of a new event is the cost of its own parts, and not of the waiting events.
final class SubscriberBuffer<Event: SubscriberEvent>: Sendable {
  /// The events that the subscriber did not read.
  private struct Waiting {
    /// The events by their number. A number that is not here was read or replaced.
    var events: [Int: Event] = [:]

    /// The number of the oldest event that can be here.
    var first = 0

    /// The number of the next event.
    var next = 0

    /// The number of the newest event with each key.
    var newest: [Event.ReplacementKey: Int] = [:]

    /// Adds an event. The event replaces the same parts of the older events.
    ///
    /// - Parameter event: The event.
    mutating func append(_ event: Event) {
      let number = next
      next += 1
      let older = Set(event.replacementKeys.compactMap { newest.updateValue(number, forKey: $0) })
      for olderNumber in older where olderNumber != number {
        events[olderNumber] = events[olderNumber]?.remainder(after: event)
      }
      events[number] = event
    }

    /// Takes the oldest event.
    ///
    /// - Returns: The event, or `nil` when none waits.
    mutating func popFirst() -> Event? {
      while first < next {
        let number = first
        first += 1
        guard let event = events.removeValue(forKey: number) else { continue }
        for key in event.replacementKeys where newest[key] == number {
          newest[key] = nil
        }
        return event
      }
      return nil
    }
  }

  /// The events that the subscriber did not read.
  private let waiting = Mutex(Waiting())

  /// Wakes the reader of the stream.
  private let wake: AsyncStream<Void>.Continuation

  /// Makes an empty buffer.
  ///
  /// - Parameter wake: Wakes the reader of the stream.
  private init(wake: AsyncStream<Void>.Continuation) {
    self.wake = wake
  }

  /// Makes an empty buffer and the stream that its subscriber reads.
  ///
  /// - Returns: The stream and the buffer.
  static func makeStream() -> (stream: AsyncStream<Event>, buffer: SubscriberBuffer<Event>) {
    // A wake has no data, and the reader takes the events from the buffer. So one waiting wake
    // is sufficient for each number of events.
    let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    let buffer = SubscriberBuffer(wake: wake)
    let stream = AsyncStream<Event>(unfolding: {
      while true {
        if let event = buffer.takeFirst() {
          return event
        }
        guard await wakes.first(where: { _ in true }) != nil else {
          // The buffer finished. An event can be there that came before the finish.
          return buffer.takeFirst()
        }
      }
    })
    return (stream, buffer)
  }

  /// Sets the action for the end of the stream: the buffer finished, or the subscriber stopped.
  ///
  /// - Parameter action: The action.
  func onTermination(_ action: @escaping @Sendable () -> Void) {
    wake.onTermination = { _ in action() }
  }

  /// Adds an event. The event replaces each waiting event that it makes needless. The call never
  /// waits.
  ///
  /// - Parameter event: The event.
  func yield(_ event: Event) {
    waiting.withLock { $0.append(event) }
    wake.yield()
  }

  /// Ends the stream after the subscriber read the waiting events.
  func finish() {
    wake.finish()
  }

  /// Takes the oldest waiting event.
  ///
  /// - Returns: The event, or `nil` when none waits.
  private func takeFirst() -> Event? {
    waiting.withLock { $0.popFirst() }
  }
}

extension Array {
  /// The elements whose id is not in a set: the part of the rows of a waiting event that a newer
  /// event does not have (``SubscriberEvent/remainder(after:)``).
  ///
  /// - Parameters:
  ///   - ids: The ids that the newer event has.
  ///   - id: The id of one element.
  /// - Returns: The remaining elements, in order.
  func without<ID: Hashable>(_ ids: Set<ID>, by id: (Element) -> ID) -> [Element] {
    filter { !ids.contains(id($0)) }
  }
}
