import Foundation
@_spi(Testing) import FoundationModelsRouter

@testable import FoundationModelsACPAgent

/// The one release of the live sessions of a first agent before a second agent of the same
/// recording root restores them (card ^8q3chn7; Router 9156ebc4).
///
/// On one recording root, one live session directory at a time holds a session id. A restart test
/// keeps the first agent of the process alive, so its directory still holds each live session, and
/// a restore through a second agent gets `SESSION_HELD_BY_ANOTHER_DIRECTORY`. The release suspends
/// each live session of the first agent and takes it off the live list, as the directory of a
/// process that ended. The old session objects stay alive, and the test closes them later; the
/// suspend comes first, so their close writes no outcome to the runs that the restored session now
/// owns.
enum RouterRelease {
  /// Releases each live session of `agent`.
  ///
  /// - Parameter agent: The first agent of the recording root.
  static func releaseLiveSessions(of agent: RoutedACPAgent) async {
    await agent.sessionDirectory.releaseLiveSessions()
  }
}
