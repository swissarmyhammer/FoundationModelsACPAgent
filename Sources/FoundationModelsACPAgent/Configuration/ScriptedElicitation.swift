import Foundation

/// The question of a ``ScriptedPassStep/elicit(message:)`` step.
///
/// The scripted model cannot reach the elicitation API of the session from
/// inside its backend: only a tool in a call gets the `ToolContext` of the
/// session. The step therefore plays one `runCode` call of the session. The
/// snippet of that call uses the `ask` noun of the registry
/// (`tools.ask.text`, or `tools.ask.form` for a question with its own
/// schema, card ^s5ars3s). The `ask` tool asks through
/// `ToolContext.elicit`, the path that each tool of the session uses to ask
/// the user. The plain question is a form with one required text field
/// named `answer`.
///
/// The `runCode` tool is a tool of the root session and of each child
/// session. So the question of a child session goes out under its own
/// session id, with no special case for a child.
///
/// An accepted answer is the output of the call. A question that gets no
/// answer makes the snippet return a refusal. A refusal is the marker
/// ``refusalMarker`` followed by the name of a ``Refusal``. The backend
/// reads it and ends the pass with the text of the refusal.
///
/// A call that fails, for example a call that the rule gate denies, is a
/// refusal too (``Refusal/failed``). The snippet throws an error whose
/// message begins with the marker and keeps the reason. Thus the call stays
/// a failed call, its output tells why, and the pass ends.
enum ScriptedElicitation {
  /// The text that begins the value of a snippet that got no answer.
  static let refusalMarker = "SCRIPTED-ELICIT-REFUSED:"

  /// The JavaScript expression that builds ``refusalMarker`` from two pieces. The source of a snippet
  /// never holds the marker whole: the pending envelope of a call echoes the source, and the backend
  /// must not read that echo as a refusal.
  private static var refusalMarkerExpression: String {
    let split = refusalMarker.index(refusalMarker.startIndex, offsetBy: refusalMarker.count / 2)
    return "(\"\(refusalMarker[..<split])\" + \"\(refusalMarker[split...])\")"
  }

  /// Why a question got no answer.
  enum Refusal: String, CaseIterable {
    /// The user declined the question.
    case decline

    /// The user cancelled the question, or the question ended.
    case cancel

    /// The session has no `ask` noun, because no user can answer.
    case unavailable

    /// The call that asks failed, so no question got to the user.
    case failed

    /// The text that ends the pass.
    var text: String {
      switch self {
      case .decline: ScriptedElicitation.declinedText
      case .cancel: ScriptedElicitation.cancelledText
      case .unavailable: ScriptedElicitation.unavailableText
      case .failed: ScriptedElicitation.failedText
      }
    }
  }

  /// The text that ends a pass whose question the user declined.
  static let declinedText = "The user declined the question."

  /// The text that ends a pass whose question the user cancelled.
  static let cancelledText = "The user cancelled the question."

  /// The text that ends a pass in a session where no user can answer.
  static let unavailableText = "The question cannot be asked: no user can answer in this session."

  /// The text that ends a pass whose call failed.
  static let failedText = "The question failed. The output of the call tells why."

  /// The arguments of the `runCode` call that asks `message`.
  ///
  /// One implementation serves each question step: the `elicit` step asks the
  /// plain question, and the `permission` step (``ScriptedPermission``)
  /// asks a form question with its own schema and its own accepted value.
  ///
  /// - Parameters:
  ///   - message: The message of the question.
  ///   - requestedSchema: The source of the schema of a form question, or
  ///     `nil` for the plain question.
  ///   - acceptedValue: The source of the expression that gives the output
  ///     of an accepted answer. The expression reads the `reply` variable.
  /// - Returns: The arguments, as JSON.
  /// - Throws: The encoding error.
  static func runCodeArguments(
    asking message: String, requestedSchema: String? = nil,
    acceptedValue: String = defaultAcceptedValue
  ) throws -> String {
    let source = try snippet(
      asking: message, requestedSchema: requestedSchema, acceptedValue: acceptedValue)
    let arguments = [NoOpToolCall.snippetProperty: source]
    return String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
  }

  /// The expression that gives the output of an accepted plain question.
  static let defaultAcceptedValue = "reply.content"

  /// The snippet that asks `message` and returns the answer. It returns a
  /// refusal when the user gives no answer, and when the registry has no
  /// `ask` noun (a headless session). It throws a refusal when the call
  /// that asks fails.
  ///
  /// - Parameters:
  ///   - message: The message of the question.
  ///   - requestedSchema: The source of the schema of a form question, or
  ///     `nil` for the plain question.
  ///   - acceptedValue: The source of the output of an accepted answer.
  /// - Returns: The source of the snippet.
  /// - Throws: The encoding error of the message.
  private static func snippet(
    asking message: String, requestedSchema: String?, acceptedValue: String
  ) throws -> String {
    let literal = String(decoding: try JSONEncoder().encode(message), as: UTF8.self)
    let call =
      requestedSchema.map { "tools.ask.form({ message: \(literal), requestedSchema: \($0) })" }
      ?? "tools.ask.text({ message: \(literal) })"
    return """
      if (typeof tools.ask?.text !== "function") { return \(refusalMarkerExpression) + "\(Refusal.unavailable.rawValue)"; }
      let reply;
      try {
        reply = await \(call);
      } catch (error) {
        throw new Error(\(refusalMarkerExpression) + "\(Refusal.failed.rawValue) " + error.message);
      }
      return reply.action === "accept" ? \(acceptedValue) : \(refusalMarkerExpression) + reply.action;
      """
  }

  /// Whether the output of the `runCode` call of a question is the pending envelope: the question is
  /// open, the call answered at once, and the answer comes later as mail.
  ///
  /// - Parameter output: The output of the call.
  /// - Returns: `true` for a pending envelope.
  static func isPending(output: String) -> Bool {
    output.contains("\"pending\":true") && output.contains("completionToken")
  }

  /// The action of the answer mail in a prompt: Router renders an answer to a question as
  /// `[answer to elicitation <id>] <action>: ...`.
  ///
  /// - Parameter prompt: The prompt of a pass.
  /// - Returns: The action (`accept`, `decline` or `cancel`), or `nil` when the prompt holds no
  ///   answer mail.
  static func answerAction(inPrompt prompt: String) -> String? {
    guard let head = prompt.range(of: "[answer to elicitation ") else { return nil }
    guard let close = prompt[head.upperBound...].range(of: "] ") else { return nil }
    let rest = prompt[close.upperBound...]
    guard let colon = rest.firstIndex(of: ":") else { return nil }
    return String(rest[..<colon])
  }

  /// Reads the output of the `runCode` call of a question.
  ///
  /// - Parameter output: The output of the call.
  /// - Returns: The refusal that the output holds, or `nil` for an answer.
  ///   An output that carries the marker is always a refusal. A name that is
  ///   no ``Refusal`` is read as ``Refusal/cancel``: the user gave no
  ///   answer, and the pass must not go on with the marker as the answer.
  static func refusal(inOutput output: String) -> Refusal? {
    guard let marker = output.range(of: refusalMarker) else { return nil }
    let name = output[marker.upperBound...]
    return Refusal.allCases.first { name.hasPrefix($0.rawValue) } ?? .cancel
  }
}
