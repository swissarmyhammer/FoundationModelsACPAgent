import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsRules
import Graphiti
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The refusal of a GraphQL document in which one response key names two
/// different fields. The engine does not refuse such a document, and the
/// gate then does not see each field that runs: a marked field runs with no
/// rule check. So the agent refuses the document before the gate and before
/// the engine, on each path that a document of a model or of a client comes
/// in. No model loads.
@Suite(.closesHarnesses) struct OverlappingFieldsTests {
  /// The prefix of the folders of each fixture of this suite.
  private static let label = "OverlappingFieldsTests"

  /// The document of the hole: the response key `y` names the field `file`
  /// and the field `note`, so the marked field `File.text` runs and the gate
  /// reads `Note.text`.
  private static let hiddenDocument =
    #"{ folder(name: "origin") { y: file { id } y: note { text } } }"#

  /// The snippet document: the key `y` names two mutations of the `remotes`
  /// group.
  private static let snippetDocument =
    #"mutation { remotes { y: add(name: "x") { name } y: push(remote: "origin", branch: "main") } }"#

  /// The prompt that makes the model call the vault tool.
  private static let directPrompt = "Read the folder with the vault tool."

  /// The prompt that makes the model run the snippet.
  private static let snippetPrompt = "Change the remotes in a snippet."

  /// Each document that the agent refuses with `OVERLAPPING_FIELDS`.
  private static let overlappingDocuments = [
    hiddenDocument,
    "{ a: one a: two }",
    "{ one two: one one: two }",
    "{ f(id: 1) { a } f(id: 2) { a } }",
    "{ f(id: 1) f }",
    "query($a: Int, $b: Int) { f(id: $a) f(id: $b) }",
    "{ f(a: [1, 2]) f(a: [12]) }",
    "{ f(a: \"1\") f(a: 1) }",
    "{ f(a: [\"1\", \"2\"]) f(a: [\"1,s1:2\"]) }",
    "{ f(a: {b: [{c: 1}]}) f(a: {b: [{c: 2}]}) }",
    "{ f { y: one } f { y: two } }",
    "{ f { g { y: one } } ... on Query { f { g { y: two } } } }",
    "{ y: one ... { y: two } }",
    "{ y: one ... on A { ... on B { y: two } } }",
    "{ y: one ...F } fragment F on Query { y: two }",
    "{ ...F ...G } fragment F on A { f { y: one } } fragment G on B { f { ...H } } "
      + "fragment H on C { y: two }",
    "mutation { a { y: one y: two } }",
    "subscription { y: one y: two }",
    "query A { ok } query B { y: one y: two }",
    "{ f(s: \"a\nb\") { y: one y: two } }",
  ]

  /// Each document that the agent cannot read, and thus refuses.
  private static let unreadableDocuments = [
    "{",
    "",
    "{ ...Missing }",
    "{ ...F } fragment F on Query { ...F }",
    "{ ...F } fragment F on Query { a { ...G } } fragment G on A { b { ...F } }",
    "{ ok } fragment F on Query { ...Missing }",
    "{ ...F } fragment F on Query { a } fragment F on Query { b }",
  ]

  /// Each document in which each response key names one field.
  private static let mergeableDocuments = [
    "{ a b c: a }",
    "{ f { a } f { b } }",
    "{ f(id: 1, n: \"x\") { a } f(n: \"x\", id: 1) { a } }",
    "{ x: f { a } ... on Query { x: f { a b } } }",
    "{ ...F ...F } fragment F on Query { a { ...G } } fragment G on A { b }",
    "query A { y: one } query B { y: two }",
    "mutation { add(text: \"line one\nline two\") }",
  ]

  /// A document in which one response key names two fields, or one field
  /// with two sets of arguments, is refused.
  @Test(arguments: overlappingDocuments)
  func aDocumentWithTwoFieldsUnderOneKeyIsRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.overlapCode)
  }

  /// A document that does not parse, has a fragment cycle, or names a
  /// fragment that it does not have one time, is refused.
  @Test(arguments: unreadableDocuments)
  func aDocumentThatTheAgentCannotReadIsRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.unreadableCode)
  }

  /// A document in which each key names one field is not refused, also with
  /// an identical repeat.
  @Test(arguments: mergeableDocuments)
  func aDocumentWithOneFieldUnderEachKeyIsNotRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document) == nil)
  }

  /// The most units of compared work for the document of
  /// ``manyMergedSetsSize``: above the pairs of selection sets that a
  /// pairwise check compares (at most 14 levels with 15 sets each, so less
  /// than 4,000 pairs), and far below the sets of merged sets of that
  /// document (2 to the power of 14).
  private static let mostComparisons = 4_000

  /// The length and the width of a document of ``manyMergedSets(length:width:)``
  /// within the limits: each level of the length is two levels of depth (a
  /// field and a spread), and 14 of them are the most that the depth limit
  /// lets through.
  private static let manyMergedSetsSize = 14

  /// A document with no cycle whose levels merge a different set of
  /// fragments on each path: the number of those sets grows as 2 to the power
  /// of `width`, when `length` is as large.
  ///
  /// - Parameters:
  ///   - length: The count of the levels.
  ///   - width: The count of the fragments of each level, less one.
  /// - Returns: The document.
  private static func manyMergedSets(length: Int, width depth: Int) -> String {
    let end = "on Q { x }"
    var parts = ["query { ...S0 }", "fragment S\(length) \(end)"]
    for i in 0..<length {
      let next = i + 1
      parts.append("fragment S\(i) on Q { a { ...S\(next) ...T\(next)_1 } b { ...S\(next) } }")
      parts.append("fragment T\(i)_\(depth) \(end)")
      for k in 0..<depth {
        let spread = "...T\(next)_\(k + 1)"
        parts.append("fragment T\(i)_\(k) on Q { a { \(spread) } b { \(spread) } }")
      }
    }
    parts += (0...depth).map { "fragment T\(length)_\($0) \(end)" }
    return parts.joined(separator: " ")
  }

  /// The check of a document whose fragments merge in very many ways ends,
  /// with work that grows as a polynomial of the size of the document.
  @Test func theCheckOfManyMergedFragmentsIsPolynomial() {
    var comparisons = 0

    let refusal = OverlappingFields.refusal(
      of: Self.manyMergedSets(
        length: Self.manyMergedSetsSize, width: Self.manyMergedSetsSize),
      onComparison: {
        comparisons += 1
        return comparisons <= Self.mostComparisons
      })

    #expect(refusal == nil)
    #expect(comparisons <= Self.mostComparisons)
  }

  /// A larger document of that form is over the parser limits, and the check
  /// refuses it before it compares anything.
  @Test func aLargerDocumentOfManyMergedFragmentsIsOverTheLimits() {
    let document = Self.manyMergedSets(length: 48, width: 24)

    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.limitCode)
  }

  /// A conflict deep below two fragments is still found.
  @Test func aConflictBelowManyMergedFragmentsIsRefused() {
    let document =
      Self.manyMergedSets(length: 6, width: 3)
      .replacingOccurrences(of: "fragment T6_3 on Q { x }", with: "fragment T6_3 on Q { x: y }")

    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.overlapCode)
  }

  /// A document with an alias of the form that the name rewrite of an
  /// endpoint makes is refused: the rewrite can move a root field under such
  /// an alias, and thus make two fields under one key after the check.
  @Test(arguments: [
    "{ _kanbanRoot0: board { tasks: name } tasks { nextCursor } }",
    "{ kanban { _kanbanRoot0: board { tasks: name } tasks { nextCursor } } }",
    "{ ...F } fragment F on Query { a { _otherRoot12: b } }",
  ])
  func anAliasOfTheNameRewriteIsRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.reservedAliasCode)
  }

  /// A value of `levels` lists inside each other, with one string. The
  /// printer of the parser library takes two times as long for each level of
  /// a value with a long string, and the engine prints an invalid value in its
  /// error.
  private static func deepList(
    of text: String, levels: Int = GraphQLDocumentLimits.mostValueDepth
  ) -> String {
    String(repeating: "[", count: levels) + "\"\(text)\"" + String(repeating: "]", count: levels)
  }

  /// A string that is longer than the line of the printer.
  private static let longText = String(repeating: "x", count: 81)

  /// A depth of a value at which the engine took 32 s.
  private static let slowValueDepth = 22

  /// Documents with a value deeper than the limit: in an argument, in an
  /// argument of introspection, in an argument of a directive, in the default
  /// of a variable, and of lists or of objects one level over the limit.
  private static var deepValueDocuments: [String] {
    let slow: String = deepList(of: longText, levels: slowValueDepth)
    let over: Int = GraphQLDocumentLimits.mostValueDepth + 1
    let lists: String = deepList(of: "y", levels: over)
    let opening: String = String(repeating: "{b:", count: over)
    let closing: String = String(repeating: "}", count: over)
    return [
      "{file(path:\(slow)){id}}",
      "{__type(name:\(slow)){name}}",
      "{__typename @skip(if:\(slow))}",
      "query($v: String = \(slow)){__typename}",
      "{ a(x: \(lists)) }",
      "{ a(x: \(opening)1\(closing)) }",
    ]
  }

  /// A document with a value that the engine would print for a very long
  /// time is refused before it reaches the engine.
  @Test(arguments: deepValueDocuments)
  func aDocumentWithADeepValueIsRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.limitCode)
  }

  /// A variable value of `levels` lists inside each other.
  private static func deepVariable(levels: Int) -> Map {
    (0..<levels).reduce(Map.string("y")) { value, _ in .array([value]) }
  }

  /// The values of the variables have the same limit as the values of the
  /// text: the engine prints an invalid one in its error too.
  @Test func aDeepVariableValueIsRefused() {
    let document = "query($v: String) { a(x: $v) }"
    let most = GraphQLDocumentLimits.mostValueDepth

    #expect(
      OverlappingFields.refusal(of: document, variables: ["v": Self.deepVariable(levels: most)])
        == nil)
    #expect(
      OverlappingFields.refusal(of: document, variables: ["v": Self.deepVariable(levels: most + 1)])?
        .code == OverlappingFields.limitCode)
  }

  /// A deep argument value is compared by reading each of its parts one time:
  /// equal values merge, and different ones do not.
  @Test func aDeepArgumentValueIsComparedOnce() {
    let value = Self.deepList(of: Self.longText)
    let other = Self.deepList(of: Self.longText + "y")

    #expect(OverlappingFields.refusal(of: "{ a(x: \(value)) a(x: \(value)) }") == nil)
    #expect(
      OverlappingFields.refusal(of: "{ a(x: \(value)) a(x: \(other)) }")?.code
        == OverlappingFields.overlapCode)
  }

  /// A document with `levels` selection sets inside each other.
  private static func nested(levels: Int) -> String {
    String(repeating: "{a", count: levels) + String(repeating: "}", count: levels)
  }

  /// A document with a chain of `count` fragments, each one level below the
  /// one before it, so that the text itself is not deep.
  private static func fragmentChain(count: Int) -> String {
    let chain = (0..<count).map { "fragment F\($0) on Q { a { ...F\($0 + 1) } }" }
    return (["{ ...F0 }"] + chain + ["fragment F\(count) on Q { x }"]).joined(separator: " ")
  }

  /// A document with `count` tokens: the two braces and the fields.
  private static func document(tokens count: Int) -> String {
    "{" + String(repeating: "a ", count: count - 2) + "}"
  }

  /// A document with as many tokens as the limit, or as deep as the limit,
  /// is not refused.
  @Test(arguments: [
    document(tokens: GraphQLDocumentLimits.mostTokens),
    nested(levels: GraphQLDocumentLimits.mostDepth),
    "{ a(x: \"" + String(repeating: "{ [ ( ", count: 600) + "\") } # " + String(repeating: "{", count: 600),
  ])
  func aDocumentAtTheParserLimitsIsNotRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document) == nil)
  }

  /// A document with more tokens than the limit, or deeper than the limit in
  /// its text or through its fragments, is refused.
  @Test(arguments: [
    document(tokens: GraphQLDocumentLimits.mostTokens + 1),
    "{" + String(repeating: "a{x} ", count: 10_000) + "}",
    nested(levels: GraphQLDocumentLimits.mostDepth + 1),
    "{ a(x: " + String(repeating: "[", count: 100_000) + ") }",
    "# \u{1}" + nested(levels: GraphQLDocumentLimits.mostDepth + 1),
    fragmentChain(count: GraphQLDocumentLimits.mostDepth),
  ])
  func aDocumentOverAParserLimitIsRefused(document: String) {
    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.limitCode)
  }

  /// A document of `count` bytes: one field, and spaces.
  private static func document(bytes count: Int) -> String {
    let field = "{a}"
    return field + String(repeating: " ", count: count - field.utf8.count)
  }

  /// A document with as many bytes as the limit is not refused, and one byte
  /// more is.
  @Test func aDocumentOverTheByteLimitIsRefused() {
    let most = GraphQLDocumentLimits.mostBytes

    #expect(OverlappingFields.refusal(of: Self.document(bytes: most)) == nil)
    #expect(
      OverlappingFields.refusal(of: Self.document(bytes: most + 1))?.code
        == OverlappingFields.limitCode)
  }

  /// The bytes of the variables count with the bytes of the document: the
  /// strings and the keys, also inside a value.
  @Test(arguments: [
    ["v": Map.string(String(repeating: "x", count: GraphQLDocumentLimits.mostBytes))],
    ["v": Map.array([.string(String(repeating: "x", count: GraphQLDocumentLimits.mostBytes))])],
    [
      "v": Map.dictionary([
        String(repeating: "k", count: GraphQLDocumentLimits.mostBytes): .null
      ])
    ],
  ])
  func variablesOverTheByteLimitAreRefused(variables: [String: Map]) {
    let refusal = OverlappingFields.refusal(
      of: "query($v: String) { a(x: $v) }", variables: variables)

    #expect(refusal?.code == OverlappingFields.limitCode)
  }

  /// Each fragment is a level of depth, also a fragment that only spreads the
  /// next one.
  @Test func eachFragmentOfAChainIsALevel() {
    let most = GraphQLDocumentLimits.mostDepth
    func chain(levels: Int) -> String {
      let last = levels - 2
      let spreads = (0..<last).map { "fragment F\($0) on Q { ...F\($0 + 1) }" }
      return (["{ ...F0 }"] + spreads + ["fragment F\(last) on Q { x }"]).joined(separator: " ")
    }

    #expect(OverlappingFields.refusal(of: chain(levels: most)) == nil)
    #expect(
      OverlappingFields.refusal(of: chain(levels: most + 1))?.code == OverlappingFields.limitCode)
  }

  /// A comment counts as a token: the parser keeps a token for each comment
  /// in a chain, and the release of a long chain overflows the stack.
  @Test(arguments: [GraphQLDocumentLimits.mostTokens, 100_000])
  func aDocumentWithTooManyCommentsIsRefused(comments: Int) {
    let document = "{" + String(repeating: "#\n", count: comments) + "a}"

    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.limitCode)
  }

  /// Two strings with different bytes are two values, also when Unicode says
  /// that they are the same text: the sign of the angstrom, and the letter A
  /// with a ring.
  @Test func stringsWithDifferentBytesAreDifferentValues() {
    let document = "{ f(a: \"\u{212B}\") { x } f(a: \"A\u{030A}\") { y } }"

    #expect(OverlappingFields.refusal(of: document)?.code == OverlappingFields.overlapCode)
  }

  /// Selection sets with the same content are compared as one, so a repeated
  /// text costs no more comparisons than one copy.
  @Test func repeatedTextDoesNotAddComparisons() {
    var comparisons = 0
    let most = 10

    let refusal = OverlappingFields.refusal(
      of: "{" + String(repeating: "a{x} ", count: 3_000) + "}",
      onComparison: {
        comparisons += 1
        return comparisons <= most
      })

    #expect(refusal == nil)
    #expect(comparisons <= most)
  }

  /// A root query that the rewrite moves into its container is allowed: the
  /// alias that the rewrite adds is reserved only in the text of the caller.
  @Test func aMovedRootQueryIsNotRefused() {
    let endpoint = MovingEndpoint(keyPrefix: "_kanbanRoot")

    #expect(OverlappingFields.refusal(of: "{ tasks }", on: endpoint) == nil)
    #expect(OverlappingFields.refusal(of: "{ tasks { nextCursor } }", on: endpoint) == nil)
  }

  /// The check reads the document also as the endpoint that runs it rewrites
  /// it: the rewrite moves the root field `tasks` into the container `board`,
  /// under a key that the caller also wrote.
  @Test func aDocumentThatTheRewriteOfTheEndpointMakesOverlapIsRefused() {
    let document = "{ moved0: board { tasks: name } tasks }"

    #expect(OverlappingFields.refusal(of: document) == nil)
    #expect(
      OverlappingFields.refusal(of: document, on: MovingEndpoint())?.code
        == OverlappingFields.overlapCode)
  }

  /// The refusal holds no part of the document.
  @Test func theRefusalHoldsNoPartOfTheDocument() throws {
    let refusal = try #require(
      OverlappingFields.refusal(of: "{ zzsecretkey: zzone zzsecretkey: zztwo }"))

    #expect(!refusal.message.contains("zz"))
  }

  /// A model call of a GraphQL tool with two fields under one key does not
  /// run: the model gets `OVERLAPPING_FIELDS`, and the hidden field, which
  /// only a person can select, gives no value. No rule applies to the call,
  /// so only the refusal stops it.
  @Test func aModelCallOfAGraphQLToolDoesNotRunTheHiddenField() async throws {
    let fixture = try await Self.fixture(name: "direct", ruleApplies: false)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.directPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()

    #expect(output.contains(OverlappingFields.overlapCode), "\(output)")
    #expect(!output.contains(VaultFile.secretText), "\(output)")
  }

  /// A `tools.graphql` call inside a snippet with two fields under one key
  /// does not run: the snippet gets `OVERLAPPING_FIELDS`, and no field of the
  /// package gets a call.
  @Test func aSnippetCallOfGraphQLDoesNotRunTheDocument() async throws {
    let probe = RemotesProbe()
    let fixture = try await Self.fixture(name: "snippet", probe: probe)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.snippetPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()

    #expect(output.contains(OverlappingFields.overlapCode), "\(output)")
    #expect(probe.current.ranFields.isEmpty, "\(probe.current.ranFields)")
  }

  /// An `_sah/graphql/execute` call of a client with two fields under one key
  /// does not run.
  @Test func aTunnelCallDoesNotRunTheHiddenField() async throws {
    let fixture = try await Self.fixture(name: "tunnel")

    let result = try await fixture.harness.execute(
      endpoint: VaultEndpoint.endpointName, sessionId: fixture.sessionId,
      query: Self.hiddenDocument)
    await fixture.close()

    #expect(result.errorCodes == [OverlappingFields.overlapCode])
    #expect(result.data == nil)
  }

  /// An `_sah/graphql/subscribe` call of a client with two fields under one
  /// key ends with `OVERLAPPING_FIELDS`, and sends no event.
  @Test func aTunnelSubscriptionDoesNotStart() async throws {
    let codes = try await Self.subscriptionErrorCodes(
      of: "subscription { y: one y: two }", label: "subscribe")

    #expect(codes == [OverlappingFields.overlapCode])
  }

  /// The codes of the errors of a subscription to the `settings` endpoint that
  /// ends with one notification.
  ///
  /// - Parameters:
  ///   - document: The document of the subscription.
  ///   - label: The label of the folder.
  /// - Returns: The codes.
  /// - Throws: Whatever the agent or the wire throws.
  private static func subscriptionErrorCodes(of document: String, label name: String)
    async throws -> [String]
  {
    let agent = try await AgentClientHarness.makeAgent()
    let harness = await AgentClientHarness.makeRecording(agent: agent)
    _ = try await harness.connection.initialize(AgentClientHarness.makeInitializeRequest())
    let session = try await harness.connection.newSession(
      AgentClientHarness.makeNewSessionRequest(
        cwd: makeResolvedDirectory(label: "\(label)-\(name)")))
    let recorder = try #require(harness.graphQLNotifications)

    _ = try await harness.subscribe(
      id: SAH.GraphQL.SubscriptionId(rawValue: name),
      endpoint: SettingsGraph.endpointName, sessionId: session.sessionId, query: document)
    let notifications = try await recorder.wait(for: "the end of the subscription") { recorded in
      recorded.contains(where: \.endsSubscription)
    }

    #expect(notifications.count == 1)
    return notifications.flatMap { notification in
      if case .error(let error) = notification {
        SAH.GraphQL.ExecutionResult(errors: error.payload).errorCodes
      } else {
        [String]()
      }
    }
  }

  /// A call of the `settings` tool with two fields under one key does not
  /// run.
  @Test func aCallOfTheSettingsToolDoesNotRunTheDocument() async throws {
    let settings = try SettingsGraphFixture(label: "\(Self.label)-settings")
    let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [])

    let response = try await tool.call(
      arguments: GraphQLArguments(query: "{ y: __typename y: __schema { description } }"))

    #expect(response.contains(OverlappingFields.overlapCode), "\(response)")
  }

  // MARK: - A document that does not parse, on each path

  /// A document that does not parse. `GraphQLGate` lets a document that it cannot read run,
  /// so the agent refuses it before the gate on each path.
  private static let unparsableDocument = "mutation { updateSetting("

  /// A model call of a GraphQL tool refuses it.
  @Test func aModelCallRefusesADocumentThatDoesNotParse() async throws {
    let fixture = try await Self.fixture(
      name: "unparsable-direct", ruleApplies: false, directDocument: Self.unparsableDocument)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.directPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()

    #expect(output.contains(OverlappingFields.unreadableCode), "\(output)")
  }

  /// A `tools.graphql` call inside a snippet refuses it.
  @Test func aSnippetCallRefusesADocumentThatDoesNotParse() async throws {
    let fixture = try await Self.fixture(
      name: "unparsable-snippet", snippet: Self.unparsableDocument)

    let run = try await ScriptedPromptFixture.runPrompt(on: fixture, text: Self.snippetPrompt)
    let output = try ToolOutputText.of(run.updates, in: fixture.sessionId)
    await fixture.close()

    #expect(output.contains(OverlappingFields.unreadableCode), "\(output)")
  }

  /// A tunnel call refuses it, on a host endpoint, on `settings` and on `models`.
  @Test(arguments: [VaultEndpoint.endpointName, SettingsGraph.endpointName, ModelsGraph.endpointName])
  func aTunnelCallRefusesADocumentThatDoesNotParse(endpoint: String) async throws {
    let fixture = try await Self.fixture(name: "unparsable-tunnel-\(endpoint)")

    let result = try await fixture.harness.execute(
      endpoint: endpoint, sessionId: fixture.sessionId, query: Self.unparsableDocument)
    await fixture.close()

    #expect(result.errorCodes == [OverlappingFields.unreadableCode])
  }

  /// A tunnel subscription refuses it, and sends no event.
  @Test func aTunnelSubscriptionRefusesADocumentThatDoesNotParse() async throws {
    let codes = try await Self.subscriptionErrorCodes(
      of: "subscription { changes(", label: "unparsable-subscribe")

    #expect(codes == [OverlappingFields.unreadableCode])
  }

  /// The `settings` tool refuses it.
  @Test func theSettingsToolRefusesADocumentThatDoesNotParse() async throws {
    let settings = try SettingsGraphFixture(label: "\(Self.label)-unparsable-settings")
    let tool = SettingsTool(endpoint: settings.graph, fieldChecks: [])

    let response = try await tool.call(
      arguments: GraphQLArguments(query: Self.unparsableDocument))

    #expect(response.contains(OverlappingFields.unreadableCode), "\(response)")
  }

  /// Makes a session in a folder with a deny rule on the operation of the
  /// marked field `File.text`, the `vault` GraphQL tool as a host tool, and
  /// the `remotes` group in its registry.
  ///
  /// - Parameters:
  ///   - name: The name of the test, for the folders.
  ///   - ruleApplies: The verdict of the judge for each rule.
  ///   - probe: The probe of the `remotes` group.
  ///   - directDocument: The document of the model call of the `vault` tool.
  ///   - snippet: The document of the `tools.graphql` call of the snippet.
  /// - Returns: The fixture.
  /// - Throws: Whatever a write, the agent or the session throws.
  private static func fixture(
    name: String, ruleApplies: Bool = true, probe: RemotesProbe = RemotesProbe(),
    directDocument: String = hiddenDocument, snippet: String = snippetDocument
  ) async throws -> ScriptedPromptFixture {
    let cwd = makeResolvedDirectory(label: "\(label)-\(name)-repo")
    let rules = cwd.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    try """
    ---
    commands: [vault read text]
    ---
    Never read the text of a file.

    """.write(
      to: rules.appendingPathComponent("no-text-read.md"), atomically: true, encoding: .utf8)
    let arguments = String(
      decoding: try JSONSerialization.data(withJSONObject: ["query": directDocument]),
      as: UTF8.self)
    let script: [ScriptedPassStep] = [
      .onPrompt(
        containing: ScriptedRuleJudge.marker,
        play: ScriptedRuleJudge.steps(
          matches: ruleApplies, mostRules: BuiltInRules.rules.count + 1)),
      .onPrompt(
        containing: directPrompt,
        play: [.toolCall(name: VaultEndpoint.endpointName, argumentsJSON: arguments), .endPass]),
      .onPrompt(
        containing: snippetPrompt,
        play: [
          try ScriptedPromptFixture.makeRunCodeCall(
            code: "return await tools.graphql('\(snippet)');"),
          .endPass,
        ]),
      .textDelta("done"), .endPass,
    ]
    return try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: script), label: "\(label)-\(name)",
      workingDirectory: cwd,
      hostTools: [GraphQLTool(description: "Reads the vault.", endpoint: VaultEndpoint())],
      sessionToolFactories: [RemotesTestGroup.sessionToolFactory(probe: probe)],
      ruleJudgeModel: nil)
  }
}

/// One file of the vault. Its field `text` is the marked field.
private struct VaultFile: Codable, Sendable {
  /// The text that no test must see.
  static let secretText = "the-hidden-text-of-the-vault"

  /// The id of the file.
  let id: String

  /// The text of the file.
  let text: String
}

/// One note of the vault. Its field `text` has no mark.
private struct VaultNote: Codable, Sendable {
  /// The id of the note.
  let id: String

  /// The text of the note.
  let text: String
}

/// One folder of the vault.
private struct VaultFolder: Codable, Sendable {
  /// The file of the folder.
  let file: VaultFile

  /// The note of the folder.
  let note: VaultNote
}

/// The arguments of `Query.folder`.
private struct VaultFolderArguments: Codable, Sendable {
  /// The name of the folder.
  let name: String
}

/// The context of one call of the vault.
private struct VaultContext: GraphQLRunContext {
  /// The warnings of the call.
  let warnings = ResponseWarnings()
}

/// The resolver of the vault.
private struct VaultResolver: Sendable {
  /// Resolves `Query.folder`.
  func folder(context _: VaultContext, arguments _: VaultFolderArguments) -> VaultFolder {
    VaultFolder(
      file: VaultFile(id: "file", text: VaultFile.secretText),
      note: VaultNote(id: "note", text: "a note"))
  }
}

/// The Graphiti engine of the vault.
private struct VaultAPI: API {
  /// The root resolver.
  let resolver = VaultResolver()

  /// The schema.
  let schema: Schema<VaultResolver, VaultContext>

  /// Builds the engine.
  ///
  /// - Throws: An error of the schema builder.
  init() throws {
    schema = try SchemaBuilder(VaultResolver.self, VaultContext.self)
      .add {
        Type(VaultFile.self, as: "File") {
          Field("id", at: \.id)
          Field("text", at: \.text)
        }
        Type(VaultNote.self, as: "Note") {
          Field("id", at: \.id)
          Field("text", at: \.text)
        }
        Type(VaultFolder.self, as: "Folder") {
          Field("file", at: \.file)
          Field("note", at: \.note)
        }
      }
      .addQuery {
        Field("folder", at: VaultResolver.folder) {
          Argument("name", at: \.name)
        }
      }
      .build()
  }
}

/// The endpoint of the vault. Only a person can select `File.text`, and the
/// rule gate checks it as the operation `read text`.
private struct VaultEndpoint: GraphQLEndpoint {
  /// The name of the endpoint and of its tool.
  static let endpointName = "vault"

  let name = VaultEndpoint.endpointName

  let version = "1"

  let scope = GraphQLEndpointScope.server

  var fieldMarks: GraphQLFieldMarks {
    GraphQLFieldMarks([
      "File.text": GraphQLFieldMark(
        operation: GraphQLFieldOperation(
          tool: Self.endpointName,
          descriptor: OperationDescriptor(
            verb: "read", noun: "text", opString: "read text", description: "Read a text.",
            parameters: [], isReadOnly: true, facts: [.read])),
        parentOnly: false, personOnly: true)
    ])
  }

  var schema: String {
    (try? VaultAPI().sdl) ?? ""
  }

  /// Runs one document.
  func execute(
    query: String, variables: [String: Map], operationName: String?, viewer _: GraphQLViewer?
  ) async throws -> String {
    try await VaultAPI().respond(
      to: query, variables: variables, operationName: operationName, context: VaultContext())
  }

  /// The vault has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}

/// An endpoint whose name rewrite moves a root field that its root does not
/// have into the container `board`, as the `kanban` endpoint does.
private struct MovingEndpoint: GraphQLEndpoint {
  let name = "moving"

  let version = "1"

  let scope = GraphQLEndpointScope.server

  /// The start of the response key of the container that the rewrite adds.
  var keyPrefix = "moved"

  let schema =
    "type Query { board: Board } type Board { name: String tasks: Page } "
    + "type Page { nextCursor: String }"

  var nameRules: GraphQLNameRules {
    var rules = GraphQLNameRules.standard
    rules.rootContainer = GraphQLRootContainer(field: "board", responseKeyPrefix: keyPrefix)
    return rules
  }

  /// The endpoint runs no document.
  func execute(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> String {
    "{}"
  }

  /// The endpoint has no subscription.
  func subscribe(
    query _: String, variables _: [String: Map], operationName _: String?, viewer _: GraphQLViewer?
  ) async throws -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { $0.finish() }
  }
}
