import Foundation
import FoundationModelsExtras
import GraphQL
import Synchronization
import Testing

@testable import FoundationModelsACPAgent

/// The refusals of a call that the rule gate cannot read
/// (``GateReadableDocument``), and the calls that still pass.
@Suite struct GateReadableDocumentTests {
  /// The endpoint of the `ledger` package.
  private static let ledger = LedgerEndpoint(probe: LedgerProbe())

  /// Documents with a number out of range at each kind of position.
  private static let outOfRangeDocuments = [
    #"{ board(id: 2147483648) }"#,
    #"{ board(id: -2147483649) }"#,
    #"{ board(id: 99999999999999999999999) }"#,
    #"mutation { task(title: "t", priority: 1e999) }"#,
    #"mutation { task(title: "t", priority: -1e999) }"#,
    #"mutation { task(title: "t", priority: {a: [99999999999999999999]}) }"#,
    #"query($o: Int = 99999999999999999999) { board }"#,
    #"{ board @include(if: 99999999999999999999) }"#,
    #"query @skip(if: 1e999) { board }"#,
    #"{ ... F } fragment F on Query { board(id: 99999999999999999999) }"#,
  ]

  /// Documents that still run: the limits of `Int`, an id given as a number,
  /// decimal numbers, an object for a custom scalar, and the directives of
  /// the specification.
  private static let readableDocuments = [
    #"{ board(id: 2147483647) }"#,
    #"{ board(id: -2147483648) }"#,
    #"mutation { task(title: "t", priority: 1.5e300) }"#,
    #"mutation { task(title: "t", priority: {a: [1, 2], b: "c"}) column(name: "x", order: 3) }"#,
    #"mutation { task(title: "t", priority: []) trash(input: {id: "t1"}) }"#,
    #"{ board @include(if: true) ... @skip(if: false) { b: board } }"#,
  ]

  /// A number out of range is refused.
  @Test(arguments: outOfRangeDocuments)
  func aNumberOutOfRangeIsRefused(document: String) {
    #expect(
      OverlappingFields.refusal(of: document, on: Self.ledger)?.code
        == GateReadableDocument.numberCode)
  }

  /// A variable with a number out of range is refused.
  @Test(arguments: [
    Map.double(.infinity), .double(-.infinity), .double(.nan), .double(1e20),
    .array([.dictionary(["a": .int(1 << 40)])]),
  ])
  func aVariableWithANumberOutOfRangeIsRefused(value: Map) {
    #expect(
      OverlappingFields.refusal(of: "{ board }", variables: ["v": value])?.code
        == GateReadableDocument.numberCode)
  }

  /// A document that the gate can read is not refused.
  @Test(arguments: readableDocuments)
  func aDocumentThatTheGateCanReadIsNotRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document, on: Self.ledger) == nil)
  }

  /// A variable with a whole number of 32 bits, or with a decimal number
  /// that is not whole, is not refused.
  @Test(arguments: [
    Map.int(Int(Int32.max)), .int(Int(Int32.min)), .double(0.5), .double(3_000_000_000.5),
  ])
  func aVariableInRangeIsNotRefused(value: Map) {
    #expect(OverlappingFields.refusal(of: "{ board }", variables: ["v": value]) == nil)
  }

  /// An argument that a directive does not declare is refused, at each place
  /// of a directive.
  @Test(arguments: [
    "{ ... @include(if: true, x: {}) { board } }",
    "{ board @include(if: true, x: 1) }",
    "query @skip(if: false, x: 1) { board }",
    "{ ...F @include(if: true, x: 1) } fragment F on Query { board }",
    "{ ...F } fragment F on Query @include(x: 1) { board }",
    "{ board @unknown(x: 1) }",
  ])
  func anUnknownDirectiveArgumentIsRefused(document: String) {
    #expect(
      OverlappingFields.refusal(of: document)?.code == GateReadableDocument.directiveArgumentCode)
  }

  /// A wrong literal after a literal that stops the check of the library is
  /// refused.
  @Test(arguments: [
    #"mutation { task(title: "t", priority: []) column(name: "x", order: "first") }"#,
    #"mutation { task(title: "t", priority: {}) trash(input: {id: "t1", force: true}) }"#,
    #"mutation { task(title: "t", priority: []) trash(input: {}) }"#,
    #"mutation { task(title: "t", priority: []) column(name: null) }"#,
    #"mutation { task(title: "t", priority: []) column(name: [1]) }"#,
  ])
  func aWrongLiteralThatTheLibraryDoesNotReportIsRefused(document: String) {
    #expect(
      OverlappingFields.refusal(of: document, on: Self.ledger)?.code
        == GateReadableDocument.literalCode)
  }

  /// A document that `GraphQLGate` once allowed although its check denies it is denied by the
  /// agent, and now by the gate itself: the gate refuses the call with its own code
  /// (`GATE_CANNOT_CHECK` or the code of the validation of the document). The agent keeps its
  /// own guard as a second wall, and it refuses the call too.
  @Test(arguments: [
    #"mutation { trash(input: {id: "t1", junk: 99999999999999999999999}) }"#,
    #"{ board(id: 99999999999999999999999) }"#,
  ])
  func theAgentDeniesACallThatTheGateCannotRead(document: String) async {
    let gate = await GraphQLGate.check(
      query: document, variables: [:], operationName: nil, endpoint: Self.ledger, viewer: nil,
      checks: [DenyEachField()])
    let agent = await GateReadableDocument.checkWithGate(
      query: document, variables: [:], operationName: nil, endpoint: Self.ledger, viewer: nil,
      checks: [DenyEachField()])

    #expect(gate != nil, "the gate allowed the call")
    #expect(agent != nil, "the agent allowed the call")
    #expect(
      [GateReadableDocument.unreadableCode, Self.validationFailedCode].contains(agent?.code ?? ""),
      "\(String(describing: agent?.code))")
  }

  /// The code that the gate and the agent give a document that does not validate.
  private static let validationFailedCode = "GRAPHQL_VALIDATION_FAILED"

  /// A call whose operation the gate cannot select does not pass.
  @Test(arguments: [nil, "missing"])
  func aCallWithNoSelectedOperationDoesNotPass(operationName: String?) async {
    let denial = await GateReadableDocument.checkWithGate(
      query: "query A { board } query B { board }", variables: [:], operationName: operationName,
      endpoint: Self.ledger, viewer: nil, checks: [])

    #expect(denial?.code == GateReadableDocument.unreadableCode)
  }

  /// A check of a gate of the agent reads the arguments as the engine uses
  /// them: the default of a variable with no value, and `null` for a variable
  /// with no value and no default.
  @Test(arguments: [
    (#"mutation($id: String! = "t1") { trash(input: {id: $id}) }"#, #"{"id":"t1"}"#),
    (#"mutation($o: Int) { column(name: "x", order: $o) }"#, #"{"name":"x","order":null}"#),
  ])
  func aCheckReadsAVariableWithNoValue(document: String, arguments: String) async {
    let record = ArgumentRecord()

    _ = await GateReadableDocument.checkWithGate(
      query: document, variables: [:], operationName: nil, endpoint: Self.ledger, viewer: nil,
      checks: [record])

    #expect(record.arguments == [arguments])
  }

  /// A call whose gate the agent does not call is refused when a field
  /// argument reads a variable with no value.
  @Test(arguments: [
    #"{"query":"mutation($id: String! = \"t1\") { trash(input: {id: $id}) }"}"#,
    #"{"query":"mutation($o: Int) { column(name: \"x\", order: $o) }","variables":{}}"#,
  ])
  func aModelCallWithAVariableWithNoValueIsRefused(argumentsJSON: String) async {
    #expect(
      await OverlappingFields.refusal(inModelArguments: argumentsJSON, on: Self.ledger)?.code
        == GateReadableDocument.variableCode)
  }

  /// The same call with a value for its variable passes.
  @Test func aModelCallWithEachVariableGivenIsNotRefused() async {
    let argumentsJSON =
      #"{"query":"mutation($o: Int) { column(name: \"x\", order: $o) }","variables":{"o":3}}"#

    #expect(await OverlappingFields.refusal(inModelArguments: argumentsJSON, on: Self.ledger) == nil)
  }
}

/// A field check that records the arguments of each field, and allows it.
private final class ArgumentRecord: GraphQLFieldCheck {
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
