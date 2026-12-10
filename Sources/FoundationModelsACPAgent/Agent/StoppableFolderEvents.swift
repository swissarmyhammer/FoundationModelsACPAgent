import CoreServices
import FolderWatch
import Foundation
import Synchronization

/// The FSEvents service of the one folder watcher of the process (``HostFolderWatcher/shared``),
/// with a stop for the end of the process (card ^30w4z4s).
///
/// The service sends each call to the service that it wraps, until ``stopAll()``. The stop ends
/// each stream that runs. After the stop, the service starts no stream, writes no marker, and
/// gives no group of events to a receiver.
///
/// Why: at the exit of the process, the exit handlers of swift-subprocess and of llama/ggml free
/// their state, and a folder event that comes after that time starts work that uses the freed
/// state (a SIGSEGV). The packages that watch through the one watcher (Extras, Kanban, Rules,
/// Skills, Multitool, CodeContext) keep their `WatchedFolder` values themselves, and FolderWatch
/// has no public stop of a `FolderWatcher`. The one point that each event of the process goes
/// through is the service of the watcher, so the host stops the events there.
final class StoppableFolderEvents: FolderEventService {
  /// The streams that run, and whether the service stopped.
  private struct State {
    /// `true` after ``stopAll()``.
    var isStopped = false

    /// Each stream that the service started and that did not end, by its identity.
    var streams: [ObjectIdentifier: StoppableFolderEventStream] = [:]
  }

  /// The service that does the work.
  private let inner: any FolderEventService

  /// The streams and the stop, behind a lock: the calls of a watcher come from three queues.
  private let state = Mutex(State())

  /// `true` after ``stopAll()``, for the groups of events.
  ///
  /// It is not in ``state``, because a group holds this lock while its receiver runs: then the
  /// stop waits for a group that is in progress, and no group gets to a receiver after the stop
  /// returns. A receiver can start a stream or write a marker, which take the lock of ``state``,
  /// so the two locks must be different.
  private let isDeliveryStopped = Mutex(false)

  /// Makes the service.
  ///
  /// - Parameter inner: The service that does the work: `SystemFolderEvents` for the process, or
  ///   a fake of a test.
  init(wrapping inner: any FolderEventService) {
    self.inner = inner
  }

  /// The value of the wrapped service. FolderWatch then counts the watcher of the process in
  /// `FolderWatcher.liveSystemWatcherCount`, which the doctor reads.
  var isSystemService: Bool {
    inner.isSystemService
  }

  func currentEventID() -> FSEventStreamEventId {
    inner.currentEventID()
  }

  /// Starts a stream with the wrapped service, until the stop. After the stop, it gives `nil`:
  /// the watcher then refuses the watch (`FolderWatchError.streamNotStarted`).
  func startStream(
    watching paths: [String],
    groupingLatency: Duration,
    on queue: DispatchQueue,
    delivering deliver: @escaping @Sendable ([FolderEvent]) -> Void
  ) -> (any FolderEventStream)? {
    guard !isStopped else {
      return nil
    }
    let started = inner.startStream(
      watching: paths, groupingLatency: groupingLatency, on: queue,
      delivering: { [weak self] group in self?.give(group, to: deliver) })
    guard let started else {
      return nil
    }
    let stream = StoppableFolderEventStream(started) { [weak self] ended in
      self?.forget(ended)
    }
    return keep(stream) ? stream : nil
  }

  /// Writes the marker with the wrapped service, until the stop. After the stop, it writes
  /// nothing, and it does not throw: no watch needs a proof at the end of the process, and a
  /// throw would give a log record for each folder.
  func writeMarker(atFolder path: String, keeping access: FolderAccess) throws(FolderMarkerFailure) {
    guard !isStopped else {
      return
    }
    try inner.writeMarker(atFolder: path, keeping: access)
  }

  /// Stops the service: ends each stream that runs. After the call returns, no group of events
  /// gets to a receiver, no stream starts, and no marker is written. A second call does nothing.
  ///
  /// Call it at the end of the process, after each package that watches through the service
  /// stopped its work, and not on the queue of the events of a stream.
  func stopAll() async {
    let streams = state.withLock { state in
      state.isStopped = true
      defer { state.streams.removeAll() }
      return Array(state.streams.values)
    }
    isDeliveryStopped.withLock { $0 = true }
    for stream in streams {
      stream.end()
    }
  }

  /// `true` after ``stopAll()``.
  private var isStopped: Bool {
    state.withLock { $0.isStopped }
  }

  /// Gives a group of events to the receiver of a stream, when the service did not stop.
  ///
  /// - Parameters:
  ///   - group: The group.
  ///   - deliver: The receiver of the stream.
  private func give(_ group: [FolderEvent], to deliver: @Sendable ([FolderEvent]) -> Void) {
    isDeliveryStopped.withLock { isStopped in
      guard !isStopped else {
        return
      }
      deliver(group)
    }
  }

  /// Keeps a started stream for the stop. A stream that started while the service stopped is
  /// ended at once.
  ///
  /// - Parameter stream: The started stream.
  /// - Returns: `true` when the service keeps the stream; `false` when the service stopped and
  ///   ended the stream.
  private func keep(_ stream: StoppableFolderEventStream) -> Bool {
    let isKept = state.withLock { state in
      guard !state.isStopped else {
        return false
      }
      state.streams[ObjectIdentifier(stream)] = stream
      return true
    }
    if !isKept {
      stream.end()
    }
    return isKept
  }

  /// Forgets a stream that ended.
  ///
  /// - Parameter stream: The stream.
  private func forget(_ stream: StoppableFolderEventStream) {
    _ = state.withLock { state in
      state.streams.removeValue(forKey: ObjectIdentifier(stream))
    }
  }
}

/// A stream of ``StoppableFolderEvents``: it ends the stream of the wrapped service one time.
///
/// The watcher ends each stream on its teardown queue, and ``StoppableFolderEvents/stopAll()``
/// ends each stream that runs. The two can come for one stream, and the stream of the system must
/// end only one time: a second end releases an FSEvents stream that is free.
private final class StoppableFolderEventStream: FolderEventStream {
  /// The stream of the wrapped service.
  private let inner: any FolderEventStream

  /// Tells the service that the stream ended.
  private let didEnd: @Sendable (StoppableFolderEventStream) -> Void

  /// `true` until the first end.
  private let isRunning = Mutex(true)

  /// Holds a started stream.
  ///
  /// - Parameters:
  ///   - inner: The stream of the wrapped service.
  ///   - didEnd: Tells the service that the stream ended.
  init(
    _ inner: any FolderEventStream,
    didEnd: @escaping @Sendable (StoppableFolderEventStream) -> Void
  ) {
    self.inner = inner
    self.didEnd = didEnd
  }

  /// Ends the stream of the wrapped service at the first call. A later call does nothing.
  func end() {
    let isFirstEnd = isRunning.withLock { isRunning in
      defer { isRunning = false }
      return isRunning
    }
    guard isFirstEnd else {
      return
    }
    inner.end()
    didEnd(self)
  }
}
