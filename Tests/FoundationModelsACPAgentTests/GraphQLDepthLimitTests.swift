import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Graphiti
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The depth limit of a GraphQL document (``GraphQLDocumentLimits/mostDepth``)
/// through the whole path of the host. The engine calls itself for each level
/// of a document, also in its validation, so a document that is too deep ends
/// the process with a stack overflow. The limit must stop it before that, and
/// must let the documents that a client needs run. No model loads.
@Suite(.closesHarnesses) struct GraphQLDepthLimitTests {
  /// The introspection query that GraphQL clients send (`getIntrospectionQuery`
  /// of graphql-js), with its chain of nine `ofType` levels. Through its
  /// fragments it is 18 levels deep.
  private static let introspectionQuery = """
    query IntrospectionQuery {
      __schema {
        queryType { name }
        mutationType { name }
        subscriptionType { name }
        types { ...FullType }
        directives { name description locations args { ...InputValue } }
      }
    }
    fragment FullType on __Type {
      kind name description
      fields(includeDeprecated: true) {
        name description
        args { ...InputValue }
        type { ...TypeRef }
        isDeprecated deprecationReason
      }
      inputFields { ...InputValue }
      interfaces { ...TypeRef }
      enumValues(includeDeprecated: true) { name description isDeprecated deprecationReason }
      possibleTypes { ...TypeRef }
    }
    fragment InputValue on __InputValue { name description type { ...TypeRef } defaultValue }
    fragment TypeRef on __Type {
      kind name
      ofType { kind name ofType { kind name ofType { kind name ofType { kind name
      ofType { kind name ofType { kind name ofType { kind name ofType { kind name
      ofType { kind name } } } } } } } } }
    }
    """

  /// Documents as deep as the limit, and as large as the other limits, run
  /// through the tunnel and through a model call of the `graphql` tool, on the
  /// threads of Swift tasks, which have the smallest stack. A stack overflow
  /// ends the process, so they run in a child process.
  @Test func documentsAtTheLimitsRunOnATaskThread() async {
    await #expect(processExitsWith: .success) {
      try await Task.detached {
        try await ClosesHarnessesTrait().run { try await DepthLimitRun.run() }
      }.value
    }
  }

  /// A document one level deeper than the limit does not run.
  @Test func aTunnelCallOneLevelOverTheDepthLimitIsRefused() async throws {
    let document = DepthDocuments.unknownFields(levels: GraphQLDocumentLimits.mostDepth + 1)

    let result = try await Self.settingsResult(of: document)

    #expect(result.errorCodes == [OverlappingFields.limitCode])
    #expect(result.data == nil)
  }

  /// The standard introspection query is within the limits, and runs.
  @Test func theStandardIntrospectionQueryRuns() async throws {
    let result = try await Self.settingsResult(of: Self.introspectionQuery)

    #expect(result.errorCodes.isEmpty, "\(result.errorCodes)")
    #expect(result.data != nil)
  }

  /// Runs one document on the `settings` endpoint of a new agent, through the
  /// tunnel.
  ///
  /// - Parameter query: The document.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the agent start or the wire throws.
  private static func settingsResult(of query: String) async throws -> SAH.GraphQL.ExecutionResult {
    let agent = try await AgentClientHarness.makeAgent()
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    return try await harness.execute(
      endpoint: SettingsGraph.endpointName, sessionId: nil, query: query)
  }
}

/// The documents of the depth tests.
private enum DepthDocuments {
  /// Selection sets inside each other, of a field that no schema has. The
  /// engine validates each level of such a document.
  ///
  /// - Parameter levels: The count of the selection sets.
  /// - Returns: The document.
  static func unknownFields(levels: Int) -> String {
    String(repeating: "{zz", count: levels) + String(repeating: "}", count: levels)
  }

  /// A document of the `deep` endpoint whose every level runs.
  ///
  /// - Parameter levels: The count of the selection sets.
  /// - Returns: The document.
  static func nodes(levels: Int) -> String {
    "{" + String(repeating: "a{", count: levels - 1) + "x" + String(repeating: "}", count: levels)
  }

  /// Inline fragments inside each other.
  ///
  /// - Parameter levels: The count of the selection sets.
  /// - Returns: The document.
  static func inlineFragments(levels: Int) -> String {
    "{" + String(repeating: "...{", count: levels - 1) + "x" + String(repeating: "}", count: levels)
  }

  /// A chain of fragments, each one level below the one before it.
  ///
  /// - Parameter levels: The depth through the fragments, 2 or more.
  /// - Returns: The document.
  static func fragmentChain(levels: Int) -> String {
    let last = levels - 2
    let chain = (0..<last).map { "fragment F\($0) on Query { ...F\($0 + 1) }" }
    return (["{ ...F0 }"] + chain + ["fragment F\(last) on Query { x }"]).joined(separator: " ")
  }

  /// A value as deep as the value limit, in the deepest selection set that the
  /// limit of the brackets then lets through.
  static var deepValue: String {
    let values = GraphQLDocumentLimits.mostValueDepth
    // The parentheses of the argument are one level of brackets.
    let levels = GraphQLDocumentLimits.mostDepth - values - 1
    let value = String(repeating: "[", count: values) + "1" + String(repeating: "]", count: values)
    return String(repeating: "{zz", count: levels) + "(v: \(value))"
      + String(repeating: "}", count: levels)
  }

  /// As many sibling fields as the token limit lets through: the two braces
  /// are the other tokens.
  static var manyFields: String {
    "{" + String(repeating: "x ", count: GraphQLDocumentLimits.mostTokens - 2) + "}"
  }
}

/// The run of the documents in the child process of the exit test.
private enum DepthLimitRun {
  /// The prompt that makes the model call the `graphql` tool.
  private static let prompt = "Run the deep document with the graphql tool."

  /// Runs each document through the tunnel on the `deep` endpoint, and the
  /// deepest one also as a model call of the `graphql` tool, which runs the
  /// composed endpoint of the session.
  ///
  /// - Throws: Whatever the agent, the session or a call throws.
  static func run() async throws {
    let levels = GraphQLDocumentLimits.mostDepth
    let composedDocument = DepthDocuments.unknownFields(levels: levels)
    let arguments = String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": composedDocument]),
      as: UTF8.self)
    let script: [ScriptedPassStep] = [
      .onPrompt(
        containing: ScriptedRuleJudge.marker,
        play: ScriptedRuleJudge.steps(matches: false, mostRules: BuiltInRules.rules.count + 1)),
      .onPrompt(
        containing: prompt,
        play: [.toolCall(name: "graphql", argumentsJSON: arguments), .endPass]),
      .textDelta("done"), .endPass,
    ]
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: "GraphQLDepthLimitTests-child",
      workingDirectory: makeResolvedDirectory(label: "GraphQLDepthLimitTests-repo"),
      hostTools: [GraphQLTool(description: "Reads nodes.", endpoint: DeepEndpoint())],
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: RemotesProbe())],
      ruleJudgeModel: nil)

    let nodes = try await tunnel(DepthDocuments.nodes(levels: levels), on: fixture)
    #expect(nodes.errorCodes.isEmpty, "\(nodes.errorCodes)")
    #expect(nodes.data != nil)
    for document in [
      composedDocument, DepthDocuments.inlineFragments(levels: levels),
      DepthDocuments.fragmentChain(levels: levels), DepthDocuments.deepValue,
      DepthDocuments.manyFields,
    ] {
      let result = try await tunnel(document, on: fixture)
      #expect(!result.errorCodes.contains(OverlappingFields.limitCode), "\(result.errorCodes)")
    }

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: prompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()
    // The engine read the document to its first level.
    #expect(output.contains("zz"), "\(output)")
    #expect(!output.contains(OverlappingFields.limitCode), "\(output)")
  }

  /// Runs one document on the `deep` endpoint, through the tunnel.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - fixture: The fixture of the session.
  /// - Returns: The result of the call.
  /// - Throws: Whatever the wire throws.
  private static func tunnel(
    _ query: String, on fixture: ScriptedPromptFixture
  ) async throws -> SAH.GraphQL.ExecutionResult {
    try await fixture.harness.execute(
      endpoint: DeepEndpoint.endpointName, sessionId: fixture.sessionId, query: query)
  }
}

/// A node that always has a node below it, so a document can be as deep as it
/// likes and each level runs.
private struct DeepNode: Codable, Sendable {
  /// A leaf.
  var x: Int { 1 }

  /// The node below this one.
  var a: DeepNode { DeepNode() }
}

/// The context of one call of the `deep` endpoint.
private struct DeepContext: GraphQLRunContext {
  /// The warnings of the call.
  let warnings = ResponseWarnings()
}

/// The resolver of the `deep` endpoint.
private struct DeepResolver: Sendable {
  /// Resolves `Query.a`.
  func a(context _: DeepContext, arguments _: NoArguments) -> DeepNode {
    DeepNode()
  }

  /// Resolves `Query.x`.
  func x(context _: DeepContext, arguments _: NoArguments) -> Int {
    1
  }
}

/// The Graphiti engine of the `deep` endpoint.
private struct DeepAPI: API {
  /// The root resolver.
  let resolver = DeepResolver()

  /// The schema.
  let schema: Schema<DeepResolver, DeepContext>

  /// Builds the engine.
  ///
  /// - Throws: An error of the schema builder.
  init() throws {
    schema = try SchemaBuilder(DeepResolver.self, DeepContext.self)
      .add {
        Type(DeepNode.self, as: "Node") {
          Field("x", at: \.x)
          Field("a", at: \.a)
        }
      }
      .addQuery {
        Field("a", at: DeepResolver.a)
        Field("x", at: DeepResolver.x)
      }
      .build()
  }
}

/// An endpoint with a schema that nests with no end.
private struct DeepEndpoint: GraphQLEndpoint {
  /// The name of the endpoint and of its tool.
  static let endpointName = "deep"

  let name = DeepEndpoint.endpointName

  let version = "1"

  let scope = GraphQLEndpointScope.server

  /// The name rules of the engine of the endpoint: the standard rules.
  var nameRules: GraphQLNameRules { .standard }

  /// The schema that runs the documents of the endpoint.
  var executableSchema: GraphQLSchema? { try? DeepAPI().schema.schema }

  var schema: String {
    (try? DeepAPI().sdl) ?? ""
  }

  /// Runs one document.
  func execute(
    query: String, variables: [String: Map], operationName: String?, viewer _: GraphQLViewer?
  ) async throws -> String {
    try await DeepAPI().respond(
      to: query, variables: variables, operationName: operationName, context: DeepContext())
  }

  /// The endpoint has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}
