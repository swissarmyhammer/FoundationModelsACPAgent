import FoundationModelsExtras
import FoundationModelsMultitool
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

  /// A field check that gives another check each field of a GraphQL call with its arguments
  /// redacted (``SecretArgumentRedaction/redacted(_:)``). The agent puts it around
  /// `RuleGateFieldCheck` in the Multitool registry of a session, in the `settings` tool and
  /// in the tunnel.
  struct FieldCheck: GraphQLFieldCheck {
    /// The check that gets the redacted fields.
    let inner: any GraphQLFieldCheck

    /// Makes the check around `inner`.
    ///
    /// - Parameter inner: The check that gets the redacted fields.
    init(wrapping inner: any GraphQLFieldCheck) {
      self.inner = inner
    }

    /// Checks one field with an operation, with its arguments redacted.
    ///
    /// - Parameter work: The field, its operation and its arguments.
    /// - Returns: The denial of the inner check, or `nil` when the field can run.
    func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
      await inner.check(
        GraphQLFieldWork(
          endpoint: work.endpoint, field: work.field, operation: work.operation,
          argumentsJSON: SecretArgumentRedaction.redacted(work.argumentsJSON), viewer: work.viewer,
          groupPath: work.groupPath, otherOperations: Array(work.operations.dropFirst())))
    }

    /// Checks one mutation field with no operation, with its arguments redacted.
    ///
    /// - Parameter work: The field and its arguments.
    /// - Returns: The denial of the inner check, or `nil` when the field can run.
    func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
      await inner.checkUnresolved(
        GraphQLUnresolvedFieldWork(
          endpoint: work.endpoint, field: work.field,
          argumentsJSON: SecretArgumentRedaction.redacted(work.argumentsJSON), viewer: work.viewer,
          groupPath: work.groupPath))
    }
  }
}
