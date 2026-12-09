import Foundation
import FoundationModelsExtras
import Synchronization

/// The changes of the index of the external sessions that the follow of the transcript search
/// index applied (``TranscriptSearchUpdates/externalChangesApplied()``).
///
/// Each reader gets a stream of its own. The stream first gives the last applied change, when
/// there is one, and then each change that the follow applies after that. It ends when the
/// follow ends. A reader that comes after the end gets the last change, and then the end. So a
/// reader learns of each applied state, and its read ends when no change can come any more.
final class AppliedExternalChanges: Sendable {
  /// The last change, the open readers, and whether the follow ended.
  private struct State {
    /// The last change that the follow applied, or `nil` before the first one.
    var last: ExternalSessionChange?

    /// The input of the stream of each open reader, by its key.
    var readers: [UUID: AsyncStream<ExternalSessionChange>.Continuation] = [:]

    /// Whether the follow ended. No change comes after the end.
    var hasEnded = false
  }

  /// The state, under a lock: the follow and each reader use it from different tasks.
  private let state = Mutex(State())

  /// Makes a new stream of the applied changes (see the type).
  ///
  /// - Returns: The stream.
  func stream() -> AsyncStream<ExternalSessionChange> {
    let (stream, input) = AsyncStream.makeStream(of: ExternalSessionChange.self)
    let key = UUID()
    input.onTermination = { [weak self] _ in
      _ = self?.state.withLock { $0.readers.removeValue(forKey: key) }
    }
    let isOpen = state.withLock { state -> Bool in
      if let last = state.last {
        input.yield(last)
      }
      guard !state.hasEnded else {
        return false
      }
      state.readers[key] = input
      return true
    }
    if !isOpen {
      input.finish()
    }
    return stream
  }

  /// Records that a new follow starts: its changes go to the readers that come after this call.
  func followStarted() {
    state.withLock { $0.hasEnded = false }
  }

  /// Gives a change that the follow applied to each open reader.
  ///
  /// - Parameter change: The change.
  func applied(_ change: ExternalSessionChange) {
    let readers = state.withLock { state in
      state.last = change
      return Array(state.readers.values)
    }
    for reader in readers {
      reader.yield(change)
    }
  }

  /// Records that the follow ended, and ends the stream of each open reader.
  func followEnded() {
    let readers = state.withLock { state in
      state.hasEnded = true
      defer { state.readers = [:] }
      return Array(state.readers.values)
    }
    for reader in readers {
      reader.finish()
    }
  }
}
