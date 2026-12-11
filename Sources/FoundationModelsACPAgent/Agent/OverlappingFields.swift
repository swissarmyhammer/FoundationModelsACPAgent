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
/// Selection sets with the same content are one set, so a repeated text adds
/// no comparison, and no step of the check calls itself, so a deep document
/// does not use the stack.
///
/// A polynomial of a large document is still much work, so the check refuses
/// a document over a limit of ``GraphQLDocumentLimits`` before it parses it.
///
/// It also refuses each document that the gate cannot read
/// (``GateReadableDocument``): a number out of range, an unknown argument of a
/// directive, and a wrong literal that the library does not report.
///
/// It also refuses a document in which a name does not name one operation
/// (``SelectedOperation``). Two fragments of one name make a document
/// unreadable: the engine takes the last one.
///
/// It also refuses the three inputs that end the process inside the GraphQL
/// library: a text that ends inside a string, before the parser; a document
/// with a definition of the type system, for example `schema{query:A}`,
/// because the engine force-casts it; and an empty string in a variable where
/// an enum can go (``EmptyVariableValues``).
enum OverlappingFields {
  /// The code of a document in which one response key names two fields.
  static let overlapCode = "OVERLAPPING_FIELDS"

  /// The code of a document that the check cannot read: it does not parse,
  /// a string or an escape in it does not end, it has a definition that is not
  /// an operation or a fragment, or its fragments do not make a tree.
  static let unreadableCode = "UNREADABLE_DOCUMENT"

  /// The code of a document over a parser limit.
  static let limitCode = "DOCUMENT_LIMIT"

  /// The code of a document in which a name does not name one operation: two
  /// operations have one name, or an operation with no name stands beside
  /// another one.
  static let ambiguousOperationCode = "AMBIGUOUS_OPERATION"

  /// The text of ``ambiguousOperationCode``. It holds no part of the
  /// document.
  private static let ambiguousOperationMessage =
    "Two operations of the document have one name, or an operation with no name stands beside "
    + "another one, so the document did not run. Give each operation its own name."

  /// The code of a `graphql` call whose schema the agent does not have.
  static let noSchemaCode = "GATE_HAS_NO_SCHEMA"

  /// The text of ``noSchemaCode``.
  private static let noSchemaMessage =
    "The rules do not have the schema of this graphql call, so they cannot check the document, and "
    + "it did not run."

  /// The code of a call with the empty string in a variable where an enum can
  /// go.
  static let emptyValueCode = "EMPTY_VARIABLE_VALUE"

  /// The text of ``emptyValueCode``. It holds no part of the document.
  private static let emptyValueMessage =
    "A variable has an empty string where the types do not show that a text goes, for example "
    + "for an enum. The document did not run. Leave the value out, send another value, or write "
    + "\"\" in the document."

  /// The text of ``limitCode``. It holds no part of the document.
  private static let limitMessage =
    "The document is too large to check, so it did not run: with its variables it is more than "
    + "\(GraphQLDocumentLimits.mostBytes) bytes, it has more than "
    + "\(GraphQLDocumentLimits.mostTokens) tokens, it is nested more than "
    + "\(GraphQLDocumentLimits.mostDepth) levels deep, or a value in it or in its variables is "
    + "nested more than \(GraphQLDocumentLimits.mostValueDepth) levels deep. Send smaller "
    + "documents and values."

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
    "The document cannot be checked, so it did not run: it does not parse, it has a definition that "
    + "is not an operation or a fragment, it names a fragment that it does not define one time, or "
    + "its fragments make a cycle. Correct the document, and give each field its own alias."

  /// A schema with no name that a document can mean, for the repair of
  /// ``parsed(_:)``.
  private static let repairSchema = "type Query { overlappingFieldsRepairOnly: Boolean }"

  /// The refusal of a call of a document.
  ///
  /// - Parameters:
  ///   - query: The document, as the caller wrote it.
  ///   - variables: The values of the variables of the document.
  ///   - endpoint: The endpoint that runs the document, or `nil` when the
  ///     caller does not have it. With an endpoint, the document is also read as the name
  ///     rewrite of the endpoint gives it.
  ///   - onComparison: Runs before each comparison of two selection sets.
  ///     `false` stops the check, which then refuses the document. A test
  ///     counts the work with it. The default lets each comparison run.
  /// - Returns: The refusal, or `nil` when the document can run.
  static func refusal(
    of query: String, variables: [String: Map] = [:], operationName: String? = nil,
    on endpoint: (any GraphQLEndpoint)? = nil, onComparison: () -> Bool = { true }
  ) -> GraphQLFieldDenial? {
    guard isWithinSizeLimits(variables, with: query) else {
      return overLimit
    }
    if let refusal = textRefusal(of: query) {
      return refusal
    }
    guard let document = parsed(query) else {
      return unreadable
    }
    guard SelectedOperation.namesEachOperation(of: document) else {
      return GraphQLFieldDenial(code: ambiguousOperationCode, message: ambiguousOperationMessage)
    }
    // A reserved alias is refused only in the text of the caller: the
    // rewrite itself adds such aliases.
    if let refusal = refusal(in: document, refusesReservedAlias: true, onComparison: onComparison) {
      return refusal
    }
    let schema = endpoint.flatMap { try? buildSchema(source: $0.schema) }
    if let refusal = GateReadableDocument.refusal(
      in: document, variables: variables, schema: schema)
    {
      return refusal
    }
    guard EmptyVariableValues.areOnlyTexts(variables, of: document, in: schema) else {
      return GraphQLFieldDenial(code: emptyValueCode, message: emptyValueMessage)
    }
    guard let endpoint else {
      return nil
    }
    guard let schema,
      let rewritten = try? DocumentRewriter(for: schema, rules: endpoint.nameRules)
        .rewrittenDocument(from: query, variables: variables, operationName: operationName),
      let run = try? parse(source: rewritten.text)
    else {
      return unreadable
    }
    return refusal(in: run, refusesReservedAlias: false, onComparison: onComparison)
      ?? GateReadableDocument.literalRefusal(in: run, schema: schema)
      ?? refusal(ofRewritten: rewritten, of: run, schema: schema)
  }

  /// The refusal of the values of the variables as the engine reads them: the
  /// rewrite of the names renames the fields of an `input` object and splits a
  /// list that comes as JSON text, so each check of a value reads them again.
  private static func refusal(
    ofRewritten rewritten: RewrittenDocument, of run: Document, schema: GraphQLSchema
  ) -> GraphQLFieldDenial? {
    let variables = rewritten.variables
    guard isWithinSizeLimits(variables, with: rewritten.text) else {
      return overLimit
    }
    if let refusal = GateReadableDocument.refusal(in: run, variables: variables, schema: schema) {
      return refusal
    }
    guard EmptyVariableValues.areOnlyTexts(variables, of: run, in: schema) else {
      return GraphQLFieldDenial(code: emptyValueCode, message: emptyValueMessage)
    }
    return CoercedValues.refusal(in: run, variables: variables, schema: schema)
  }

  /// The refusal of a parsed document.
  ///
  /// - Parameters:
  ///   - document: The document.
  ///   - refusesReservedAlias: `true` for the text of the caller.
  ///   - onComparison: See ``refusal(of:on:onComparison:)``.
  /// - Returns: The refusal, or `nil`.
  private static func refusal(
    in document: Document, refusesReservedAlias: Bool, onComparison: () -> Bool
  ) -> GraphQLFieldDenial? {
    let graph: SelectionGraph
    do {
      graph = try SelectionGraph(of: document)
    } catch {
      switch error {
      case .unreadable: return unreadable
      case .overLimit: return overLimit
      }
    }
    if graph.hasConflict(onComparison: onComparison) {
      return overlap
    }
    guard refusesReservedAlias, graph.usesReservedAlias else {
      return nil
    }
    return GraphQLFieldDenial(code: reservedAliasCode, message: reservedAliasMessage)
  }

  /// The refusal of a model call of `tool`, when `tool` takes a GraphQL
  /// document: each tool whose arguments are `GraphQLArguments`, for example
  /// a `GraphQLTool`. A call of the `graphql` tool, whose endpoint the tool
  /// does not give, takes ``refusal(ofGraphQLCall:on:)``.
  ///
  /// - Parameters:
  ///   - tool: The tool of the call.
  ///   - argumentsJSON: The arguments of the call, as JSON text.
  /// - Returns: The refusal, or `nil` for a tool that takes no document and
  ///   for a document that can run. Arguments with no document are refused.
  static func refusal(ofCallOf tool: any Tool, argumentsJSON: String) async -> GraphQLFieldDenial? {
    guard takesDocument(tool) else {
      return nil
    }
    let endpoint = (tool as? any GraphQLEndpointTool)?.graphQLEndpoints.first
    // The `settings` tool runs the gate itself, with the variables of
    // ``GateReadableDocument/checkWithGate``. The gate of each other tool
    // is not the agent's.
    guard !(tool is SettingsTool) else {
      return refusal(inArguments: argumentsJSON, on: endpoint)
    }
    return await refusal(inModelArguments: argumentsJSON, on: endpoint)
  }

  /// The refusal of a call of the `graphql` tool, direct or inside a
  /// snippet: the refusal of ``refusal(inModelArguments:on:)``, and, with no
  /// schema, of the call itself. Without the schema the checks of the literals
  /// and of the gate cannot run, so the call does not run (fail closed).
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments, as JSON text.
  ///   - composed: The composed endpoint that runs the document, or `nil`
  ///     when the agent does not have it.
  /// - Returns: The refusal, or `nil` when the document can run.
  static func refusal(ofGraphQLCall argumentsJSON: String, on composed: (any GraphQLEndpoint)?) async
    -> GraphQLFieldDenial?
  {
    if let refusal = await refusal(inModelArguments: argumentsJSON, on: composed) {
      return refusal
    }
    guard composed == nil else {
      return nil
    }
    return GraphQLFieldDenial(code: noSchemaCode, message: noSchemaMessage)
  }

  /// The refusal of the document in the arguments of a GraphQL call whose
  /// gate the agent does not call: the refusal of
  /// ``refusal(inArguments:on:)``, then of a variable with no value, then of
  /// a call that the gate cannot read.
  ///
  /// - Parameters:
  ///   - argumentsJSON: The arguments, as JSON text, with the document at
  ///     `query`.
  ///   - endpoint: The endpoint that runs the document, or `nil`.
  /// - Returns: The refusal, or `nil` when the document can run. Variables
  ///   that are no JSON object give `nil`: the tool refuses such a call.
  static func refusal(inModelArguments argumentsJSON: String, on endpoint: (any GraphQLEndpoint)?)
    async -> GraphQLFieldDenial?
  {
    if let refusal = refusal(inArguments: argumentsJSON, on: endpoint) {
      return refusal
    }
    guard let arguments = try? GraphQLArguments(GeneratedContent(json: argumentsJSON)) else {
      return unreadable
    }
    guard arguments.variablesError == nil else {
      return nil
    }
    if let refusal = GateReadableDocument.variableRefusal(
      of: arguments.query, variables: arguments.variables)
    {
      return refusal
    }
    guard let endpoint else {
      return nil
    }
    return await GateReadableDocument.gateRefusal(
      of: arguments.query, variables: arguments.variables,
      operationName: arguments.operationName, on: endpoint)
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
    return refusal(
      of: arguments.query, variables: arguments.variables,
      operationName: arguments.operationName, on: endpoint)
  }

  /// The refusal of a document with two fields under one key.
  private static var overlap: GraphQLFieldDenial {
    GraphQLFieldDenial(code: overlapCode, message: overlapMessage)
  }

  /// The refusal of a document over a parser limit.
  private static var overLimit: GraphQLFieldDenial {
    GraphQLFieldDenial(code: limitCode, message: limitMessage)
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
  static func parsed(_ query: String) -> Document? {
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

  /// The refusal of a text that the parser must not read: a text over a
  /// limit of ``GraphQLDocumentLimits`` (the count of its tokens, the depth of
  /// its brackets, and the depth of each value in it), because the parser
  /// calls itself for each level; or a text with a string that does not end,
  /// or with a `\u` escape with no four digits, because the lexer reads past
  /// the end of such a text and ends the process. It reads the text one time.
  ///
  /// A token is a name or a number, a string, a comment, `...`, or one other
  /// character. White space and commas are no tokens. A comment counts,
  /// because the parser keeps a token for it. It ends where the lexer of the
  /// parser ends it: at a control character other than a tab. A text that is
  /// no document can count differently, and then does not parse.
  ///
  /// Each value of a document is inside parentheses: an argument, an argument
  /// of a directive, or the default of a variable. A selection set never is.
  /// So each `[` and `{` inside parentheses is a level of a value (or of the
  /// type of a variable).
  ///
  /// - Parameter query: The text.
  /// - Returns: The refusal, or `nil` when the parser can read the text.
  private static func textRefusal(of query: String) -> GraphQLFieldDenial? {
    var text = TextScan(bytes: Array(query.utf8))
    var tokens = 0
    var depth = 0
    var parentheses = 0
    var valueDepth = 0
    while let token = text.nextToken() {
      tokens += 1
      switch token {
      case .openingParenthesis:
        depth += 1
        parentheses += 1
      case .closingParenthesis:
        depth -= 1
        parentheses -= 1
      case .opening:
        depth += 1
        valueDepth += parentheses > 0 ? 1 : 0
      case .closing:
        depth -= 1
        valueDepth -= parentheses > 0 ? 1 : 0
      case .other:
        break
      }
      if tokens > GraphQLDocumentLimits.mostTokens || depth > GraphQLDocumentLimits.mostDepth
        || valueDepth > GraphQLDocumentLimits.mostValueDepth
      {
        return overLimit
      }
    }
    return text.hasBrokenString ? unreadable : nil
  }

  /// `true` when the value of each variable is at most ``GraphQLDocumentLimits/mostValueDepth``
  /// deep, and the document with the strings and the keys of its variables is
  /// at most ``GraphQLDocumentLimits/mostBytes`` bytes.
  ///
  /// - Parameters:
  ///   - variables: The values of the variables.
  ///   - query: The document.
  /// - Returns: `true` when the call is within both limits.
  private static func isWithinSizeLimits(_ variables: [String: Map], with query: String) -> Bool {
    var bytes = query.utf8.count + byteCount(of: variables.keys)
    var unread = variables.values.map { (value: $0, depth: 0) }
    while bytes <= GraphQLDocumentLimits.mostBytes, let (value, depth) = unread.popLast() {
      let items: [Map]
      switch value {
      case .array(let array):
        items = array
      case .dictionary(let dictionary):
        bytes += byteCount(of: dictionary.keys)
        items = Array(dictionary.values)
      case .string(let text):
        bytes += text.utf8.count
        continue
      default:
        continue
      }
      guard depth < GraphQLDocumentLimits.mostValueDepth else {
        return false
      }
      unread += items.map { (value: $0, depth: depth + 1) }
    }
    return bytes <= GraphQLDocumentLimits.mostBytes
  }

  /// The UTF-8 bytes of some keys.
  ///
  /// - Parameter keys: The keys.
  /// - Returns: The sum of their bytes.
  private static func byteCount(of keys: some Sequence<String>) -> Int {
    keys.reduce(0) { $0 + $1.utf8.count }
  }

  /// The scan of the tokens of a text.
  private struct TextScan {
    /// What a token does to the depth.
    enum Token {
      case openingParenthesis
      case closingParenthesis
      case opening
      case closing
      case other
    }

    /// The text, as UTF-8.
    let bytes: [UInt8]

    /// The place of the next byte.
    private var place = 0

    /// `true` when a string that the scan passed does not end, or has a `\u`
    /// escape with no four digits.
    private(set) var hasBrokenString = false

    /// The quote at each end of a block string.
    private static let blockQuote = "\"\"\""

    /// The count of the hexadecimal digits of a `\u` escape (GraphQL
    /// specification, "String Value").
    private static let unicodeEscapeDigits = 4

    /// Makes the scan of a text.
    ///
    /// - Parameter bytes: The text, as UTF-8.
    init(bytes: [UInt8]) {
      self.bytes = bytes
    }

    /// The next token.
    ///
    /// - Returns: The token, or `nil` at the end of the text.
    mutating func nextToken() -> Token? {
      skipIgnored()
      guard place < bytes.count else {
        return nil
      }
      let byte = bytes[place]
      switch byte {
      case UInt8(ascii: "("):
        place += 1
        return .openingParenthesis
      case UInt8(ascii: ")"):
        place += 1
        return .closingParenthesis
      case UInt8(ascii: "{"), UInt8(ascii: "["):
        place += 1
        return .opening
      case UInt8(ascii: "}"), UInt8(ascii: "]"):
        place += 1
        return .closing
      case UInt8(ascii: "\""):
        skipString()
      case UInt8(ascii: "#"):
        skipComment()
      case UInt8(ascii: "."):
        place += starts(with: "...") ? "...".utf8.count : 1
      default:
        place += 1
        if isWord(byte) {
          while place < bytes.count, isWord(bytes[place]) {
            place += 1
          }
        }
      }
      return .other
    }

    /// Moves past white space and commas.
    private mutating func skipIgnored() {
      while place < bytes.count {
        switch bytes[place] {
        case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"),
          UInt8(ascii: ","):
          place += 1
        default:
          return
        }
      }
    }

    /// Moves past a comment: from its `#` to a control character other than
    /// a tab.
    private mutating func skipComment() {
      place += 1
      while place < bytes.count,
        bytes[place] >= UInt8(ascii: " ") || bytes[place] == UInt8(ascii: "\t")
      {
        place += 1
      }
    }

    /// Moves past a quoted string or a block string.
    private mutating func skipString() {
      if starts(with: Self.blockQuote) {
        skipBlockString()
      } else {
        skipQuotedString()
      }
    }

    /// Moves past a quoted string.
    private mutating func skipQuotedString() {
      place += 1
      while place < bytes.count {
        switch bytes[place] {
        case UInt8(ascii: "\""):
          place += 1
          return
        case UInt8(ascii: "\\"):
          skipEscape()
        default:
          place += 1
        }
      }
      hasBrokenString = true
    }

    /// Moves past the `\` of an escape and the byte after it. A `\u` escape
    /// needs its digits.
    private mutating func skipEscape() {
      if starts(with: "\\u") {
        let digits = bytes.dropFirst(place + "\\u".utf8.count).prefix(Self.unicodeEscapeDigits)
        if digits.count < Self.unicodeEscapeDigits
          || !digits.allSatisfy({ Character(Unicode.Scalar($0)).isHexDigit })
        {
          hasBrokenString = true
        }
      }
      place += 2
    }

    /// Moves past a block string.
    private mutating func skipBlockString() {
      let escapedQuote = "\\" + Self.blockQuote
      place += Self.blockQuote.utf8.count
      while place < bytes.count {
        if starts(with: escapedQuote) {
          place += escapedQuote.utf8.count
        } else if starts(with: Self.blockQuote) {
          place += Self.blockQuote.utf8.count
          return
        } else {
          place += 1
        }
      }
      hasBrokenString = true
    }

    /// `true` when the bytes at the place are those of `prefix`.
    ///
    /// - Parameter prefix: The text.
    /// - Returns: `true` for a match.
    private func starts(with prefix: String) -> Bool {
      place < bytes.count && bytes[place...].starts(with: prefix.utf8)
    }

    /// `true` for a byte of a name or of a number.
    ///
    /// - Parameter byte: The byte.
    /// - Returns: `true` for a letter, a digit or `_`.
    private func isWord(_ byte: UInt8) -> Bool {
      let scalar = Unicode.Scalar(byte)
      return byte == UInt8(ascii: "_")
        || (scalar.isASCII && (scalar.properties.isAlphabetic || ("0"..."9").contains(scalar)))
    }
  }

  /// Why a document has no ``SelectionGraph``.
  private enum Fault: Error {
    /// A definition that is not an operation or a fragment, a fragment that
    /// it does not define one time, a cycle of fragments, or a part that the
    /// check does not know.
    case unreadable

    /// Selection sets deeper than ``GraphQLDocumentLimits/mostDepth``.
    case overLimit
  }

  /// What one selection set holds: the fields of it and of its inline
  /// fragments by response key, and the sets of the fragments that it
  /// spreads. A set is named by its number in its ``SelectionGraph``.
  private struct Block: Hashable {
    /// The fields by response key. Equal fields are there one time.
    var fields: [String: Set<Entry>] = [:]

    /// The sets of the spread fragments.
    var spreads: Set<Int> = []
  }

  /// One field of a ``Block``.
  private struct Entry: Hashable {
    /// The number of the name and the arguments of the field.
    let identity: Int

    /// The set of the field, or `nil`.
    let below: Int?
  }

  /// Two selection sets, in no order.
  private struct Pair: Hashable {
    /// The smaller number.
    let low: Int

    /// The larger number, or the same one.
    let high: Int

    /// Makes the pair of two selection sets.
    ///
    /// - Parameters:
    ///   - first: One set.
    ///   - second: The other one, or the same one.
    init(_ first: Int, _ second: Int) {
      low = min(first, second)
      high = max(first, second)
    }
  }

  /// The selection sets of a document, with equal sets as one.
  private struct SelectionGraph {
    /// Each different set.
    private var blocks: [Block] = []

    /// The number of each different set.
    private var numbers: [Block: Int] = [:]

    /// A number for each identity of a field (its name and its arguments), as
    /// UTF-8 bytes: Swift counts two strings with different bytes as equal
    /// when Unicode says that they are the same text.
    private var identities: [[[UInt8]]: Int] = [:]

    /// The set of each operation.
    private var roots: [Int] = []

    /// `true` when a field has an alias of the form of the name rewrite.
    private(set) var usesReservedAlias = false

    /// The number and the depth of each selection set of the text that is
    /// read.
    private var read: [ObjectIdentifier: (number: Int, depth: Int)] = [:]

    /// The fragments of the document, by name.
    private var fragments: [String: FragmentDefinition] = [:]

    /// Reads each selection set of a document, the sets inside a set before
    /// the set itself.
    ///
    /// - Parameter document: The document.
    /// - Throws: ``Fault``.
    init(of document: Document) throws(Fault) {
      var operations: [SelectionSet] = []
      for definition in document.definitions {
        if let operation = definition as? OperationDefinition {
          operations.append(operation.selectionSet)
        } else if let fragment = definition as? FragmentDefinition {
          guard fragments.updateValue(fragment, forKey: fragment.name.value) == nil else {
            throw .unreadable
          }
        } else {
          // A definition or an extension of the type system ends the process
          // in the engine.
          throw .unreadable
        }
      }
      for set in operations + fragments.values.map(\.selectionSet) {
        try readSets(from: set)
      }
      roots = operations.compactMap { read[ObjectIdentifier($0)]?.number }
    }

    /// Reads a selection set and each set that it needs.
    ///
    /// - Parameter root: The set.
    /// - Throws: ``Fault``.
    private mutating func readSets(from root: SelectionSet) throws(Fault) {
      var unread = [root]
      var waiting: Set<ObjectIdentifier> = []
      while let set = unread.last {
        let id = ObjectIdentifier(set)
        if read[id] != nil {
          unread.removeLast()
          continue
        }
        let needed = try setsInside(set).filter { read[ObjectIdentifier($0)] == nil }
        if needed.isEmpty {
          unread.removeLast()
          try add(set)
        } else if waiting.insert(id).inserted {
          unread += needed
        } else {
          // The sets that it waits for wait for it: a cycle of fragments.
          throw .unreadable
        }
      }
    }

    /// The selection sets that a set needs: those of its fields, of its
    /// inline fragments and of the fragments that it spreads.
    ///
    /// - Parameter set: The set.
    /// - Returns: The sets.
    /// - Throws: ``Fault/unreadable`` for a fragment that the document does
    ///   not have.
    private func setsInside(_ set: SelectionSet) throws(Fault) -> [SelectionSet] {
      var inside: [SelectionSet] = []
      for selection in set.selections {
        if let field = selection as? Field {
          if let below = field.selectionSet {
            inside.append(below)
          }
        } else if let inline = selection as? InlineFragment {
          inside.append(inline.selectionSet)
        } else if let spread = selection as? FragmentSpread,
          let fragment = fragments[spread.name.value]
        {
          inside.append(fragment.selectionSet)
        } else {
          throw .unreadable
        }
      }
      return inside
    }

    /// Adds a selection set whose inside sets are read.
    ///
    /// - Parameter set: The set.
    /// - Throws: ``Fault``.
    private mutating func add(_ set: SelectionSet) throws(Fault) {
      var block = Block()
      var depth = 1
      for selection in set.selections {
        if let field = selection as? Field {
          let key = (field.alias ?? field.name).value
          if field.alias != nil, key.wholeMatch(of: /_.*Root[0-9]+/) != nil {
            usesReservedAlias = true
          }
          var below: Int?
          if let inside = field.selectionSet.flatMap({ read[ObjectIdentifier($0)] }) {
            below = inside.number
            depth = max(depth, inside.depth + 1)
          }
          block.fields[key, default: []].insert(
            Entry(identity: try number(of: field), below: below))
        } else if let inline = selection as? InlineFragment,
          let inside = read[ObjectIdentifier(inline.selectionSet)]
        {
          let other = blocks[inside.number]
          block.fields.merge(other.fields) { $0.union($1) }
          block.spreads.formUnion(other.spreads)
          depth = max(depth, inside.depth + 1)
        } else if let spread = selection as? FragmentSpread,
          let fragment = fragments[spread.name.value],
          let inside = read[ObjectIdentifier(fragment.selectionSet)]
        {
          block.spreads.insert(inside.number)
          depth = max(depth, inside.depth + 1)
        } else {
          throw .unreadable
        }
      }
      guard depth <= GraphQLDocumentLimits.mostDepth else {
        throw .overLimit
      }
      if let number = numbers[block] {
        read[ObjectIdentifier(set)] = (number, depth)
      } else {
        numbers[block] = blocks.count
        read[ObjectIdentifier(set)] = (blocks.count, depth)
        blocks.append(block)
      }
    }

    /// `true` when the selection set of an operation has a conflict, or when
    /// `onComparison` stops the check.
    ///
    /// Two selection sets conflict when a field of one and a field of the
    /// other, each with its fragments expanded, have one response key and are
    /// not one field with the same arguments, or have selection sets that
    /// conflict. A set compared with itself finds each conflict of the level
    /// that it makes and of each level below it.
    ///
    /// - Parameter onComparison: Runs before each comparison.
    /// - Returns: `true` for a conflict.
    func hasConflict(onComparison: () -> Bool) -> Bool {
      var seen: Set<Pair> = []
      var unread: [Pair] = []
      func compareLater(_ pair: Pair) {
        if seen.insert(pair).inserted {
          unread.append(pair)
        }
      }
      for root in roots {
        compareLater(Pair(root, root))
      }
      while let pair = unread.popLast() {
        guard onComparison() else {
          return true
        }
        let one = blocks[pair.low]
        let other = blocks[pair.high]
        for (key, fields) in one.fields {
          for field in fields {
            for match in other.fields[key] ?? [] {
              if field.identity != match.identity {
                return true
              }
              if let below = field.below, let matchBelow = match.below {
                compareLater(Pair(below, matchBelow))
              }
            }
          }
        }
        for spread in one.spreads {
          compareLater(Pair(spread, pair.high))
        }
        for spread in other.spreads {
          compareLater(Pair(pair.low, spread))
        }
      }
      return false
    }

    /// The number of the identity of a field: its name and its arguments, in
    /// the order of their names.
    ///
    /// - Parameter field: The field.
    /// - Returns: The number. Two fields have one number when they ask the
    ///   same thing.
    /// - Throws: ``Fault/unreadable`` for a value that the check does not
    ///   know.
    private mutating func number(of field: Field) throws(Fault) -> Int {
      var arguments: [String] = []
      for argument in field.arguments {
        arguments.append("\(argument.name.value): \(try OverlappingFields.text(of: argument.value))")
      }
      let identity = ([field.name.value] + arguments.sorted()).map { Array($0.utf8) }
      if let number = identities[identity] {
        return number
      }
      identities[identity] = identities.count
      return identities.count - 1
    }
  }

  /// One part of the text of a value that is not written yet.
  private enum ValuePart {
    case value(any GraphQL.Value)
    case literal(String)
  }

  /// A text that two values share only when they are equal. It visits each
  /// node of the value one time. The printer of the parser library is not
  /// used: it prints the items of a long list or object two times at each
  /// level, so its time doubles with each level.
  ///
  /// - Parameter value: The value.
  /// - Returns: The text. A string has its length before it, so that no text
  ///   of a string reads as the end of it.
  /// - Throws: ``Fault/unreadable`` for a kind of value that it does not
  ///   know.
  private static func text(of value: any GraphQL.Value) throws(Fault) -> String {
    var text = ""
    var unwritten = [ValuePart.value(value)]
    while let part = unwritten.popLast() {
      guard case .value(let next) = part else {
        if case .literal(let literal) = part {
          text += literal
        }
        continue
      }
      switch next {
      case let variable as Variable:
        text += "$\(variable.name.value)"
      case let int as IntValue:
        text += "i\(int.value)"
      case let float as FloatValue:
        text += "f\(float.value)"
      case let string as StringValue:
        text += "s\(string.value.utf8.count):\(string.value)"
      case let boolean as BooleanValue:
        text += "b\(boolean.value)"
      case is NullValue:
        text += "n"
      case let enumeration as EnumValue:
        text += "e\(enumeration.value)"
      case let list as ListValue:
        text += "["
        unwritten.append(.literal("]"))
        for item in list.values.reversed() {
          unwritten += [.literal(","), .value(item)]
        }
      case let object as ObjectValue:
        text += "{"
        unwritten.append(.literal("}"))
        for field in object.fields.reversed() {
          unwritten += [.literal(","), .value(field.value), .literal("\(field.name.value):")]
        }
      default:
        throw .unreadable
      }
    }
    return text
  }
}
