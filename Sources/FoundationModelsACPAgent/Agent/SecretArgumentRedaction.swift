import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsRules
import GraphQL

/// The one redaction of the agent for a secret value in the arguments of a call (the
/// user's D100 (d), card ^ydpf5mm).
///
/// The `headerSecrets` and `envSecrets` inputs of the MCP servers take a secret value from
/// a person only. Multitool refuses one from a model with `SECRET_VALUE_REFUSED`. The rule
/// gate of the agent gets the raw call before that door: the tool hook of a model call
/// (``RuleGateHook``), the inner call check of a snippet
/// (``RuleGateWork/innerCallCheck(gate:lookup:)``) and the field check of a GraphQL call
/// (``FieldCheck``). Each of them reads the call through this redaction, so no secret value
/// goes to the judge of the rules, to the reason of a denial (which the hooks log and the
/// model reads) or to the audit.
///
/// The list of the secret paths and the redaction are Multitool's (`SecretArgumentPaths`):
/// the agent keeps no copy. The transcript is the model's own text and keeps the value.
///
/// When the redaction cannot read a text, it replaces the whole arguments with the mark.
/// No deny rule can check such a call, so the rule gate fails closed: each of the three
/// ways in refuses the call when the session has a deny rule
/// (``refusal(ofCallWith:hasDenyRule:)``, card ^s8gz3tc).
enum SecretArgumentRedaction {
  /// The arguments of a call with the mark of Multitool (`SecretArgumentPaths.mark`) in the
  /// place of each secret value. Arguments with no secret value stay as they are. A text that
  /// names a field of a secret value and that the redaction cannot read becomes the mark
  /// (Multitool fails closed).
  ///
  /// - Parameter argumentsJSON: The arguments of the call, as JSON text.
  /// - Returns: The redacted arguments.
  static func redacted(_ argumentsJSON: String) -> String {
    guard case .string(let redacted) = SecretArgumentPaths.redact(Map.string(argumentsJSON)) else {
      return SecretArgumentPaths.mark
    }
    return redacted
  }

  /// The refusal of a call that no deny rule can check: the redaction replaced its whole
  /// arguments with the mark, and the session has a deny rule. With no deny rule, the call
  /// runs. The refusal holds no part of the arguments.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments of the call, as JSON text, redacted or not.
  ///   - hasDenyRule: Whether the session has a deny rule
  ///     (`RuleGate.hasDenyRule`). The call reads it only for arguments that became the mark.
  /// - Returns: The refusal, or `nil` when the rule gate can check the call.
  static func refusal(
    ofCallWith argumentsJSON: String, hasDenyRule: @autoclosure () -> Bool
  ) -> UnreadableSecretCallError? {
    guard redacted(argumentsJSON) == SecretArgumentPaths.mark, hasDenyRule() else {
      return nil
    }
    return UnreadableSecretCallError()
  }

  /// A field check that gives another check each field of a GraphQL call with its arguments
  /// redacted (``SecretArgumentRedaction/redacted(_:)``), and refuses a field that no deny
  /// rule can check (``SecretArgumentRedaction/refusal(ofCallWith:hasDenyRule:)``). The
  /// agent puts it around `RuleGateFieldCheck` in the Multitool registry of a session, in
  /// the `settings` tool and in the tunnel.
  struct FieldCheck: GraphQLFieldCheck {
    /// The check that gets the redacted fields.
    let inner: any GraphQLFieldCheck

    /// Whether the session of the check has a deny rule now.
    let hasDenyRule: @Sendable () -> Bool

    /// Makes the check around `inner`.
    ///
    /// - Parameters:
    ///   - inner: The check that gets the redacted fields.
    ///   - hasDenyRule: Whether the session of the check has a deny rule now.
    init(wrapping inner: any GraphQLFieldCheck, hasDenyRule: @escaping @Sendable () -> Bool) {
      self.inner = inner
      self.hasDenyRule = hasDenyRule
    }

    /// Makes the check around the rule gate of a session.
    ///
    /// - Parameter gate: The rule gate.
    init(gate: RuleGate) {
      self.init(wrapping: RuleGateFieldCheck(gate: gate), hasDenyRule: { gate.hasDenyRule })
    }

    /// Checks one field with an operation, with its arguments redacted.
    ///
    /// - Parameter work: The field, its operation and its arguments.
    /// - Returns: The refusal of a field that no rule can check, else the denial of the
    ///   inner check, or `nil` when the field can run.
    func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
      if let denial = unreadableDenial(of: work.argumentsJSON) {
        return denial
      }
      return await inner.check(
        GraphQLFieldWork(
          endpoint: work.endpoint, field: work.field, operation: work.operation,
          argumentsJSON: SecretArgumentRedaction.redacted(work.argumentsJSON), viewer: work.viewer,
          groupPath: work.groupPath, otherOperations: Array(work.operations.dropFirst())))
    }

    /// Checks one mutation field with no operation, with its arguments redacted.
    ///
    /// - Parameter work: The field and its arguments.
    /// - Returns: The refusal of a field that no rule can check, else the denial of the
    ///   inner check, or `nil` when the field can run.
    func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
      if let denial = unreadableDenial(of: work.argumentsJSON) {
        return denial
      }
      return await inner.checkUnresolved(
        GraphQLUnresolvedFieldWork(
          endpoint: work.endpoint, field: work.field,
          argumentsJSON: SecretArgumentRedaction.redacted(work.argumentsJSON), viewer: work.viewer,
          groupPath: work.groupPath))
    }

    /// The GraphQL denial of a field whose arguments no deny rule can check.
    ///
    /// - Parameter argumentsJSON: The arguments of the field.
    /// - Returns: The denial, or `nil` when the rules can check the field.
    private func unreadableDenial(of argumentsJSON: String) -> GraphQLFieldDenial? {
      SecretArgumentRedaction.refusal(ofCallWith: argumentsJSON, hasDenyRule: hasDenyRule())?
        .fieldDenial
    }
  }
}

/// The error of a call that no deny rule can check, because it names a field of a secret
/// value in a text that the redaction cannot read (card ^s8gz3tc).
struct UnreadableSecretCallError: CodedError, Equatable {
  /// The code of the error.
  static let errorCode = "SECRET_FIELD_UNREADABLE"

  /// The code of the error.
  var code: String { Self.errorCode }

  /// The text for a person.
  var message: String { "Your rules can\u{2019}t check this request, so it didn\u{2019}t run." }

  /// The text for a model: why the call did not run, and how to correct it.
  var correction: String? { correctionText }

  /// The text of ``correction``. The names of the fields are the list of Multitool.
  private var correctionText: String {
    let fields = SecretArgumentPaths.inputFieldNames.sorted().joined(separator: " or ")
    return "The call names a secret field (\(fields)) in a form that cannot be read, so the "
      + "deny rules cannot check it. Remove that name from the call, or pass secrets by reference."
  }

  /// The message and the correction in one text, for a door with one text.
  var fullText: String { "\(message) \(correctionText)" }

  /// The error as the denial of a GraphQL field.
  var fieldDenial: GraphQLFieldDenial {
    GraphQLFieldDenial(
      code: code, message: message, extensionFields: ["correction": .string(correctionText)])
  }
}

extension RuleGate {
  /// Whether the session of the gate has a deny rule: an active rule of the user, agent or
  /// project layer, or a layer with a rule that cannot be read, which can hold a deny rule
  /// (fail closed). The locked built-in rules do not count: each session has them.
  var hasDenyRule: Bool {
    !book.isComplete || book.activeRules().contains { $0.id.layer != .builtIn }
  }
}
