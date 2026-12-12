import FoundationModelsACP
import FoundationModelsExtras

extension RoutedACPAgent {
  /// The name of ``SessionDirectoryError/trashedSession(_:)`` in `data.code` of its wire error.
  static let trashedSessionCode = "TRASHED_SESSION"

  /// The name of ``SessionDirectoryError/liveSession(_:)`` in `data.code` of its wire error, as
  /// `SAH.Trash.EmptyTrashError` names it.
  static let liveSessionCode = "LIVE_SESSION"

  /// The text of a refused restore of a session in the Trash, or whose move to the Trash runs.
  static let trashedSessionText =
    "The session is in the Trash, or it moves to the Trash now. Put it back, then try again."

  /// The text of a refused change of a session that another request restores or changes now.
  static let liveSessionText =
    "Another request restores or changes the session now. Try again when it ends."

  /// The coded wire error of a refusal of the session directory that a client can act on
  /// (Router 21a93adc): `trashedSession` gives `TRASHED_SESSION` and `liveSession` gives
  /// `LIVE_SESSION`, each an invalid-params error with the text for the person as the message
  /// and the code and the session id in `data`. Each other error gives `nil`: the caller keeps
  /// its own answer.
  ///
  /// - Parameters:
  ///   - error: The error of the session directory or of the restore.
  ///   - sessionId: The session of the request.
  /// - Returns: The coded error, or `nil`.
  static func directoryRefusal(_ error: any Error, sessionId: SessionId) -> RequestError? {
    let (code, text): (String, String)
    switch error as? SessionDirectoryError {
    case .trashedSession:
      (code, text) = (trashedSessionCode, trashedSessionText)
    case .liveSession:
      (code, text) = (liveSessionCode, liveSessionText)
    default:
      return nil
    }
    return RequestError(
      code: .invalidParams, message: text,
      data: .object(["code": .string(code), "sessionId": .string(sessionId.rawValue)]))
  }
}
