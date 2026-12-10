import FoundationModelsACP

extension RequestError {
  /// The `data` member that names a coded error of the agent.
  static let codeMember = "code"

  /// One coded internal error of the agent (`-32603`, JSON-RPC): the text
  /// for the person as the message, the name of the error in `data.code`,
  /// and the other facts in `data`. The delete plan of Empty Trash
  /// (`UNREADABLE_SESSION` and its siblings) and the agent file of a session
  /// (`AGENT_FILE_UNREADABLE`) give their errors through it, so a client
  /// reads each one in the same way.
  ///
  /// - Parameters:
  ///   - code: The name of the error, for `data.code`.
  ///   - message: The text of the error for the person.
  ///   - data: The other members of `data`. A member named `code` is
  ///     replaced by `code`.
  /// - Returns: The error.
  static func codedInternalError(
    _ code: String, message: String, data: [String: FoundationModelsACP.JSONValue]
  ) -> RequestError {
    RequestError(
      code: .internalError, message: message,
      data: .object(data.merging([codeMember: .string(code)]) { _, name in name }))
  }
}
