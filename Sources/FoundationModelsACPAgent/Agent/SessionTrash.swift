import Foundation
import FoundationModelsACP
import FoundationModelsExtras
import FoundationModelsRouter

// The session Trash on the wire (card ^q293d42, FoundationModelsACP 6c676b1):
// `_sah/session/trash`, `_sah/session/putBack` and `_sah/session/emptyTrash`.
// The session directory of Router keeps the Trash. Empty Trash is the one
// delete, and the deletion hook of the agent (``AgentSessionDeletionHost``)
// deletes the files that the agent keeps for a deleted session.

extension RoutedACPAgent {
  /// Registers the three methods of the session Trash for one connection.
  /// Each handler names `caller` on its call, as the handlers of the
  /// GraphQL tunnel do.
  ///
  /// - Parameters:
  ///   - handlers: The extension handlers of the connection.
  ///   - caller: The connection that the handlers serve.
  nonisolated func registerTrashHandlers(in handlers: inout ExtensionHandlers, for caller: ConnectionId) {
    handlers.registerTrash(
      trash: { request in try await self.trashSession(request, from: caller) },
      putBack: { request in try await self.putBackSession(request, from: caller) },
      emptyTrash: { request in try await self.emptyTrash(request, from: caller) })
  }

  /// Serves `_sah/session/trash`: moves one session to the Trash
  /// (``moveToTrash(_:id:by:)``). A session in the Trash already stays
  /// there, with no error.
  ///
  /// - Parameters:
  ///   - request: The trash request.
  ///   - caller: The connection of the request.
  /// - Returns: The empty response.
  /// - Throws: The order rule's invalid-request error, the refusal of a
  ///   method that the session does not permit, resource-not-found
  ///   (`-32002`) for an id that no session has, or another error of the
  ///   session directory.
  func trashSession(
    _ request: SAH.Trash.TrashRequest, from caller: ConnectionId
  ) async throws -> SAH.Trash.TrashResponse {
    try requireInitialized(before: SAH.Trash.Method.trash, from: caller)
    try requirePermitted(SAH.Trash.Method.trash, on: request.sessionId)
    let id = try Self.trashSessionID(request.sessionId)
    do {
      try await moveToTrash(request.sessionId, id: id, by: caller)
    } catch SessionDirectoryError.unknownSession {
      throw RequestError.sessionNotFound(request.sessionId)
    }
    return SAH.Trash.TrashResponse()
  }

  /// Serves `_sah/session/putBack`: moves one session from the Trash back
  /// to the recorded sessions. A session that is not in the Trash gives no
  /// error.
  ///
  /// - Parameters:
  ///   - request: The put back request.
  ///   - caller: The connection of the request.
  /// - Returns: The empty response.
  /// - Throws: The order rule's invalid-request error, the refusal of a
  ///   method that the session does not permit, resource-not-found
  ///   (`-32002`) for an id that no session has, or another error of the
  ///   session directory.
  func putBackSession(
    _ request: SAH.Trash.PutBackRequest, from caller: ConnectionId
  ) async throws -> SAH.Trash.PutBackResponse {
    try requireInitialized(before: SAH.Trash.Method.putBack, from: caller)
    try requirePermitted(SAH.Trash.Method.putBack, on: request.sessionId)
    let id = try Self.trashSessionID(request.sessionId)
    do {
      try await sessionDirectory.putBack(id, by: .user(clientID: caller.rawValue))
    } catch SessionDirectoryError.unknownSession {
      throw RequestError.sessionNotFound(request.sessionId)
    }
    return SAH.Trash.PutBackResponse()
  }

  /// Serves `_sah/session/emptyTrash`: deletes for good each named session
  /// in the Trash, or each session in the Trash when the request names no
  /// id. An empty list deletes nothing. The session directory checks each
  /// id before it deletes anything, and it deletes the sub-agent sessions
  /// of a deleted session with it.
  ///
  /// The call reads the snapshot key of each session in the Trash before
  /// the delete (``trashedSnapshotKeys()``), for the deletion hook.
  ///
  /// - Parameters:
  ///   - request: The empty request.
  ///   - caller: The connection of the request.
  /// - Returns: The empty response.
  /// - Throws: The order rule's invalid-request error; resource-not-found
  ///   (`-32002`) for an id that no session has; `NOT_TRASHED` (`-32090`)
  ///   for a session that is not in the Trash; `LIVE_SESSION` (`-32091`)
  ///   for a live session; or another error of the session directory.
  func emptyTrash(
    _ request: SAH.Trash.EmptyTrashRequest, from caller: ConnectionId
  ) async throws -> SAH.Trash.EmptyTrashResponse {
    try requireInitialized(before: SAH.Trash.Method.emptyTrash, from: caller)
    let ids = try request.sessionIds.map { sessionIds in
      try sessionIds.map { sessionId in
        try requirePermitted(SAH.Trash.Method.emptyTrash, on: sessionId)
        return try Self.trashSessionID(sessionId)
      }
    }
    let keys = await trashedSnapshotKeys()
    emptyTrashSnapshotKeys.merge(keys) { current, _ in current }
    defer {
      for id in keys.keys {
        emptyTrashSnapshotKeys[id] = nil
      }
    }
    do {
      _ = try await sessionDirectory.emptyTrash(ids, by: .user(clientID: caller.rawValue))
    } catch let error as SessionDirectoryError {
      throw Self.emptyTrashError(error)
    }
    return SAH.Trash.EmptyTrashResponse()
  }

  /// The ULID of a session id of a Trash request.
  ///
  /// - Parameter sessionId: The session id of the request.
  /// - Returns: The ULID.
  /// - Throws: resource-not-found (`-32002`) for an id that is not a ULID:
  ///   no session of this agent has it.
  private static func trashSessionID(_ sessionId: SessionId) throws -> ULID {
    guard let id = ULID(ulidString: sessionId.rawValue) else {
      throw RequestError.sessionNotFound(sessionId)
    }
    return id
  }

  /// The wire error of an error of the session directory at Empty Trash:
  /// `notInTrash` is `NOT_TRASHED`, `liveSession` is `LIVE_SESSION`, and
  /// `unknownSession` is resource-not-found. Each other error goes out as
  /// it is.
  ///
  /// - Parameter error: The error of the session directory.
  /// - Returns: The error to throw.
  private static func emptyTrashError(_ error: SessionDirectoryError) -> any Error {
    switch error {
    case .notInTrash(let id):
      SAH.Trash.EmptyTrashError.notTrashed(sessionIds: [SessionId(rawValue: id.ulidString)])
    case .liveSession(let id):
      SAH.Trash.EmptyTrashError.liveSession(sessionIds: [SessionId(rawValue: id.ulidString)])
    case .unknownSession(let id):
      RequestError.sessionNotFound(SessionId(rawValue: id.ulidString))
    case .unknownMessage, .unknownAgent, .notADirectory, .chainTooDeep, .messageTooLong,
      .invalidTag, .noLauncher, .trashedSession, .forkCutOutOfRange, .forkUnsupported,
      .importUnsupported:
      error
    }
  }
}

extension RequestError {
  /// The resource-not-found error (`-32002`) of a session that does not
  /// exist, with `SessionNotFoundErrorData` in `data`: the answer of a Trash
  /// method for an unknown id (`SAH.Trash`).
  ///
  /// - Parameter sessionId: The id of the request.
  /// - Returns: The typed error.
  static func sessionNotFound(_ sessionId: SessionId) -> RequestError {
    RequestError(
      code: .resourceNotFound,
      message: RequestError.resourceNotFound(uri: sessionId.rawValue).message,
      data: .object(["sessionId": .string(sessionId.rawValue)]))
  }
}

/// The deletion hook of the agent for the session directory
/// (`SessionDeletionHost` of Router): after Empty Trash removed the
/// recordings, the agent deletes its own files of each deleted session
/// (``RoutedACPAgent/deleteHostFiles(of:)``).
final class AgentSessionDeletionHost: SessionDeletionHost, @unchecked Sendable {
  /// The agent whose files the hook deletes. Weak, to break the cycle
  /// agent → directory → hook → agent. It is set one time, in the
  /// initializer, and never changes.
  private weak var agent: RoutedACPAgent?

  /// Makes the hook of `agent`.
  ///
  /// - Parameter agent: The agent.
  init(agent: RoutedACPAgent) {
    self.agent = agent
  }

  /// Deletes the files of the agent for each session of `ids`.
  ///
  /// - Parameter ids: The ids of the deleted sessions, oldest first.
  func deleteHostFiles(of ids: [ULID]) async {
    await agent?.deleteHostFiles(of: ids)
  }
}
