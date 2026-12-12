import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

extension RoutedACPAgent {
  /// Whether the session store holds a closed root session with the id `sessionId`: the folder
  /// of the session is there, no Router session of it is live, and it is not in the Trash.
  ///
  /// A closed root session leaves no entry in the session table (card ^1xa46ze), so a request
  /// that names one reads the answer here, from the store on disk. The agent keeps no list of
  /// closed ids, because such a list would grow with each closed session.
  ///
  /// A session nested in another one is not a closed root session: its run ended with it, and
  /// the id gives ``RequestError/unknownSession(id:)`` as before. A store that cannot be read
  /// gives `false`, and the request gets the unknown-session error.
  ///
  /// - Parameter sessionId: The id of the session.
  /// - Returns: `true` when the store holds the session as a closed root session or fork.
  func isClosedInStore(_ sessionId: SessionId) async -> Bool {
    guard let id = ULID(ulidString: sessionId.rawValue),
      let summary = try? await sessionDirectory.summary(of: id)
    else {
      return false
    }
    return !summary.isLive && summary.state != .trashed && summary.kind != .subagent
  }

  /// The error of a request that names a session that the table does not hold: the closed-session
  /// error for a closed root session of the store (``isClosedInStore(_:)``), else the
  /// unknown-session error.
  ///
  /// - Parameter sessionId: The id of the session.
  /// - Returns: The error to throw.
  func refusalForMissingSession(_ sessionId: SessionId) async -> RequestError {
    await isClosedInStore(sessionId)
      ? RequestError.closedSession(id: sessionId) : RequestError.unknownSession(id: sessionId)
  }
}
