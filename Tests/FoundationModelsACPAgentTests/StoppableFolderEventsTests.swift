import CoreServices
import FolderWatch
import FolderWatchTestSupport
import Foundation
import FoundationModelsACPAgentTestSupport
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The stop of the folder events of the process at its end (card ^30w4z4s): after
/// ``StoppableFolderEvents/stopAll()``, no stream of the service runs, no late group of events
/// gets to a receiver, and the service starts no new stream and writes no marker.
@Suite struct StoppableFolderEventsTests {
  /// The grouping latency of each stream of a test. The fakes give each event themselves, so the
  /// value only has to be more than zero (the precondition of `FolderWatcher.init`).
  private static let groupingLatency = FolderWatcher.defaultGroupingLatency

  /// The queue of the groups of each stream of a test. The fakes give each group on the thread of
  /// the test, so the queue gets no job.
  private static let queue = DispatchQueue(label: "StoppableFolderEventsTests")

  /// The path of each stream of a test. The fakes read no folder.
  private static let paths = ["/private/tmp/stoppable-folder-events"]

  /// A group of one event, as FSEvents gives it.
  private static let group = [
    FolderEvent(
      path: paths[0], flags: FSEventStreamEventFlags(kFSEventStreamEventFlagNone), id: 1)
  ]

  /// Starts a stream of `service` that counts the groups it gets.
  ///
  /// - Parameters:
  ///   - service: The service.
  ///   - groups: The count of the groups that the stream gets.
  /// - Returns: The stream.
  /// - Throws: When the service gives no stream.
  private static func startCountingStream(
    of service: StoppableFolderEvents, into groups: GroupCount
  ) throws -> any FolderEventStream {
    let stream = service.startStream(
      watching: paths, groupingLatency: groupingLatency, on: queue,
      delivering: { _ in groups.add() })
    return try #require(stream)
  }

  /// A group that FSEvents gives after the stop (a callback that was late) gets to no receiver:
  /// a control service over the same fake, which did not stop, gets the same group.
  @Test func aGroupAfterStopAllGetsToNoReceiver() async throws {
    let late = LateFolderEvents()
    let stopped = StoppableFolderEvents(wrapping: late)
    let control = StoppableFolderEvents(wrapping: late)
    let stoppedGroups = GroupCount()
    let controlGroups = GroupCount()
    _ = try Self.startCountingStream(of: stopped, into: stoppedGroups)
    _ = try Self.startCountingStream(of: control, into: controlGroups)

    await stopped.stopAll()
    late.give(Self.group)

    try #require(controlGroups.value == 1)
    #expect(stoppedGroups.value == 0)
  }

  /// The stop ends each stream that runs.
  @Test func stopAllEndsEachRunningStream() async throws {
    let late = LateFolderEvents()
    let service = StoppableFolderEvents(wrapping: late)
    _ = try Self.startCountingStream(of: service, into: GroupCount())
    _ = try Self.startCountingStream(of: service, into: GroupCount())

    await service.stopAll()

    #expect(late.endCount == 2)
  }

  /// A later end of a stream that the stop ended, by its watcher, does not end the stream of the
  /// system a second time: a second end of an FSEvents stream releases freed memory.
  @Test func anEndAfterStopAllEndsNoStreamASecondTime() async throws {
    let late = LateFolderEvents()
    let service = StoppableFolderEvents(wrapping: late)
    let stream = try Self.startCountingStream(of: service, into: GroupCount())

    await service.stopAll()
    stream.end()

    #expect(late.endCount == 1)
  }

  /// After the stop, the service starts no stream: the watcher then refuses each new watch.
  @Test func aStartAfterStopAllGivesNoStream() async {
    let service = StoppableFolderEvents(wrapping: LateFolderEvents())

    await service.stopAll()
    let stream = service.startStream(
      watching: Self.paths, groupingLatency: Self.groupingLatency, on: Self.queue,
      delivering: { _ in })

    #expect(stream == nil)
  }

  /// After the stop, the service writes no marker to a folder.
  @Test func aMarkerAfterStopAllWritesNothing() async throws {
    let late = LateFolderEvents()
    let service = StoppableFolderEvents(wrapping: late)
    let folder = makeResolvedDirectory(label: "StoppableFolderEventsTests-marker")
    let access = try FolderAccess(ofFolderAt: folder.path)

    await service.stopAll()
    try service.writeMarker(atFolder: folder.path, keeping: access)

    #expect(late.markerCount == 0)
  }

  /// The service over the system service is a system service, so the doctor still counts the
  /// one watcher of the process (`FolderWatcher.liveSystemWatcherCount`).
  @Test func theServiceOverTheSystemServiceIsASystemService() {
    #expect(StoppableFolderEvents(wrapping: SystemFolderEvents()).isSystemService)
  }

  /// After the stop, a watcher over the service has no stream that runs.
  @Test func stopAllLeavesNoStreamOfAWatcherRunning() async throws {
    let quiet = QuietFolderEvents()
    let service = StoppableFolderEvents(wrapping: quiet)
    let watcher = FolderWatcher(events: service, clock: GivenClock())
    let watched = try await watcher.watch(
      makeResolvedDirectory(label: "StoppableFolderEventsTests-running"))
    try #require(quiet.runningCount == 1)

    await service.stopAll()

    #expect(quiet.runningCount == 0)
    await watched.stop()
  }

  /// After the stop, a watcher over the service refuses the watch of a new folder.
  @Test func aWatchAfterStopAllIsRefused() async {
    let service = StoppableFolderEvents(wrapping: QuietFolderEvents())
    let watcher = FolderWatcher(events: service, clock: GivenClock())

    await service.stopAll()

    await #expect(throws: FolderWatchError.self) {
      _ = try await watcher.watch(makeResolvedDirectory(label: "StoppableFolderEventsTests-new"))
    }
  }
}

/// The count of the groups that one stream of a test got.
private final class GroupCount: Sendable {
  /// The count, behind a lock: a stream can give a group on any thread.
  private let count = Mutex(0)

  /// The count now.
  var value: Int {
    count.withLock { $0 }
  }

  /// Adds one group.
  func add() {
    count.withLock { $0 += 1 }
  }
}

/// A fake FSEvents service whose streams keep their receivers after their end: a group that the
/// test gives after the end gets to each receiver, as a callback of FSEvents that was late.
private final class LateFolderEvents: FolderEventService {
  /// The receiver of each stream that the service started, and the records of the fake.
  private struct Records {
    /// The receiver of each started stream, also of an ended stream.
    var receivers: [@Sendable ([FolderEvent]) -> Void] = []

    /// The count of the ends of the streams.
    var ends = 0

    /// The count of the markers that the service wrote.
    var markers = 0
  }

  /// The records, behind a lock: the calls of a watcher come from three queues.
  private let records = Mutex(Records())

  /// The count of the ends of the streams of the service.
  var endCount: Int {
    records.withLock { $0.ends }
  }

  /// The count of the markers that the service wrote.
  var markerCount: Int {
    records.withLock { $0.markers }
  }

  func currentEventID() -> FSEventStreamEventId {
    FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
  }

  func startStream(
    watching paths: [String],
    groupingLatency: Duration,
    on queue: DispatchQueue,
    delivering deliver: @escaping @Sendable ([FolderEvent]) -> Void
  ) -> (any FolderEventStream)? {
    records.withLock { $0.receivers.append(deliver) }
    return LateFolderEventStream { [weak self] in
      self?.records.withLock { $0.ends += 1 }
    }
  }

  func writeMarker(atFolder path: String, keeping access: FolderAccess) throws(FolderMarkerFailure) {
    records.withLock { $0.markers += 1 }
  }

  /// Gives a group to the receiver of each stream that the service started, also of an ended
  /// stream.
  ///
  /// - Parameter group: The group.
  func give(_ group: [FolderEvent]) {
    for receiver in records.withLock({ $0.receivers }) {
      receiver(group)
    }
  }
}

/// A stream of ``LateFolderEvents``: its end only counts the end.
private final class LateFolderEventStream: FolderEventStream {
  /// Counts the end.
  private let countEnd: @Sendable () -> Void

  /// Makes the stream.
  ///
  /// - Parameter countEnd: Counts the end.
  init(countEnd: @escaping @Sendable () -> Void) {
    self.countEnd = countEnd
  }

  func end() {
    countEnd()
  }
}
