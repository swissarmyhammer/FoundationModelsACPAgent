import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentKanban
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsKanban
import FoundationModelsMultitool
import FoundationModelsRules
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A deny rule of a person on an operation refuses EACH field of `sah` that runs that operation
/// (card ^4gj3a0j; the rule gate fails closed).
///
/// The test reads the composed schema at run time and walks each field that has an operation in
/// its mark: the fields of each group, the feeds, and each marked field below them. So a new field
/// is in the test with no change of the test.
///
/// The session has one project rule for each operation: its `commands` hint names the operation,
/// and its `actions` are each fact, so a rule also sees a field that only reads. The judge is the
/// scripted flash slot of the stub profile, which says that each candidate rule applies. Each call
/// is the call of a person, on the gate of the session, with no store bound: a field that the gate
/// does not refuse gets `STORE_NOT_BOUND` and changes nothing.
@Suite(.closesHarnesses) struct GateEveryMarkedFieldTests {
  /// The prefix of the folders of the fixture.
  private static let label = "GateEveryMarkedFieldTests"

  /// Each marked field is refused by the rule of its operation. The one exception is a change of a
  /// rule: Rules gives it only the fixed checks and no judge, so that a wrong rule cannot deny its
  /// own removal (a decision of the user).
  @Test func aDenyRuleOfAPersonRefusesEachMarkedFieldOfSah() async throws {
    let factories = [try KanbanOperationTool.sessionToolFactory]
    let operations = Self.operations(
      of: try StartComposition(toolMode: .open, factories: factories).groups)
    let cwd = makeResolvedDirectory(label: "\(Self.label)-repo")
    try Self.writeDenyRules(for: operations, in: cwd)
    let judge = ScriptedRuleJudge.step(matches: true, testRules: operations.count)
    let fixture = try await ScriptedPromptFixture.make(
      loader: makeHookLayeredModelLoader(script: [judge, .endPass]), label: Self.label,
      workingDirectory: cwd, sessionToolFactories: factories, ruleJudgeModel: nil)
    let agent = fixture.harness.agent
    let composition = await agent.startComposition
    let fields = try MarkedField.all(
      of: try buildSchema(source: composition.endpoint.schema), groups: composition.groups)
    let endpoint = await agent.startEndpoint(of: fixture.sessionId)

    var allowed: [String] = []
    for field in fields {
      let reply = try await field.run(on: endpoint)
      let rules = field.operations.compactMap { operations.firstIndex(of: $0) }
        .map { "\"project:\(Self.ruleName($0))\"" }
      if reply.codes != [RuleDeniedError.errorCode] || !rules.contains(where: reply.text.contains) {
        allowed.append("\(field.coordinate): \(reply.codes)")
      }
    }
    await fixture.close()

    let ruleEdits = fields.filter(\.isRuleEdit).map { "\($0.coordinate)" }
    #expect(!ruleEdits.isEmpty)
    #expect(Set(fields.map(\.group)) == Set(composition.groups.map(\.name)))
    #expect(
      allowed.map { String($0.prefix { $0 != ":" }) }.sorted() == ruleEdits.sorted(),
      "\(allowed.joined(separator: "\n"))")
  }

  /// Each operation that a mark of a group names, as the words of a `commands` hint
  /// (`<tool> <op>`), sorted.
  ///
  /// - Parameter groups: The groups.
  /// - Returns: The operations.
  private static func operations(of groups: [GraphQLCatalogGroup]) -> [String] {
    let all = groups.flatMap { group in
      group.fieldMarks.coordinates.flatMap { group.fieldMarks[$0]?.operations ?? [] }
    }
    return Set(all.map { "\($0.tool) \($0.op)" }).sorted()
  }

  /// The name of the rule of the operation at `index`.
  private static func ruleName(_ index: Int) -> String {
    "deny-operation-\(index)"
  }

  /// Writes one deny rule for each operation into the project layer of a folder.
  ///
  /// - Parameters:
  ///   - operations: The operations, as the words of a `commands` hint.
  ///   - folder: The working folder.
  /// - Throws: The error of a write.
  private static func writeDenyRules(for operations: [String], in folder: URL) throws {
    let rules = folder.appendingPathComponent(".agents/rules", isDirectory: true)
    try FileManager.default.createDirectory(at: rules, withIntermediateDirectories: true)
    let actions = ActionFact.allCases.map(\.rawValue).joined(separator: ", ")
    for (index, operation) in operations.enumerated() {
      try """
      ---
      actions: [\(actions)]
      commands:
        - \(operation)
      ---
      Never run this operation.

      """.write(
        to: rules.appendingPathComponent("\(ruleName(index)).md"), atomically: true,
        encoding: .utf8)
    }
  }
}

/// One field of the composed schema of `sah` whose mark names an operation.
private struct MarkedField {
  /// The name of the group.
  let group: String

  /// The kind of the root field of the document.
  let kind: GraphQLRootKind

  /// The path of the field in `sah`, for example `mutation.skills.trash`.
  let coordinate: String

  /// The document that selects the field, with a value for each required argument.
  let document: String

  /// The operations of the mark, each as `<tool> <op>`.
  let operations: [String]

  /// `true` for a change of a rule: a mutation of the group `rules`.
  var isRuleEdit: Bool {
    group == RulesGraph.endpointName && kind == .mutation
  }

  /// Runs the document of the field on the endpoint, as a person.
  ///
  /// - Parameter endpoint: The endpoint `sah` with the session and the gate of the call.
  /// - Returns: The reply, or the first reply of a feed.
  /// - Throws: A fault that is not a GraphQL error.
  func run(on endpoint: ComposedGraphQLEndpoint) async throws -> GraphQLReply {
    guard kind == .subscription else {
      return try GraphQLReply(
        try await endpoint.execute(
          query: document, variables: [:], operationName: nil, viewer: PersonViewer.device))
    }
    var events = try await endpoint.subscribe(
      query: document, variables: [:], operationName: nil, viewer: PersonViewer.device
    ).makeAsyncIterator()
    return try GraphQLReply(try #require(try await events.next()))
  }

  /// Each marked field of the composed schema: each field of each group in `Query` and in
  /// `Mutation`, each feed of `Subscription`, and each marked field below one of them.
  ///
  /// - Parameters:
  ///   - schema: The composed schema.
  ///   - groups: The groups of the schema, whose marks and field names the walk reads.
  /// - Returns: The fields.
  /// - Throws: An error of the schema, or a failed requirement for a field of the schema that no
  ///   group gives.
  static func all(of schema: GraphQLSchema, groups: [GraphQLCatalogGroup]) throws -> [MarkedField] {
    var walk = Walk()
    let roots: [(GraphQLRootKind, GraphQLObjectType?)] = [
      (.query, schema.queryType), (.mutation, schema.mutationType),
    ]
    for (kind, root) in roots {
      for group in groups {
        guard let selection = try root?.fields()[group.name],
          let type = getNamedType(type: selection.type) as? GraphQLObjectType
        else {
          continue
        }
        let names =
          kind == .query
          ? group.standardFields.query.merging(group.extraFields.query) { first, _ in first }
          : group.standardFields.mutation.merging(group.extraFields.mutation) { first, _ in first }
        for (name, field) in try type.fields() {
          let endpointName = try #require(names[name], "\(group.name).\(name)")
          try walk.visit(
            name, field, markedAt: "\(kind == .query ? "Query" : "Mutation").\(endpointName)",
            of: group, kind: kind, path: [group.name], selections: [group.name])
        }
      }
    }
    for (name, field) in try schema.subscriptionType?.fields() ?? [:] {
      let group = try #require(groups.first { $0.feeds[name] != nil }, "\(name)")
      let endpointName = try #require(group.feeds[name])
      try walk.visit(
        name, field, markedAt: "Subscription.\(endpointName)", of: group, kind: .subscription,
        path: [], selections: [])
    }
    return walk.fields
  }

  /// The walk of the fields below the root fields.
  private struct Walk {
    /// The marked fields that the walk found.
    var fields: [MarkedField] = []

    /// The fields below a root field that the walk went through, each as
    /// `<group> <kind> <Type>.<field>`, so that it ends.
    private var visited: Set<String> = []

    /// Visits one field and each field below it.
    ///
    /// - Parameters:
    ///   - name: The name of the field.
    ///   - field: The field.
    ///   - mark: The coordinate of the field in the endpoint of its group, where its mark is.
    ///   - group: The group.
    ///   - kind: The kind of the root field of the document.
    ///   - path: The names of the fields above the field.
    ///   - selections: The text of each selection above the field.
    /// - Throws: An error of the schema.
    mutating func visit(
      _ name: String, _ field: GraphQLField, markedAt mark: String, of group: GraphQLCatalogGroup,
      kind: GraphQLRootKind, path: [String], selections: [String]
    ) throws {
      let path = path + [name]
      let own = try Self.selection(of: name, field)
      let selections = selections + [own]
      let type = getNamedType(type: field.type)
      if let operations = group.fieldMarks[mark]?.operations, !operations.isEmpty {
        let isLeaf = type is GraphQLScalarType || type is GraphQLEnumType
        let leaf = own + (isLeaf ? "" : " { __typename }")
        let text = selections.dropLast().reversed().reduce(leaf) { inner, selection in
          "\(selection) { \(inner) }"
        }
        fields.append(
          MarkedField(
            group: group.name, kind: kind,
            coordinate: "\(kind.rawValue).\(path.joined(separator: "."))",
            document: "\(kind.rawValue) { \(text) }",
            operations: operations.map { "\($0.tool) \($0.op)" }))
      }
      guard let object = type as? GraphQLObjectType else {
        return
      }
      for (name, nested) in try object.fields() {
        guard visited.insert("\(group.name) \(kind.rawValue) \(object.name).\(name)").inserted
        else {
          continue
        }
        try visit(
          name, nested, markedAt: "\(object.name).\(name)", of: group, kind: kind, path: path,
          selections: selections)
      }
    }

    /// The text that selects a field: its name, with a value for each required argument.
    ///
    /// - Parameters:
    ///   - name: The name of the field.
    ///   - field: The field.
    /// - Returns: The text.
    /// - Throws: An error of the schema.
    private static func selection(of name: String, _ field: GraphQLField) throws -> String {
      let arguments = try field.args
        .filter { $0.value.type is GraphQLNonNull && $0.value.defaultValue == nil }
        .sorted { $0.key < $1.key }
        .map { "\($0.key): \(try literal(of: $0.value.type))" }
      return arguments.isEmpty ? name : "\(name)(\(arguments.joined(separator: ", ")))"
    }

    /// `true` for a scalar that is not a scalar of the GraphQL spec, also in a list.
    ///
    /// - Parameter type: The type of an `input` field.
    /// - Returns: Whether the named type is a custom scalar.
    private static func isCustomScalar(_ type: any GraphQLType) -> Bool {
      guard let scalar = getNamedType(type: type) as? GraphQLScalarType else {
        return false
      }
      let specScalars = [GraphQLString, GraphQLInt, GraphQLFloat, GraphQLBoolean, GraphQLID]
      return !specScalars.contains { $0.name == scalar.name }
    }

    /// A value of a type, as the text of a document.
    ///
    /// - Parameter type: The type of an argument or of an `input` field.
    /// - Returns: The text.
    /// - Throws: An error of the schema.
    private static func literal(of type: any GraphQLType) throws -> String {
      switch type {
      case let required as GraphQLNonNull:
        return try literal(of: required.ofType)
      case let list as GraphQLList:
        return "[\(try literal(of: list.ofType))]"
      case let values as GraphQLEnumType:
        return try #require(values.values.first).name
      case let input as GraphQLInputObjectType:
        // An optional input of a custom scalar gets a value too: with none, the gate refuses the
        // call before the rule check (card ^yw97563).
        let required = try input.fields()
          .filter {
            ($0.value.type is GraphQLNonNull && $0.value.defaultValue == nil)
              || isCustomScalar($0.value.type)
          }
          .sorted { $0.key < $1.key }
          .map { "\($0.key): \(try literal(of: $0.value.type))" }
        return "{\(required.joined(separator: ", "))}"
      default:
        switch (type as? GraphQLScalarType)?.name {
        case "Int": return "1"
        case "Float": return "1.5"
        case "Boolean": return "true"
        case "DateTime": return "\"2026-01-01T00:00:00.000Z\""
        default: return "\"x\""
        }
      }
    }
  }
}
