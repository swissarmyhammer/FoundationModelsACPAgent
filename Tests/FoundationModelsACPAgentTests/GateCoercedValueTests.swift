import Foundation
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The rules read each value as the engine uses it, also where the engine changes a value
/// that the caller wrote: an integer for an `ID`, one value where a list goes, a variable
/// inside the literal of a custom scalar, and a number for a `Boolean`. No model loads.
///
/// These cases come from `GateCoercedValueTests` of the app line. There the agent refused such
/// a document, because the gate read the written value. Here the gate of Extras gives a check
/// the arguments that the engine gives the resolver (`GraphQLEffectiveArguments`), so each
/// case asserts the property: the field does not run, or the check reads the value that the
/// resolver gets.
@Suite struct GateCoercedValueTests {
  /// One call of a mutation of the `ledger` package.
  struct Call: Sendable, CustomTestStringConvertible {
    /// The name of the call.
    let testDescription: String

    /// The variable definitions, with their parentheses, or no text.
    var definitions = ""

    /// The root field of the package.
    let field: String

    /// The values of the variables.
    var variables: [String: Map] = [:]

    /// The document for the composed endpoint.
    var document: String {
      "mutation\(definitions) { \(LedgerTestGroup.name) { \(field) } }"
    }
  }

  /// Calls whose written value is not the value that the engine uses.
  static let coercedCalls: [Call] = [
    Call(testDescription: "an integer literal for an ID", field: #"column(name: "x", owner: 2024)"#),
    Call(
      testDescription: "an integer variable for an ID", definitions: "($o: ID)",
      field: #"column(name: "x", owner: $o)"#, variables: ["o": .int(2024)]),
    Call(
      testDescription: "an integer default for an ID", definitions: "($o: ID = 2024)",
      field: #"column(name: "x", owner: $o)"#),
    Call(testDescription: "a literal for a list", field: #"column(name: "x", tags: "urgent")"#),
    Call(
      testDescription: "a variable value for a list", definitions: "($t: [String])",
      field: #"column(name: "x", tags: $t)"#, variables: ["t": .string("urgent")]),
    Call(
      testDescription: "a default for a list", definitions: #"($t: [String] = "urgent")"#,
      field: #"column(name: "x", tags: $t)"#),
    Call(
      testDescription: "a variable in an object", definitions: "($p: Int)",
      field: #"task(title: "t", priority: {a: $p})"#, variables: ["p": .int(1)]),
    Call(
      testDescription: "a variable in a list", definitions: "($p: Int)",
      field: #"task(title: "t", priority: [[$p]])"#, variables: ["p": .int(1)]),
    Call(
      testDescription: "a number variable for a Boolean", definitions: "($h: Boolean)",
      field: #"column(name: "x", hidden: $h)"#, variables: ["h": .int(0)]),
  ]

  /// The correct forms of the same values, which run.
  static let correctCalls: [Call] = [
    Call(testDescription: "a text for an ID", field: #"column(name: "x", owner: "2024")"#),
    Call(
      testDescription: "a text variable for an ID", definitions: "($o: ID)",
      field: #"column(name: "x", owner: $o)"#, variables: ["o": .string("2024")]),
    Call(testDescription: "a list literal", field: #"column(name: "x", tags: ["urgent"])"#),
    Call(
      testDescription: "a list variable", definitions: "($t: [String!])",
      field: #"column(name: "x", tags: $t)"#, variables: ["t": .array([.string("urgent")])]),
    Call(
      testDescription: "a truth value", definitions: "($h: Boolean)",
      field: #"column(name: "x", hidden: $h)"#, variables: ["h": .bool(false)]),
    Call(testDescription: "null for a list", field: #"column(name: "x", tags: null)"#),
    Call(
      testDescription: "a whole value as a variable", definitions: "($p: JSON)",
      field: #"task(title: "t", priority: $p)"#, variables: ["p": .dictionary(["a": .int(1)])]),
    Call(
      testDescription: "a literal of a custom scalar",
      field: #"task(title: "t", priority: {a: [1, "2"]})"#),
  ]

  /// A check reads the value that the resolver gets, or the field does not run.
  @Test(arguments: coercedCalls)
  func theRulesReadTheValueThatRuns(call: Call) async throws {
    let record = ArgumentRecord()

    let outcome = try await LedgerGateRun.run(
      call.document, variables: call.variables, checks: [record])

    if outcome.ran.isEmpty {
      #expect(!outcome.reply.codes.isEmpty, "\(outcome.reply.text)")
    } else {
      #expect(
        try record.arguments.map(LedgerGateRun.canonical)
          == outcome.received.map(LedgerGateRun.canonical))
    }
  }

  /// Each correct call runs, and the check reads the value that the resolver gets.
  @Test(arguments: correctCalls)
  func aCorrectCallRuns(call: Call) async throws {
    let record = ArgumentRecord()

    let outcome = try await LedgerGateRun.run(
      call.document, variables: call.variables, checks: [record])

    #expect(outcome.reply.codes.isEmpty, "\(outcome.reply.text)")
    #expect(
      try record.arguments.map(LedgerGateRun.canonical)
        == outcome.received.map(LedgerGateRun.canonical))
  }
}
