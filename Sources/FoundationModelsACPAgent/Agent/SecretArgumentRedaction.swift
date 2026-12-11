import Foundation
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
/// (``RuleGateWork/innerCallCheck(gate:lookup:runShell:)``) and the field check of a GraphQL
/// call (``FieldCheck``). The hook and the field check read the call through this redaction.
/// Multitool redacts the arguments of an inner call before the check, and keeps each text of
/// a built-in verb, so the inner call check does not redact them again. So no secret value
/// goes to the judge of the rules, to the reason of a denial (which the hooks log and the
/// model reads) or to the audit.
///
/// The list of the secret paths and the redaction are Multitool's (`SecretArgumentPaths`):
/// the agent keeps no copy. The transcript is the model's own text and keeps the value.
///
/// When a mark of the redaction can hide a text that a rule needs (a whole text that it
/// cannot read, or a part of one), no deny rule can check the call, so the rule gate fails
/// closed: each of the three ways in always refuses the call (``refusal(ofCallWith:)``,
/// `InnerCall.hidesText`, card ^s8gz3tc). The built-in rules count as the rules of the user
/// do: else a hidden text would get past them. So a model's GraphQL document with a literal
/// secret value is refused here, before the door of Multitool.
///
/// The composer of `sah` redacts the arguments of a group that takes secret values before the
/// checks of the host, also for a call of a person, and `GraphQLFieldWork` does not say that a
/// mark hides a text. So for such a group, the field check also refuses a field with the mark
/// in a place that is not the place of a secret value (``marksText(outsideSecretPlaces:)``).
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

  /// The arguments of a tool event as Router gives them to the tool hooks: ``redacted(_:)``,
  /// or the whole mark when a new mark hides a text that a rule can need
  /// (`SecretRedaction.hidesText`), also a part of a text.
  ///
  /// A hook gets only this text, and it cannot see in a partial mark that the mark hides a
  /// text: the whole mark tells the rule gate to refuse the call. A second call with this
  /// text gives the same text.
  ///
  /// - Parameter argumentsJSON: The arguments of the call, as JSON text.
  /// - Returns: The arguments for the hooks.
  static func hookArguments(of argumentsJSON: String) -> String {
    let redaction = SecretArgumentPaths.redaction(of: .string(argumentsJSON))
    guard case .string(let redacted) = redaction.value else {
      return SecretArgumentPaths.mark
    }
    // A redaction that changes nothing hides nothing.
    guard redacted != argumentsJSON else {
      return argumentsJSON
    }
    return redaction.hidesText ? SecretArgumentPaths.mark : redacted
  }

  /// The refusal of a call that no deny rule can check: its arguments for the hooks are the
  /// whole mark (``hookArguments(of:)``). The refusal holds no part of the arguments.
  ///
  /// - Parameter argumentsJSON: The arguments of the call, as JSON text, before the
  ///   redaction or as the hooks get them.
  /// - Returns: The refusal, or `nil` when the rule gate can check the call.
  static func refusal(ofCallWith argumentsJSON: String) -> UnreadableSecretCallError? {
    hookArguments(of: argumentsJSON) == SecretArgumentPaths.mark
      ? UnreadableSecretCallError() : nil
  }

  /// `true` when the arguments of a field have the mark of Multitool in a place that is not
  /// the place of a secret value: a text outside each key with the name of a field of a secret
  /// value. The mark there hides a text that a rule can need.
  ///
  /// - Parameter argumentsJSON: The arguments of the field, as JSON text. A text that is not
  ///   JSON counts as one text.
  /// - Returns: `true` when the mark hides a text.
  static func marksText(outsideSecretPlaces argumentsJSON: String) -> Bool {
    let arguments =
      (try? JSONSerialization.jsonObject(
        with: Data(argumentsJSON.utf8), options: .fragmentsAllowed)) ?? argumentsJSON
    var unread: [Any] = [arguments]
    while let value = unread.popLast() {
      switch value {
      case let fields as [String: Any]:
        unread += fields.filter { !SecretArgumentPaths.inputFieldNames.contains($0.key) }.values
      case let items as [Any]:
        unread += items
      case let text as String where text.contains(SecretArgumentPaths.mark):
        return true
      default:
        continue
      }
    }
    return false
  }

  /// `true` when a group takes a secret value, so the composer of `sah` redacts the arguments
  /// of its fields before the checks of the host.
  ///
  /// - Parameter endpoint: The name of the endpoint of the group.
  /// - Returns: `true` for an endpoint of a secret path of Multitool.
  private static func takesSecretValue(_ endpoint: String) -> Bool {
    SecretArgumentPaths.paths.contains { $0.endpoint == endpoint }
  }

  /// A field check that gives another check each field of a GraphQL call with its arguments
  /// redacted (``SecretArgumentRedaction/redacted(_:)``), and refuses a field that no deny
  /// rule can check (``SecretArgumentRedaction/refusal(ofCallWith:)``). The
  /// agent puts it around ``RuleFileFieldCheck`` in the Multitool registry of a session, in
  /// the `settings` tool and in the tunnel.
  struct FieldCheck: GraphQLFieldCheck {
    /// The check that gets the redacted fields.
    let inner: any GraphQLFieldCheck

    /// Makes the check around `inner`.
    ///
    /// - Parameter inner: The check that gets the redacted fields.
    init(wrapping inner: any GraphQLFieldCheck) {
      self.inner = inner
    }

    /// Makes the check around the rule gate of a session.
    ///
    /// - Parameter gate: The rule gate.
    init(gate: RuleGate) {
      self.init(wrapping: RuleFileFieldCheck(gate: gate))
    }

    /// Checks one field with an operation, with its arguments redacted.
    ///
    /// A nested field has only its own arguments in `fieldArgumentsJSON`, and the arguments of
    /// its root field name the item. A rule reads both, so both are checked and redacted.
    ///
    /// - Parameter work: The field, its operation and its arguments.
    /// - Returns: The refusal of a field that no rule can check, else the denial of the
    ///   inner check, or `nil` when the field can run.
    func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
      for argumentsJSON in [work.fieldArgumentsJSON, work.rootArgumentsJSON] {
        if let denial = unreadableDenial(of: argumentsJSON, on: work.endpoint) {
          return denial
        }
      }
      return await inner.check(
        GraphQLFieldWork(
          endpoint: work.endpoint, field: work.field, operation: work.operation,
          fieldArgumentsJSON: SecretArgumentRedaction.redacted(work.fieldArgumentsJSON),
          rootArgumentsJSON: SecretArgumentRedaction.redacted(work.rootArgumentsJSON),
          viewer: work.viewer, groupPath: work.groupPath,
          otherOperations: Array(work.operations.dropFirst())))
    }

    /// Checks one mutation field with no operation, with its arguments redacted.
    ///
    /// - Parameter work: The field and its arguments.
    /// - Returns: The refusal of a field that no rule can check, else the denial of the
    ///   inner check, or `nil` when the field can run.
    func checkUnresolved(_ work: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
      if let denial = unreadableDenial(of: work.argumentsJSON, on: work.endpoint) {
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
    /// - Parameters:
    ///   - argumentsJSON: The arguments of the field.
    ///   - endpoint: The name of the endpoint of the field.
    /// - Returns: The denial, or `nil` when the rules can check the field.
    private func unreadableDenial(of argumentsJSON: String, on endpoint: String)
      -> GraphQLFieldDenial?
    {
      // A text with a key two times or a zero byte, and a text that is not
      // JSON, cannot be searched for a secret value (fail closed).
      if let refusal = ModelJSONText.refusal(of: argumentsJSON) {
        return refusal
      }
      guard
        (try? JSONSerialization.jsonObject(
          with: Data(argumentsJSON.utf8), options: .fragmentsAllowed)) != nil
      else {
        return UnreadableSecretCallError().fieldDenial
      }
      if let refusal = SecretArgumentRedaction.refusal(ofCallWith: argumentsJSON) {
        return refusal.fieldDenial
      }
      guard SecretArgumentRedaction.takesSecretValue(endpoint),
        SecretArgumentRedaction.marksText(outsideSecretPlaces: argumentsJSON)
      else {
        return nil
      }
      return UnreadableSecretCallError().fieldDenial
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
