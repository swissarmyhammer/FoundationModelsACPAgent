import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsHooks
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

  /// Documents with a definition of the type system, or an extension of one. The library
  /// force-casts such a definition, which ends the process.
  private static let typeSystemDocuments = [
    "schema{query:A}",
    "schema{query:A} { a }",
    "{ a } type A { a: Int }",
    "extend schema{query:A}",
    "extend type Query { a: Int }",
    "scalar A",
    "interface A { a: Int }",
    "union A = B",
    "enum A { B }",
    "input A { a: Int }",
    "directive @a on FIELD",
  ]

  /// Only operations and fragments can be in a document of a caller.
  @Test(arguments: typeSystemDocuments)
  func aDocumentWithATypeSystemDefinitionIsRefused(document: String) async {
    await #expect(processExitsWith: .success) { [document = document as String] in
      #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.unreadableCode)
    }
  }

  /// A text with a raw line break in a string and a schema definition does not parse, so
  /// it is refused too.
  @Test func aSchemaDefinitionAfterARawLineBreakIsRefused() {
    #expect(
      OverlappingFields.refusal(of: "{ a(s: \"x\ny\") } schema{query:A}")?.code
        == OverlappingFields.parseFailureCode)
  }

  /// Documents with one definition written more than one time. The validation
  /// of the library keys a dictionary on a definition, so a repeated one ends
  /// the process.
  private static let repeatedDefinitionDocuments = [
    "{__typename} {__typename}",
    String(repeating: "{__typename} ", count: 10),
    "query a {__typename} query a {__typename}",
    "{...f} {...f} fragment f on Query {__typename}",
    "{...f} fragment f on Query {__typename} fragment f on Query {__typename}",
    "subscription {__typename} subscription {__typename}",
  ]

  /// A repeated definition is refused on each route before the library
  /// validates the document, so no route ends the process: the `settings`
  /// tool, the tunnel and the model tool `graphql` (which `tools.graphql`
  /// runs too).
  @Test(arguments: repeatedDefinitionDocuments)
  func aRepeatedDefinitionIsRefused(document: String) async {
    await #expect(processExitsWith: .success) { [document = document as String] in
      try await ClosesHarnessesTrait().run {
        let settings = try SettingsGraphFixture(label: "GraphQLEngineTrapTests-repeated")
        let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [])
        let response = try await tool.call(
          arguments: GraphQLArguments(query: document, variables: [:]))
        #expect(!(try GraphQLReply(response)).codes.isEmpty)
        let fixture = try await TrapEndpoint.fixture(label: "GraphQLEngineTrapTests-repeated-tunnel")
        let result = try await TrapEndpoint.run(document, [:], on: fixture)
        #expect(!result.errorCodes.isEmpty)
        // The two checks before the run of a model call: the hook of `graphql`, and the
        // inner call check of `tools.graphql`.
        let arguments = String(
          decoding: try JSONSerialization.data(withJSONObject: ["query": document]),
          as: UTF8.self)
        let decision = await TrapEndpoint.hookDecision(of: arguments, on: fixture)
        guard case .block = decision else {
          Issue.record("the model call runs: \(decision)")
          return
        }
        let surface = try #require(
          await fixture.harness.agent.sessions[fixture.sessionId]?.surface)
        let verdict = await RuleGateWork.innerCallCheck(
          gate: try #require(surface.ruleGate),
          lookup: RuleGateWork.operationLookup(of: surface.tools), runShell: nil)(
            InnerCall(
              path: ToolCatalog.graphQLToolName, op: ToolCatalog.graphQLToolName,
              argumentsJSON: arguments, facts: [.change]))
        guard case .deny = verdict else {
          Issue.record("the snippet call was allowed")
          return
        }
        await fixture.close()
      }
    }
  }

  /// A tunnel call with a schema definition does not reach the library.
  @Test func aTunnelCallWithASchemaDefinitionIsRefused() async {
    await #expect(processExitsWith: .success) {
      try await ClosesHarnessesTrait().run {
        let fixture = try await TrapEndpoint.fixture(label: "GraphQLEngineTrapTests-schema")
        let result = try await TrapEndpoint.run("schema{query:A}", [:], on: fixture)
        #expect(result.errorCodes == [OverlappingFields.unreadableCode])
        await fixture.close()
      }
    }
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

  /// The answer of the hook of the rule gate for a model call of `graphql`.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments of the call.
  ///   - fixture: The fixture of the session.
  /// - Returns: The answer.
  static func hookDecision(of argumentsJSON: String, on fixture: ScriptedPromptFixture) async
    -> PreDecision<PreToolUse>
  {
    let directory = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
    return await RuleGateHook(agent: fixture.harness.agent).pre(
      HookContext(
        session: HookSession(
          sessionID: fixture.sessionId.rawValue, sessionKey: fixture.sessionId.rawValue,
          parentSessionID: nil, workingDirectory: directory, dataDirectory: directory),
        event: PreToolUse(
          toolCallID: "call", toolName: ToolCatalog.graphQLToolName,
          argumentsJSON: argumentsJSON)))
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
