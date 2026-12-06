import Foundation
import FoundationModelsRouter

extension TranscriptEvent {
  /// The recorded events of one session under a directory, in recorded order.
  ///
  /// This is the one read of the events of one session. A directory can also hold the events of
  /// other sessions, for example the journals of the forks of a session. The read keeps only the
  /// events of the session itself.
  ///
  /// - Parameters:
  ///   - session: The recorded id of the session whose events to keep.
  ///   - directory: The recording root or the transcript directory to read.
  /// - Returns: The events of the session.
  /// - Throws: Whatever ``TranscriptEvent/read(under:)`` throws.
  static func recorded(by session: ULID, under directory: URL) throws -> [TranscriptEvent] {
    try read(under: directory).filter { $0.sessionId == session }
  }
}
