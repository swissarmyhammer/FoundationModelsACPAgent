import FoundationModelsACP
import FoundationModelsExtras

/// The error of the GraphQL tunnel itself (ACPA-13): a call of a closed
/// connection, and a call that names a session that it cannot reach. The tunnel answers it as a GraphQL result
/// with the error in `errors` and its code in `extensions.code` (EXTRAS-9
/// rule 8), so the client reads it as each other GraphQL error.
///
/// A session that the agent does not have gives the toolkit `NOT_FOUND`
/// (``GraphQLToolkitError/notFound(kind:id:)``).
///
/// Each other refusal of a call comes from the composer of `sah`, for example
/// `SESSION_REQUIRED` for a field of a session-folder group in a call with no
/// session.
enum GraphQLTunnelError {
  /// The `NOT_FOUND` of a session that a call names and cannot reach: the
  /// agent does not have it, or it is closed.
  ///
  /// - Parameter sessionId: The session that the call named.
  /// - Returns: The toolkit error.
  static func sessionNotFound(_ sessionId: SessionId) -> GraphQLToolkitError {
    .notFound(kind: sessionKind, id: sessionId.rawValue)
  }

  /// The `NOT_FOUND` of the connection of a call that is closed: the table
  /// has no row of it, so the call has no viewer.
  ///
  /// - Parameter connection: The connection of the call.
  /// - Returns: The toolkit error.
  static func connectionNotFound(_ connection: ConnectionId) -> GraphQLToolkitError {
    .notFound(kind: connectionKind, id: connection.rawValue)
  }

  /// The kind that a `NOT_FOUND` of a session names.
  private static let sessionKind = "session"

  /// The kind that a `NOT_FOUND` of a connection names.
  private static let connectionKind = "connection"
}
