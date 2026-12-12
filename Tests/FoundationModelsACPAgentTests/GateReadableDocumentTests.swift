import Foundation
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A rule check cannot be turned off with a document that the gate cannot read, and the rules
/// read each argument as the engine gives it to the resolver. No model loads.
///
/// These cases come from `GateReadableDocumentTests` of the app line. There the agent had its
/// own refusals before the gate. Here the composed endpoint `sah` and the gate of Extras do
/// the work, so each case asserts the property: a field that the deny check refuses does not
/// run, and a check that allows reads the value that the resolver gets.
@Suite struct GateReadableDocumentTests {
  /// Documents with a number out of range at each kind of position.
  private static let outOfRangeDocuments = [
    #"{ ledger { board(id: 2147483648) } }"#,
    #"{ ledger { board(id: -2147483649) } }"#,
    #"{ ledger { board(id: 99999999999999999999999) } }"#,
    #"mutation { ledger { column(name: "x", order: 2147483648) } }"#,
    #"mutation { ledger { task(title: "t", priority: 1e999) } }"#,
    #"mutation { ledger { task(title: "t", priority: -1e999) } }"#,
    #"mutation { ledger { task(title: "t", priority: {a: [99999999999999999999]}) } }"#,
    #"query($o: Int = 99999999999999999999) { ledger { board } }"#,
    #"{ ledger { board @include(if: 99999999999999999999) } }"#,
    #"query @skip(if: 1e999) { ledger { board } }"#,
    #"{ ledger { ... F } } fragment F on LedgerQuery { board(id: 99999999999999999999) }"#,
  ]

  /// Documents that run: the limits of `Int`, an id given as a number, decimal numbers, an
  /// object for a custom scalar, and the directives of the specification.
  private static let readableDocuments = [
    #"mutation { ledger { column(name: "x", order: 2147483647) } }"#,
    #"mutation { ledger { column(name: "x", order: -2147483648) } }"#,
    #"mutation { ledger { task(title: "t", priority: 1.5e300) } }"#,
    #"mutation { ledger { task(title: "t", priority: {a: [1, 2], b: "c"}) column(name: "x", order: 3) } }"#,
    #"mutation { ledger { task(title: "t", priority: []) trash(input: {id: "t1"}) } }"#,
    #"{ ledger { board @include(if: true) ... @skip(if: false) { b: board } } }"#,
  ]

  /// Documents with an argument that a directive does not declare, at each place of a
  /// directive.
  private static let unknownDirectiveArgumentDocuments = [
    "{ ... @include(if: true, x: {}) { ledger { board } } }",
    "{ ledger { board @include(if: true, x: 1) } }",
    "query @skip(if: false, x: 1) { ledger { board } }",
    "{ ledger { board @unknown(x: 1) } }",
  ]

  /// Documents with a wrong literal after a literal that stops the check of the library.
  private static let wrongLiteralDocuments = [
    #"mutation { ledger { task(title: "t", priority: []) column(name: "x", order: "first") } }"#,
    #"mutation { ledger { task(title: "t", priority: {}) trash(input: {id: "t1", force: true}) } }"#,
    #"mutation { ledger { task(title: "t", priority: []) trash(input: {}) } }"#,
    #"mutation { ledger { task(title: "t", priority: []) column(name: null) } }"#,
    #"mutation { ledger { task(title: "t", priority: []) column(name: [1]) } }"#,
  ]

  /// A document that the gate must not let past a deny check.
  @Test(
    arguments: outOfRangeDocuments + unknownDirectiveArgumentDocuments + wrongLiteralDocuments
      + [#"mutation { ledger { trash(input: {id: "t1", junk: 99999999999999999999999}) } }"#])
  func aDenyCheckHoldsForADocumentThatIsHardToRead(document: String) async throws {
    let outcome = try await LedgerGateRun.run(document, checks: [DenyEachField()])

    #expect(outcome.ran.isEmpty, "ran: \(outcome.ran), \(outcome.reply.text)")
    #expect(!outcome.reply.codes.isEmpty, "\(outcome.reply.text)")
  }

  /// A variable with a number out of range does not run a field past a deny check.
  @Test(arguments: [
    Map.double(.infinity), .double(-.infinity), .double(.nan), .double(1e20),
    .array([.dictionary(["a": .int(1 << 40)])]),
  ])
  func aDenyCheckHoldsForAVariableWithANumberOutOfRange(value: Map) async throws {
    let outcome = try await LedgerGateRun.run(
      "mutation($v: JSON) { ledger { task(title: \"t\", priority: $v) } }",
      variables: ["v": value], checks: [DenyEachField()])

    #expect(outcome.ran.isEmpty, "ran: \(outcome.ran), \(outcome.reply.text)")
  }

  /// A document that the gate can read runs.
  @Test(arguments: readableDocuments)
  func aDocumentThatTheGateCanReadRuns(document: String) async throws {
    let outcome = try await LedgerGateRun.run(document, checks: [])

    #expect(outcome.reply.codes.isEmpty, "\(outcome.reply.text)")
    #expect(!outcome.ran.isEmpty)
  }

  /// A call whose operation the gate cannot select does not run.
  @Test(arguments: [nil, "missing"])
  func aCallWithNoSelectedOperationDoesNotRun(operationName: String?) async throws {
    let outcome = try await LedgerGateRun.run(
      "query A { ledger { board } } query B { ledger { board } }", operationName: operationName,
      checks: [])

    #expect(outcome.ran.isEmpty, "ran: \(outcome.ran)")
    #expect(!outcome.reply.codes.isEmpty, "\(outcome.reply.text)")
  }

  /// A check reads the arguments as the engine uses them: the default of a variable with no
  /// value, and no value for a variable with no value and no default.
  @Test(arguments: [
    #"mutation($id: String! = "t1") { ledger { trash(input: {id: $id}) } }"#,
    #"mutation($o: Int) { ledger { column(name: "x", order: $o) } }"#,
    #"mutation($o: Int = 7) { ledger { column(name: "x", order: $o) } }"#,
  ])
  func aCheckReadsAVariableWithNoValueAsTheResolverDoes(document: String) async throws {
    let record = ArgumentRecord()

    let outcome = try await LedgerGateRun.run(document, checks: [record])

    #expect(outcome.reply.codes.isEmpty, "\(outcome.reply.text)")
    #expect(
      try record.arguments.map(LedgerGateRun.canonical)
        == outcome.received.map(LedgerGateRun.canonical),
      "\(record.arguments) \(outcome.received)")
  }
}
