import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// The events that a subscriber did not read (``SubscriberBuffer``), and the rule of each event
/// type for a newer event (``SubscriberEvent/remainder(after:)``).
@Suite struct SubscriberBufferTests {
  /// One record of a catalog.
  private struct Record: Identifiable, Equatable, Sendable {
    /// The id of the record.
    let id: String

    /// The state of the record.
    var version = 1
  }

  /// A change of a catalog with text domains.
  private typealias Change = ContentCatalogChange<String, Record>

  /// Reads the events of a stream until it ends.
  ///
  /// - Parameter stream: The stream.
  /// - Returns: The events, in order.
  private static func drain<Event: Sendable>(_ stream: AsyncStream<Event>) async -> [Event] {
    await stream.reduce(into: []) { $0.append($1) }
  }

  // MARK: - The buffer

  /// The subscriber gets the events that came before the finish, in order, and then the end.
  @Test func theStreamGivesTheWaitingEventsAndThenEnds() async {
    let (stream, buffer) = SubscriberBuffer<SessionId>.makeStream()
    let ids = ["a", "b", "a"].map(SessionId.init(rawValue:))
    for id in ids {
      buffer.yield(id)
    }
    buffer.finish()

    #expect(await Self.drain(stream) == ids)
  }

  /// A subscriber that waits gets an event that comes later.
  @Test func aWaitingSubscriberGetsALaterEvent() async {
    let (stream, buffer) = SubscriberBuffer<SessionId>.makeStream()
    let first = Task { await stream.first { _ in true } }

    buffer.yield(SessionId(rawValue: "late"))

    #expect(await first.value == SessionId(rawValue: "late"))
  }

  /// The end of the subscriber ends the stream: the task of the source can stop.
  @Test func theBufferTellsTheEndOfItsSubscriber() async throws {
    let ended = WatchedValue(false)
    do {
      let (_, buffer) = SubscriberBuffer<SessionId>.makeStream()
      buffer.onTermination { ended.update { $0 = true } }
    }

    #expect(try await ended.wait(for: "the end of the stream") { $0 })
  }

  /// An event that counts the calls of its rule for a newer event.
  private struct CountedEvent: SubscriberEvent, Equatable {
    /// The key of the event.
    let key: Int

    /// The number of the calls of the rule, of all events.
    let calls: WatchedValue<Int>

    /// The key.
    var replacementKeys: [Int] {
      [key]
    }

    /// Counts the call. A newer event with the same key replaces the event.
    ///
    /// - Parameter newer: The newer event.
    /// - Returns: `nil` for the same key, else the event.
    func remainder(after newer: CountedEvent) -> CountedEvent? {
      calls.update { $0 += 1 }
      return newer.key == key ? nil : self
    }

    /// Whether two events have the same key.
    static func == (left: CountedEvent, right: CountedEvent) -> Bool {
      left.key == right.key
    }
  }

  /// A new event costs no work for the waiting events of other things. So many events with no
  /// reader do not make the source slow.
  @Test func aNewEventLooksOnlyAtTheEventsOfTheSameThing() async {
    let (stream, buffer) = SubscriberBuffer<CountedEvent>.makeStream()
    let calls = WatchedValue(0)
    let keys = Array(0..<1_000)
    for key in keys + [0] {
      buffer.yield(CountedEvent(key: key, calls: calls))
    }
    buffer.finish()

    #expect(calls.value == 1)
    #expect(await Self.drain(stream).map(\.key) == keys.dropFirst() + [0])
  }

  // MARK: - The changes of a catalog

  /// A newer change replaces the waiting records and ids of the same kind and the same domain,
  /// and nothing else.
  @Test func aNewerCatalogChangeReplacesTheSameRecordsOnly() async {
    let (stream, buffer) = SubscriberBuffer<Change>.makeStream()
    let changes: [Change] = [
      .domainRemoved("x"),
      .changed("x", [Record(id: "1"), Record(id: "2")]),
      .changed("y", [Record(id: "1")]),
      .removed("x", ["3", "4"]),
      .changed("x", [Record(id: "1", version: 2)]),
      .removed("x", ["4"]),
      .domainRemoved("x"),
    ]
    for change in changes {
      buffer.yield(change)
    }
    buffer.finish()

    #expect(
      await Self.drain(stream) == [
        .changed("x", [Record(id: "2")]),
        .changed("y", [Record(id: "1")]),
        .removed("x", ["3"]),
        .changed("x", [Record(id: "1", version: 2)]),
        .removed("x", ["4"]),
        .domainRemoved("x"),
      ])
  }

  // MARK: - The changes of the external sessions

  /// The progress of an index.
  ///
  /// - Parameter filesRead: The number of read files.
  /// - Returns: The progress.
  private static func progress(_ filesRead: Int) -> ExternalSessionIndexState {
    ExternalSessionIndexState(filesFound: 2, filesRead: filesRead, isComplete: filesRead == 2)
  }

  /// An element that only gives an old progress goes away. A removed session stays before its new
  /// row, as the rebuild of an index gives them.
  @Test func aNewerExternalChangeReplacesTheProgressAndTheSameSessions() async {
    let (stream, buffer) = SubscriberBuffer<ExternalSessionChange>.makeStream()
    let id = ExternalSessionID(source: "claude-code", sourceID: "1")
    let removal = ExternalSessionChange(changed: [], removed: [id], indexState: Self.progress(0))
    let newest = ExternalSessionChange(changed: [], indexState: Self.progress(2))
    for change in [
      ExternalSessionChange(changed: [], indexState: Self.progress(0)), removal,
      ExternalSessionChange(changed: [], indexState: Self.progress(1)), newest,
    ] {
      buffer.yield(change)
    }
    buffer.finish()

    #expect(await Self.drain(stream) == [removal, newest])
  }

  /// The end of the build of the index stays until a newer event has it: a subscriber of one
  /// folder gets the end of the build only from that event.
  @Test func theEndOfTheBuildStaysAfterANewerEvent() async {
    let (stream, buffer) = SubscriberBuffer<ExternalSessionIndexEvent>.makeStream()
    for completesBuild in [true, true, false] {
      buffer.yield(
        ExternalSessionIndexEvent(
          changed: [], removed: [], indexState: Self.progress(2), completesBuild: completesBuild))
    }
    buffer.finish()

    #expect(await Self.drain(stream).map(\.completesBuild) == [true, false])
  }
}
