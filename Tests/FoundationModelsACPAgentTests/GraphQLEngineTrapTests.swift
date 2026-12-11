import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The inputs that end the process inside the GraphQL library (4.4.0), and
/// that are within each limit of ``GraphQLDocumentLimits``. The agent refuses
/// each one before the library reads it. A test of such an input runs in a
/// child process, because without the refusal it ends the process. No model
/// loads.
@Suite(.closesHarnesses) struct GraphQLEngineTrapTests {
  /// Documents with a string that does not end, or with a `\u` escape that
  /// does not have its four digits. The lexer of the library reads past the
  /// end of such a text.
  private static let brokenStringDocuments = [
    #"{a(s:"\u"#,
    #"{a(s:"\"#,
    #"{a(s:"\u00"#,
    #"{a(s:"\u0")"#,
    #"{a(s:"\""#,
    #"{a(s:"abc"#,
    #"{a(s:""" abc"#,
    #"{a(s:""" \""""#,
  ]

  /// A document that ends inside a string does not reach the library.
  @Test(arguments: brokenStringDocuments)
  func aDocumentThatEndsInsideAStringIsRefused(document: String) async {
    await #expect(processExitsWith: .success) { [document = document as String] in
      #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.parseFailureCode)
    }
  }

  /// A document whose strings and escapes are whole is not refused.
  @Test(arguments: [
    #"{ a(s: "") }"#,
    #"{ a(s: "A \" \\ \n") }"#,
    #"{ a(s: """ x \""" y """) }"#,
    #"{ a(s: """""") }"#,
  ])
  func aDocumentWithWholeStringsIsNotRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document) == nil)
  }

  /// A tunnel call whose variable gives the empty string for an enum, also in
  /// a list and in a field of an input object, does not reach the library,
  /// which ends the process when it looks for a near name of the empty
  /// string.
  @Test func aTunnelCallWithAnEmptyEnumVariableIsRefused() async {
    await #expect(processExitsWith: .success) {
      try await ClosesHarnessesTrait().run {
        let fixture = try await TrapEndpoint.fixture(label: "GraphQLEngineTrapTests-child")
        for (document, variables) in TrapEndpoint.emptyEnumCalls {
          let result = try await TrapEndpoint.run(document, variables, on: fixture)
          #expect(result.errorCodes == [OverlappingFields.emptyValueCode], "\(document)")
        }
        await fixture.close()
      }
    }
  }

  /// The empty string is a value of a `String` and of an `ID`, also in a list
  /// and in a field of an input object. Such a call runs.
  @Test func aTunnelCallWithAnEmptyTextVariableRuns() async throws {
    let fixture = try await TrapEndpoint.fixture(label: "GraphQLEngineTrapTests-text")

    for (document, variables) in TrapEndpoint.emptyTextCalls {
      let result = try await TrapEndpoint.run(document, variables, on: fixture)
      #expect(result.errorCodes.isEmpty, "\(document): \(result.errorCodes)")
    }
    await fixture.close()
  }

  /// With no endpoint (the `graphql` tool, whose schema the agent does not
  /// have), only the declared type of the variable shows what the empty string
  /// is: a built-in scalar takes it.
  @Test(arguments: ["String", "ID!", "[String!]"])
  func withNoSchemaAnEmptyBuiltInScalarVariableIsNotRefused(type: String) {
    let refusal = OverlappingFields.refusal(
      of: "query($v: \(type)) { a(x: $v) }", variables: ["v": .string("")])

    #expect(refusal == nil)
  }

  /// With no endpoint, each other type can be an enum, or an input object with
  /// an enum field, so the empty string is refused.
  @Test(arguments: [
    ("Color", Map.string("")),
    ("[Color!]!", Map.array([.string("")])),
    ("Filter", Map.dictionary(["text": .string("")])),
  ])
  func withNoSchemaAnEmptyStringOfAnotherTypeIsRefused(type: String, value: Map) {
    let refusal = OverlappingFields.refusal(
      of: "query($v: \(type)) { a(x: $v) }", variables: ["v": value])

    #expect(refusal?.code == OverlappingFields.emptyValueCode)
  }
}

/// An endpoint with an enum, an input object and text arguments.
private struct TrapEndpoint: GraphQLEndpoint {
  /// The name of the endpoint and of its tool.
  static let endpointName = "trap"

  let name = TrapEndpoint.endpointName

  let version = "1"

  let scope = GraphQLEndpointScope.server

  let nameHints: [String: String] = [:]

  let schema = """
    enum Color { RED GREEN }
    input Inner { color: Color text: String }
    input Filter { color: Color text: String id: ID inner: [Inner!] }
    type Query {
      paint(color: Color): String
      paintAll(colors: [Color!]): String
      find(filter: Filter): String
      echo(text: String, id: ID, texts: [String!]): String
    }
    """

  /// Calls with the empty string where the schema wants an enum.
  static var emptyEnumCalls: [(String, [String: JSONValue])] {
    [
      ("query($c: Color) { trap { paint(color: $c) } }", ["c": .string("")]),
      ("query($c: [Color!]) { trap { paintAll(colors: $c) } }", ["c": .array([.string("")])]),
      ("query($c: [Color!]) { trap { paintAll(colors: $c) } }", ["c": .string("")]),
      ("query($f: Filter) { trap { find(filter: $f) } }", ["f": .object(["color": .string("")])]),
      (
        "query($f: Filter) { trap { find(filter: $f) } }",
        ["f": .object(["inner": .array([.object(["color": .string("")])])])]
      ),
    ]
  }

  /// Calls with the empty string where the schema wants a text.
  static var emptyTextCalls: [(String, [String: JSONValue])] {
    [
      ("query($t: String) { trap { echo(text: $t) } }", ["t": .string("")]),
      ("query($i: ID) { trap { echo(id: $i) } }", ["i": .string("")]),
      ("query($t: [String!]) { trap { echo(texts: $t) } }", ["t": .array([.string("")])]),
      (
        "query($f: Filter) { trap { find(filter: $f) } }",
        ["f": .object(["text": .string(""), "id": .string("")])]
      ),
      (
        "query($f: Filter) { trap { find(filter: $f) } }",
        ["f": .object(["inner": .array([.object(["text": .string("")])])])]
      ),
    ]
  }

  /// Makes a session whose `sah` has the group of the endpoint.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The fixture.
  /// - Throws: Whatever the agent or the session throws.
  static func fixture(label: String) async throws -> ScriptedPromptFixture {
    try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [.textDelta("done"), .endPass]), label: label,
      workingDirectory: makeResolvedDirectory(label: "\(label)-repo"),
      sessionToolFactories: [
        EndpointGroupTool(
          endpoint: TrapEndpoint(),
          fields: GraphQLCatalogGroup.Fields(
            query: ["paint": "paint", "paintAll": "paintAll", "find": "find", "echo": "echo"])
        ).sessionToolFactory
      ],
      ruleJudgeModel: nil)
  }

  /// Runs one document on `sah`, through the tunnel.
  ///
  /// - Parameters:
  ///   - document: The document.
  ///   - variables: The values of its variables.
  ///   - fixture: The fixture of the session.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  static func run(
    _ document: String, _ variables: [String: JSONValue], on fixture: ScriptedPromptFixture
  ) async throws -> SAH.GraphQL.ExecutionResult {
    try await fixture.harness.execute(
      sessionId: fixture.sessionId, query: document, variables: .object(variables))
  }

  /// Runs one document.
  func execute(
    query: String, variables: [String: Map], operationName: String?, viewer _: GraphQLViewer?
  ) async throws -> String {
    let result = try await graphql(
      schema: try buildSchema(source: schema), request: query, variableValues: variables,
      operationName: operationName)
    return try GraphQLResponse(result: result).json(formattedWith: [])
  }

  /// The endpoint has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}
