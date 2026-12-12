import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Synchronization

@testable import FoundationModelsACPAgent

/// One run of a document on the composed endpoint `sah` over the `ledger` package, with the
/// field checks of a gate: the run that the tunnel, the model tool `graphql` and
/// `tools.graphql` make after the checks of the document of the host.
enum LedgerGateRun {
  /// What one run gave.
  struct Outcome {
    /// The response.
    let reply: GraphQLReply

    /// The root fields whose resolvers ran.
    let ran: [String]

    /// The arguments that each resolver got, in the order of the runs.
    let received: [String]
  }

  /// Runs a document whose root selection is `ledger { ... }`.
  ///
  /// - Parameters:
  ///   - document: The document.
  ///   - variables: The values of its variables.
  ///   - operationName: The operation to run, or `nil`.
  ///   - checks: The field checks of the gate.
  /// - Returns: The outcome.
  /// - Throws: A composition error, or a fault that is not a GraphQL error.
  static func run(
    _ document: String, variables: [String: Map] = [:], operationName: String? = nil,
    checks: [any GraphQLFieldCheck]
  ) async throws -> Outcome {
    let probe = LedgerProbe()
    let endpoint = try LedgerTestGroup.composedEndpoint(probe: probe, checks: checks)
    let text = try await ModelRun.run {
      try await endpoint.execute(
        query: document, variables: variables, operationName: operationName, viewer: nil)
    }
    return Outcome(
      reply: try GraphQLReply(text), ran: probe.ranFields, received: probe.receivedArguments)
  }

  /// The one argument that a gate of Extras opens: a check gets the members of `input` as
  /// the arguments of the field.
  private static let inputArgument = "input"

  /// The arguments of a JSON text, in one form for a check and a resolver: each member `null`
  /// of an object removed, the members of a sole `input` object in its place, and the keys
  /// sorted. An argument that is `null` and an argument that is not there are one value for a
  /// resolver.
  ///
  /// - Parameter json: The JSON text.
  /// - Returns: The canonical text.
  /// - Throws: The error of the JSON coder.
  static func canonical(_ json: String) throws -> String {
    func stripped(_ value: Any) -> Any {
      if let object = value as? [String: Any] {
        return object.filter { !($0.value is NSNull) }.mapValues(stripped)
      }
      if let list = value as? [Any] {
        return list.map(stripped)
      }
      return value
    }
    var value = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)
    if let object = value as? [String: Any], object.count == 1,
      let input = object[inputArgument] as? [String: Any]
    {
      value = input
    }
    let data = try JSONSerialization.data(
      withJSONObject: stripped(value),
      options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
  }
}

/// A field check that records the arguments of each field, and allows it.
final class ArgumentRecord: GraphQLFieldCheck {
  /// The arguments, behind a lock.
  private let records = Mutex<[String]>([])

  /// The arguments of each field.
  var arguments: [String] {
    records.withLock { $0 }
  }

  /// Records the arguments.
  func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    records.withLock { $0.append(work.fieldArgumentsJSON) }
    return nil
  }
}

/// A field check that denies each field.
struct DenyEachField: GraphQLFieldCheck {
  /// The code of its denial.
  static let code = "DENIED_BY_TEST"

  /// Denies the field.
  func check(_: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    GraphQLFieldDenial(code: Self.code, message: "The test denies each field.")
  }

  /// Denies the field.
  func checkUnresolved(_: GraphQLUnresolvedFieldWork) async -> GraphQLFieldDenial? {
    GraphQLFieldDenial(code: Self.code, message: "The test denies each field.")
  }
}

/// A field check that denies each field whose arguments hold a text.
struct DenyArguments: GraphQLFieldCheck {
  /// The code of its denial.
  static let code = "DENIED_ARGUMENTS"

  /// The text that the arguments must not hold.
  let text: String

  /// Makes the check.
  ///
  /// - Parameter text: The text that the arguments must not hold.
  init(holding text: String) {
    self.text = text
  }

  /// Denies the field when its arguments hold the text.
  func check(_ work: GraphQLFieldWork) async -> GraphQLFieldDenial? {
    guard work.fieldArgumentsJSON.contains(text) else {
      return nil
    }
    return GraphQLFieldDenial(code: Self.code, message: "The test denies these arguments.")
  }
}
