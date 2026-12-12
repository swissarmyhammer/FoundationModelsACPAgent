import FoundationModelsACP
import FoundationModelsExtras

/// The error of the GraphQL tunnel itself (ACPA-13): a call that names a
/// session that it cannot reach. The tunnel answers it as a GraphQL result
/// with the error in `errors` and its code in `extensions.code` (EXTRAS-9
/// rule 8), so the client reads it as each other GraphQL error.
///
/// A session that the call cannot see, or that the agent does not have,
/// gives the toolkit `NOT_FOUND` (``GraphQLToolkitError/notFound(kind:id:)``):
/// one answer for both, so the response does not tell that the session exists
/// (EXTRAS-9 rule 4).
///
/// Each other refusal of a call comes from the composer of `sah`, for example
/// `SESSION_REQUIRED` for a field of a session-folder group in a call with no
/// session.
enum GraphQLTunnelError {
  /// The `NOT_FOUND` of a session that a call names and cannot reach: the
  /// agent does not have it, it is closed, or the viewer cannot see its
  /// folder.
  ///
  /// - Parameter sessionId: The session that the call named.
  /// - Returns: The toolkit error.
  static func sessionNotFound(_ sessionId: SessionId) -> GraphQLToolkitError {
    .notFound(kind: sessionKind, id: sessionId.rawValue)
  }

  /// The kind that a `NOT_FOUND` of a session names.
  private static let sessionKind = "session"
}
