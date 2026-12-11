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
/// condition, because it does not read the schema.
enum OverlappingFields {
  /// The code of a document in which one response key names two fields.
  static let overlapCode = "OVERLAPPING_FIELDS"

  /// The code of a document that the check cannot read: it does not parse,
  /// or its fragments do not make a tree.
  static let unreadableCode = "UNREADABLE_DOCUMENT"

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
  /// - Parameter query: The document.
  /// - Returns: The refusal, or `nil` when each response key of each
  ///   selection set names one field.
  static func refusal(of query: String) -> GraphQLFieldDenial? {
    guard let document = parsed(query), let fragments = fragments(of: document),
      isTree(fragments, with: document)
    else {
      return unreadable
    }
    var walk = Walk(fragments: fragments)
    let overlaps = document.definitions
      .compactMap { $0 as? OperationDefinition }
      .contains { walk.overlaps([$0.selectionSet]) }
    return overlaps ? GraphQLFieldDenial(code: overlapCode, message: overlapMessage) : nil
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
    takesDocument(tool) ? refusal(inArguments: argumentsJSON) : nil
  }

  /// The refusal of the document in the arguments of a GraphQL call.
  ///
  /// - Parameter argumentsJSON: The arguments, as JSON text, with the
  ///   document at `query`.
  /// - Returns: The refusal, or `nil` when the document can run.
  static func refusal(inArguments argumentsJSON: String) -> GraphQLFieldDenial? {
    guard
      let arguments = try? GraphQLArguments(GeneratedContent(json: argumentsJSON))
    else {
      return unreadable
    }
    return refusal(of: arguments.query)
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

  /// The walk of the levels of one document.
  private struct Walk {
    /// The fragments of the document, by name. Each spread names one of
    /// them, and they have no cycle (``isTree(_:with:)``).
    let fragments: [String: FragmentDefinition]

    /// The levels that the walk read, each as the places of its selection
    /// sets in the text. Fragments can lead to one level many times.
    private var readLevels: Set<[Int]> = []

    /// Makes the walk of a document.
    ///
    /// - Parameter fragments: The fragments of the document, by name.
    init(fragments: [String: FragmentDefinition]) {
      self.fragments = fragments
    }

    /// `true` when one response key of a level, or of a level below it,
    /// names two fields. A level is the selections of some selection sets
    /// that the engine merges.
    ///
    /// - Parameter sets: The selection sets of the level.
    /// - Returns: `true` for an overlap.
    mutating func overlaps(_ sets: [SelectionSet]) -> Bool {
      let places = sets.compactMap { $0.loc?.start }
      if places.count == sets.count, !readLevels.insert(places.sorted()).inserted {
        return false
      }
      return fieldsByResponseKey(of: sets).values.contains { fields in
        if Set(fields.map(identity(of:))).count > 1 {
          return true
        }
        let below = fields.compactMap(\.selectionSet)
        return !below.isEmpty && overlaps(below)
      }
    }

    /// The fields of a level by response key, with each fragment expanded.
    ///
    /// - Parameter sets: The selection sets of the level.
    /// - Returns: The fields of each response key.
    private func fieldsByResponseKey(of sets: [SelectionSet]) -> [String: [Field]] {
      var fields: [String: [Field]] = [:]
      var spread: Set<String> = []
      var unread = sets
      while let set = unread.popLast() {
        for selection in set.selections {
          switch selection {
          case let field as Field:
            fields[(field.alias ?? field.name).value, default: []].append(field)
          case let inline as InlineFragment:
            unread.append(inline.selectionSet)
          case let named as FragmentSpread:
            if spread.insert(named.name.value).inserted,
              let fragment = fragments[named.name.value]
            {
              unread.append(fragment.selectionSet)
            }
          default:
            break
          }
        }
      }
      return fields
    }

    /// What a field asks: its name and its arguments, in the order of their
    /// names.
    ///
    /// - Parameter field: The field.
    /// - Returns: The parts of the identity.
    private func identity(of field: Field) -> [String] {
      [field.name.value]
        + field.arguments
        .map { "\($0.name.value): \(GraphQL.print(ast: $0.value))" }
        .sorted()
    }
  }
}
