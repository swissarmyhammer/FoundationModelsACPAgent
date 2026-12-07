import FoundationModelsACP
import FoundationModelsRouter
import Synchronization

/// The subscribers of one source of events. Each subscriber gets its own stream of each event
/// after it subscribed.
///
/// The source never waits for a subscriber. The events that a subscriber did not read wait in its
/// ``SubscriberBuffer``, so a slow subscriber loses no state.
final class SubscriberFeed<Event: SubscriberEvent>: Sendable {
  /// The streams of the subscribers, by the number of each subscriber.
  private struct Subscribers {
    /// The number of the next subscriber.
    var nextNumber = 0

    /// The buffer of the stream of each subscriber, by its number.
    var buffers: [Int: SubscriberBuffer<Event>] = [:]
  }

  /// The streams of the subscribers.
  private let subscribers = Mutex(Subscribers())

  /// Makes the stream of a new subscriber.
  ///
  /// - Returns: The stream. It gives each event after this call.
  func subscribe() -> AsyncStream<Event> {
    let (stream, buffer) = SubscriberBuffer<Event>.makeStream()
    let number = subscribers.withLock { subscribers in
      let number = subscribers.nextNumber
      subscribers.nextNumber += 1
      subscribers.buffers[number] = buffer
      return number
    }
    buffer.onTermination { [weak self] in
      self?.unsubscribe(number)
    }
    return stream
  }

  /// Ends the stream of each subscriber, so a subscriber that reads it stops.
  deinit {
    for buffer in subscribers.withLock({ $0.buffers.values }) {
      buffer.finish()
    }
  }

  /// Gives events to each subscriber, in order. The call never waits.
  ///
  /// - Parameter events: The events.
  func publish(_ events: [Event]) {
    let buffers = subscribers.withLock { Array($0.buffers.values) }
    for buffer in buffers {
      for event in events {
        buffer.yield(event)
      }
    }
  }

  /// Removes the stream of a subscriber that ended.
  ///
  /// - Parameter number: The number of the subscriber.
  private func unsubscribe(_ number: Int) {
    subscribers.withLock { _ = $0.buffers.removeValue(forKey: number) }
  }
}

/// The turn end of a session (``RoutedACPAgent/turnEnds()``). No newer turn end replaces it: a
/// host gets one event for each turn. An event is one id, and the history of its turn is much
/// larger.
extension SessionId: SubscriberEvent {}

/// The removal of a session (``RoutedACPAgent/contentRemovalFeed``). No newer removal replaces
/// it: each session goes away one time.
extension ULID: SubscriberEvent {}
