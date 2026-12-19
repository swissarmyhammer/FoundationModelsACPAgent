import FoundationModelsAgents
import ULID

extension AgentRunCaller {
  /// The session whose `agents` call started the run, and the completion token of that call: the
  /// caller session of ``AgentRunCaller/session(_:completionToken:)`` and the session of the
  /// calling run of ``AgentRunCaller/run(_:completionToken:)``. A run of the host has no call,
  /// so a reader that matches runs to calls passes over it.
  var sessionCall: (session: ULID, completionToken: String)? {
    switch self {
    case .host: nil
    case .session(let session, let completionToken), .run(let session, let completionToken):
      (session, completionToken)
    }
  }
}
