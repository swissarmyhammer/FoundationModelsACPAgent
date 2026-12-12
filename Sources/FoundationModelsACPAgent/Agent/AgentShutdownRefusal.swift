import FoundationModelsACP

extension RequestError {
  /// The `data.code` of ``agentShutDown(operation:)``, for a client that tells the errors apart by
  /// code.
  static let agentShutDownCode = "AGENT_SHUT_DOWN"

  /// The error of a request that makes a session after the agent began its shutdown (card
  /// ^m1wzv1c): a coded internal error (``codedInternalError(_:message:data:)``) with
  /// ``agentShutDownCode``. The request is valid, but this agent ends. A host that wants a
  /// session makes a new agent.
  ///
  /// - Parameter operation: The wire method of the request, or the name of the step of the agent
  ///   that was refused, for `data.operation`.
  /// - Returns: The coded internal error.
  static func agentShutDown(operation: String) -> RequestError {
    let message = "The agent is shutting down. It makes no new session."
    return codedInternalError(
      agentShutDownCode, message: message,
      data: [messageMember: .string(message), "operation": .string(operation)])
  }
}

extension RoutedACPAgent {
  /// The `data.operation` of the refusal of a registration of a session
  /// (``registerSession(_:sessionId:parent:build:events:)``). A registration has no wire method.
  static let registrationOperation = "registerSession"

  /// Marks the start of the shutdown of the agent. It has no suspension, so no registration of a
  /// session that checks ``isShuttingDown`` after it can slip in before the first step of the
  /// shutdown (``requireRunning(for:)``).
  func beginShutdown() {
    isShuttingDown = true
  }

  /// Refuses a step that makes a session when the shutdown began.
  ///
  /// - Parameter operation: The wire method of the request, or the name of the step.
  /// - Throws: ``RequestError/agentShutDown(operation:)`` when ``isShuttingDown`` is `true`.
  func requireRunning(for operation: String) throws {
    guard !isShuttingDown else {
      throw RequestError.agentShutDown(operation: operation)
    }
  }
}
