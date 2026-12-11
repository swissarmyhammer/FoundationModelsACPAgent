import FoundationModels
import FoundationModelsExtras
import GraphQL

/// The refusal of a GraphQL document in which one response key can name two
/// different fields.
///
/// The engine of Extras does not do the "overlapping fields can be merged"
/// validation of GraphQL. It runs one field for a response key, with the
/// selections of each field of that key, while `GraphQLGate` reads each field
/// with its own selections. So in `{ folder { y: file { id } y: note { text } } }`
/// the engine runs `File.text`, the gate reads `Note.text`, and a marked field
/// runs with no rule check, also a field that only a person can select. Until
/// the dependency refuses such a document, the agent refuses it, before each
/// gate and each run of a document of a model or of a client:
///
/// - a model call of a GraphQL tool (``RuleGateHook``);
/// - a `tools.graphql` call inside a snippet
///   (``RuleGateWork/innerCallCheck(gate:lookup:runShell:)``);
/// - a call of the `settings` tool, also inside a snippet
///   (``SettingsTool/call(arguments:)``);
/// - a call of the GraphQL tunnel, `execute` and `subscribe`
///   (``RoutedACPAgent/passGate(_:on:viewer:)``).
///
/// The check fails closed. It expands each fragment, whatever its type
/// condition: two fields of one response key must be one field with the same
/// arguments, also on two types that no object has together.
///
/// The name rewrite of an endpoint runs after this check, and it can move a
/// root field into a container field under a key that it makes
/// (`_<name>Root<number>`). So the check refuses an alias of that form, and,
/// when the caller names the endpoint, it also reads the document as the
/// endpoint rewrites it.
///
/// The time of the check grows as a polynomial of the size of the document:
/// it compares pairs of selection sets, each pair one time, as the rule
/// "overlapping fields can be merged" of the GraphQL specification does. A
/// walk of each merged level would grow exponentially with the fragments.
enum OverlappingFields {
  /// The code of a document in which one response key names two fields.
  static let overlapCode = "OVERLAPPING_FIELDS"

  /// The code of a document that the check cannot read: it does not parse,
  /// or its fragments do not make a tree.
  static let unreadableCode = "UNREADABLE_DOCUMENT"

  /// The code of a document with an alias of the form that the name rewrite
  /// of an endpoint makes.
  static let reservedAliasCode = "RESERVED_ALIAS"

  /// The text of ``reservedAliasCode``. It holds no part of the document.
  private static let reservedAliasMessage =
    "An alias of the form _<name>Root<number> is reserved for the name rewrite of an endpoint. The "
    + "document did not run. Give each field its own alias of a different form."

  /// The text of ``overlapCode``. It holds no part of the document.
  private static let overlapMessage =
    "In one selection set, one response key (an alias or a field name) names two different fields, "
    + "or one field with different arguments. The document did not run. Give each field its own alias."

  /// The text of ``unreadableCode``. It holds no part of the document.
  private static let unreadableMessage =
    "The document cannot be checked, so it did not run: it does not parse, it names a fragment that "
    + "it does not define one time, or its fragments make a cycle. Correct the document, and give "
    + "each field its own alias."

  /// A schema with no name that a document can mean, for the repair of
  /// ``parsed(_:)``.
  private static let repairSchema = "type Query { overlappingFieldsRepairOnly: Boolean }"

  /// The refusal of a document.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - endpoint: The endpoint that runs the document, or `nil` when the
  ///     caller does not have it (the composed endpoint of the `graphql`
  ///     tool). With an endpoint, the document is also read as the name
  ///     rewrite of the endpoint gives it.
  ///   - onComparison: Runs before each comparison of two selection sets.
  ///     `false` stops the check, which then refuses the document. A test
  ///     counts the work with it. The default lets each comparison run.
  /// - Returns: The refusal, or `nil` when the document can run.
  static func refusal(
    of query: String, on endpoint: (any GraphQLEndpoint)? = nil,
    onComparison: () -> Bool = { true }
  ) -> GraphQLFieldDenial? {
    guard let document = parsed(query),
      let written = reading(of: document, onComparison: onComparison)
    else {
      return unreadable
    }
    if written.overlaps {
      return overlap
    }
    if written.usesReservedAlias {
      return GraphQLFieldDenial(code: reservedAliasCode, message: reservedAliasMessage)
    }
    guard let endpoint else {
      return nil
    }
    guard let schema = try? buildSchema(source: endpoint.schema),
      let rewritten = try? DocumentRewriter(for: schema, rules: endpoint.nameRules)
        .rewrittenDocument(from: query),
      let run = try? parse(source: rewritten.text),
      let reading = reading(of: run, onComparison: onComparison)
    else {
      return unreadable
    }
    return reading.overlaps ? overlap : nil
  }

  /// What the walk of one document finds.
  ///
  /// - Parameters:
  ///   - document: The document.
  ///   - onComparison: See ``refusal(of:on:onComparison:)``.
  /// - Returns: The findings, or `nil` when the fragments of the document
  ///   do not make a tree.
  private static func reading(of document: Document, onComparison: () -> Bool)
    -> (overlaps: Bool, usesReservedAlias: Bool)?
  {
    guard let fragments = fragments(of: document), isTree(fragments, with: document) else {
      return nil
    }
    return withoutActuallyEscaping(onComparison) { onComparison in
      var walk = Walk(fragments: fragments, onComparison: onComparison)
      let overlaps = document.definitions
        .compactMap { $0 as? OperationDefinition }
        .contains { walk.conflicts($0.selectionSet, $0.selectionSet) }
      return (overlaps, walk.usesReservedAlias)
    }
  }

  /// The refusal of a model call of `tool`, when `tool` takes a GraphQL
  /// document: each tool whose arguments are `GraphQLArguments`, for example
  /// `graphql` and a `GraphQLTool`.
  ///
  /// - Parameters:
  ///   - tool: The tool of the call.
  ///   - argumentsJSON: The arguments of the call, as JSON text.
  /// - Returns: The refusal, or `nil` for a tool that takes no document and
  ///   for a document that can run. Arguments with no document are refused.
  static func refusal(ofCallOf tool: any Tool, argumentsJSON: String) -> GraphQLFieldDenial? {
    guard takesDocument(tool) else {
      return nil
    }
    let endpoint = (tool as? any GraphQLEndpointTool)?.graphQLEndpoints.first
    return refusal(inArguments: argumentsJSON, on: endpoint)
  }

  /// The refusal of the document in the arguments of a GraphQL call.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments, as JSON text, with the document at
  ///     `query`.
  ///   - endpoint: The endpoint that runs the document, or `nil`.
  /// - Returns: The refusal, or `nil` when the document can run.
  static func refusal(inArguments argumentsJSON: String, on endpoint: (any GraphQLEndpoint)? = nil)
    -> GraphQLFieldDenial?
  {
    guard
      let arguments = try? GraphQLArguments(GeneratedContent(json: argumentsJSON))
    else {
      return unreadable
    }
    return refusal(of: arguments.query, on: endpoint)
  }

  /// The refusal of a document with two fields under one key.
  private static var overlap: GraphQLFieldDenial {
    GraphQLFieldDenial(code: overlapCode, message: overlapMessage)
  }

  /// The refusal of a document that the check cannot read.
  private static var unreadable: GraphQLFieldDenial {
    GraphQLFieldDenial(code: unreadableCode, message: unreadableMessage)
  }

  /// `true` when the arguments of `tool` are `GraphQLArguments`.
  ///
  /// - Parameter tool: The tool.
  /// - Returns: `true` for a tool that takes a GraphQL document.
  private static func takesDocument<T: Tool>(_ tool: T) -> Bool {
    T.Arguments.self == GraphQLArguments.self
  }

  /// The document of a text, as the engine reads it. The engine repairs a raw
  /// line break in a quoted string before it parses, so a text that does not
  /// parse is parsed again after the same repair of Extras.
  ///
  /// - Parameter query: The text.
  /// - Returns: The document, or `nil` when the text does not parse.
  private static func parsed(_ query: String) -> Document? {
    if let document = try? parse(source: query) {
      return document
    }
    guard let schema = try? buildSchema(source: repairSchema),
      let repaired = try? DocumentRewriter(for: schema).rewrittenDocument(from: query)
    else {
      return nil
    }
    return try? parse(source: repaired.text)
  }

  /// The fragments of a document, by name.
  ///
  /// - Parameter document: The document.
  /// - Returns: The fragments, or `nil` when two fragments have one name.
  private static func fragments(of document: Document) -> [String: FragmentDefinition]? {
    var fragments: [String: FragmentDefinition] = [:]
    for definition in document.definitions {
      guard let fragment = definition as? FragmentDefinition else {
        continue
      }
      guard fragments.updateValue(fragment, forKey: fragment.name.value) == nil else {
        return nil
      }
    }
    return fragments
  }

  /// `true` when each fragment spread of the document names a fragment, and
  /// no fragment spreads itself, directly or through other fragments.
  ///
  /// - Parameters:
  ///   - fragments: The fragments of the document, by name.
  ///   - document: The document.
  /// - Returns: `true` when each expansion of a spread ends.
  private static func isTree(_ fragments: [String: FragmentDefinition], with document: Document)
    -> Bool
  {
    var ended: Set<String> = []
    var open: Set<String> = []
    func ends(_ set: SelectionSet) -> Bool {
      set.selections.allSatisfy { selection in
        switch selection {
        case let field as Field:
          return field.selectionSet.map(ends) ?? true
        case let inline as InlineFragment:
          return ends(inline.selectionSet)
        case let spread as FragmentSpread:
          return ends(fragmentNamed: spread.name.value)
        default:
          return false
        }
      }
    }
    func ends(fragmentNamed name: String) -> Bool {
      if ended.contains(name) {
        return true
      }
      guard let fragment = fragments[name], open.insert(name).inserted,
        ends(fragment.selectionSet)
      else {
        return false
      }
      open.remove(name)
      ended.insert(name)
      return true
    }
    return fragments.keys.allSatisfy(ends(fragmentNamed:))
      && document.definitions
        .compactMap { $0 as? OperationDefinition }
        .allSatisfy { ends($0.selectionSet) }
  }

  /// The comparison of the selection sets of one document.
  ///
  /// Two selection sets conflict when a field of one and a field of the
  /// other, each with its fragments expanded, have one response key and are
  /// not one field with the same arguments, or have selection sets that
  /// conflict. A selection set compared with itself finds each conflict of
  /// the level that it makes and of each level below it.
  private struct Walk {
    /// The fragments of the document, by name. Each spread names one of
    /// them, and they have no cycle (``isTree(_:with:)``).
    let fragments: [String: FragmentDefinition]

    /// Runs before each comparison; `false` stops the walk.
    let onComparison: () -> Bool

    /// `true` when a compared selection set has an alias of the form of the
    /// name rewrite.
    private(set) var usesReservedAlias = false

    /// The pairs of selection sets that the walk compared, or compares now.
    private var compared: Set<Pair> = []

    /// What each selection set holds, read one time.
    private var blocks: [ObjectIdentifier: Block] = [:]

    /// A number for each identity of a field (its name and its arguments),
    /// so that a comparison does not read the texts again.
    private var identities: [[String]: Int] = [:]

    /// Makes the walk of a document.
    ///
    /// - Parameters:
    ///   - fragments: The fragments of the document, by name.
    ///   - onComparison: Runs before each comparison.
    init(fragments: [String: FragmentDefinition], onComparison: @escaping () -> Bool) {
      self.fragments = fragments
      self.onComparison = onComparison
    }

    /// `true` when two selection sets conflict, or when ``onComparison``
    /// stops the walk. A pair that the walk compared before gives `false`:
    /// its first comparison gives its answer.
    ///
    /// - Parameters:
    ///   - first: One selection set.
    ///   - second: The other selection set, or the same one.
    /// - Returns: `true` for a conflict.
    mutating func conflicts(_ first: SelectionSet, _ second: SelectionSet) -> Bool {
      guard compared.insert(Pair(first, second)).inserted else {
        return false
      }
      guard onComparison() else {
        return true
      }
      let one = block(of: first)
      let other = block(of: second)
      for (key, fields) in one.fields {
        for field in fields {
          for match in other.fields[key] ?? [] {
            if field.identity != match.identity {
              return true
            }
            if let below = field.below, let matchBelow = match.below,
              conflicts(below, matchBelow)
            {
              return true
            }
          }
        }
      }
      for name in one.spreads {
        if let fragment = fragments[name], conflicts(fragment.selectionSet, second) {
          return true
        }
      }
      for name in other.spreads {
        if let fragment = fragments[name], conflicts(first, fragment.selectionSet) {
          return true
        }
      }
      return false
    }

    /// The fields of a selection set, with those of its inline fragments, by
    /// response key, and the names of the fragments that it spreads.
    ///
    /// - Parameter set: The selection set.
    /// - Returns: What it holds.
    private mutating func block(of set: SelectionSet) -> Block {
      if let block = blocks[ObjectIdentifier(set)] {
        return block
      }
      var block = Block()
      var unread = [set]
      while let next = unread.popLast() {
        for selection in next.selections {
          switch selection {
          case let field as Field:
            let key = (field.alias ?? field.name).value
            if field.alias != nil, isReserved(key) {
              usesReservedAlias = true
            }
            block.fields[key, default: []].insert(
              Entry(identity: number(of: field), below: field.selectionSet))
          case let inline as InlineFragment:
            unread.append(inline.selectionSet)
          case let spread as FragmentSpread:
            block.spreads.insert(spread.name.value)
          default:
            break
          }
        }
      }
      blocks[ObjectIdentifier(set)] = block
      return block
    }

    /// `true` for an alias of the form `_<name>Root<number>`, the form of the
    /// key of a container field that the name rewrite adds.
    ///
    /// - Parameter alias: The alias.
    /// - Returns: `true` for the reserved form.
    private func isReserved(_ alias: String) -> Bool {
      alias.wholeMatch(of: /_.*Root[0-9]+/) != nil
    }

    /// The number of the identity of a field: its name and its arguments, in
    /// the order of their names.
    ///
    /// - Parameter field: The field.
    /// - Returns: The number. Two fields have one number when they ask the
    ///   same thing.
    private mutating func number(of field: Field) -> Int {
      let identity =
        [field.name.value]
        + field.arguments
        .map { "\($0.name.value): \(GraphQL.print(ast: $0.value))" }
        .sorted()
      if let number = identities[identity] {
        return number
      }
      identities[identity] = identities.count
      return identities.count - 1
    }
  }

  /// What one selection set holds.
  private struct Block {
    /// The fields by response key. Equal fields are there one time.
    var fields: [String: Set<Entry>] = [:]

    /// The names of the fragments that it spreads.
    var spreads: Set<String> = []
  }

  /// One field of a ``Block``.
  private struct Entry: Hashable {
    /// The number of the name and the arguments of the field.
    let identity: Int

    /// The selection set of the field, or `nil`.
    let below: SelectionSet?

    static func == (left: Entry, right: Entry) -> Bool {
      left.identity == right.identity && left.below === right.below
    }

    func hash(into hasher: inout Hasher) {
      hasher.combine(identity)
      hasher.combine(below.map(ObjectIdentifier.init))
    }
  }

  /// Two selection sets, in no order.
  private struct Pair: Hashable {
    /// The two sets.
    let sets: Set<ObjectIdentifier>

    /// Makes the pair of two selection sets.
    ///
    /// - Parameters:
    ///   - first: One selection set.
    ///   - second: The other one, or the same one.
    init(_ first: SelectionSet, _ second: SelectionSet) {
      sets = [ObjectIdentifier(first), ObjectIdentifier(second)]
    }
  }
}
