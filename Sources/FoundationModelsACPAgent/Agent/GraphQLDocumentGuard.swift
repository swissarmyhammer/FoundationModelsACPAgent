import FoundationModels
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL

/// The guard of a GraphQL document of a model or of a client: it refuses the inputs that end
/// the process inside the GraphQL library, and a document over a limit. It is no check of a
/// caller and no rule check.
///
/// Each refusal here prevents one crash of the process:
///
/// - A document over a limit of ``GraphQLDocumentLimits`` (its bytes, its tokens, the depth of
///   its brackets and of its selection sets through fields and fragments, and the depth of a
///   value) or a cycle of fragments: the parser and the engine call themselves for each level,
///   so a deep document overflows the stack.
/// - A text that ends inside a string, or has a `\u` escape with no four digits: the lexer reads
///   past the end of the text.
/// - A definition of the type system, or an extension of one: the library force-casts it.
/// - An operation that the document gives two times (``RepeatedDefinitions``), or a fragment that
///   it defines two times: the validation of the library keys a dictionary on the definition and
///   ends the process.
/// - An empty string in a variable where an enum can go (``EmptyVariableValues``): the library
///   makes the range `1...0` for its error.
///
/// The guard runs before each way that a document reaches the engine of this package: a model
/// call of a GraphQL tool (``RuleGateHook``), a `tools.graphql` call inside a snippet
/// (``documentCheck``), a call of the `settings` tool (``SettingsTool/call(arguments:)``), a call
/// of the GraphQL tunnel on `sah` (``RoutedACPAgent/executeOnStartComposition(_:viewer:)``) and a
/// direct call of the `settings` or the `models` endpoint.
///
/// The check reads each selection set one time, and no step of it calls itself, so a deep
/// document does not use the stack. A call over a limit is refused before the text is parsed.
enum GraphQLDocumentGuard {
  /// The code of a document that the guard cannot read: a definition that is not an operation
  /// or a fragment, a repeated definition, a cycle of fragments, and arguments with no document.
  static let unreadableCode = "UNREADABLE_DOCUMENT"

  /// The code of a document that does not parse.
  static let parseFailureCode = "GRAPHQL_PARSE_FAILED"

  /// The code of a document over a limit.
  static let limitCode = "DOCUMENT_LIMIT"

  /// The code of a call with the empty string in a variable where an enum can go.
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

  /// The text of ``unreadableCode``. It holds no part of the document.
  private static let unreadableMessage =
    "The document cannot be checked, so it did not run: it does not parse, it has a definition that "
    + "is not an operation or a fragment, it gives an operation or a fragment two times, or its "
    + "fragments make a cycle. Correct the document."

  /// The text of ``parseFailureCode``. It holds no part of the document.
  private static let parseFailureMessage =
    "The document does not parse, so it did not run. Correct the syntax of the document."

  /// The refusal of a call of a document.
  ///
  /// - Parameters:
  ///   - query: The document.
  ///   - variables: The values of the variables of the document.
  ///   - endpoint: The endpoint that runs the document, whose schema shows
  ///     where an empty string in a variable can go, or `nil` when the caller
  ///     does not have it (the composed endpoint of the `graphql` tool).
  /// - Returns: The refusal, or `nil` when the document can run.
  static func refusal(
    of query: String, variables: [String: Map] = [:], on endpoint: (any GraphQLEndpoint)? = nil
  ) -> GraphQLFieldDenial? {
    guard isWithinSizeLimits(variables, with: query) else {
      return overLimit
    }
    if let refusal = textRefusal(of: query) {
      return refusal
    }
    guard let document = try? parse(source: query) else {
      return parseFailure
    }
    guard !RepeatedDefinitions.repeatsAnOperation(in: document) else {
      return unreadable
    }
    let schema = endpoint.flatMap { try? buildSchema(source: $0.schema) }
    guard EmptyVariableValues.areOnlyTexts(variables, of: document, in: schema) else {
      return GraphQLFieldDenial(code: emptyValueCode, message: emptyValueMessage)
    }
    do {
      try SelectionDepth.check(document)
    } catch {
      switch error {
      case .unreadable: return unreadable
      case .overLimit: return overLimit
      }
    }
    return nil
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
    return refusal(of: arguments.query, variables: arguments.variables, on: endpoint)
  }

  /// The check of each call inside a snippet that runs a GraphQL document (`tools.graphql`): it
  /// denies a call whose document the guard refuses, and allows each other call. It is no rule
  /// check.
  static var documentCheck: InnerCallCheck {
    { call in
      guard call.path == ToolCatalog.graphQLToolName,
        let refusal = refusal(inArguments: call.argumentsJSON)
      else {
        return .allow
      }
      return .deny(code: refusal.code, message: refusal.message)
    }
  }

  /// The refusal of a document over a parser limit.
  private static var overLimit: GraphQLFieldDenial {
    GraphQLFieldDenial(code: limitCode, message: limitMessage)
  }

  /// The refusal of a document that does not parse.
  private static var parseFailure: GraphQLFieldDenial {
    GraphQLFieldDenial(code: parseFailureCode, message: parseFailureMessage)
  }

  /// The refusal of a document that the guard cannot read.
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
    return text.hasBrokenString ? parseFailure : nil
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

  /// Why a document has no depth.
  private enum Fault: Error {
    /// A definition that is not an operation or a fragment, a fragment that
    /// the document defines two times, or a cycle of fragments.
    case unreadable

    /// Selection sets deeper than ``GraphQLDocumentLimits/mostDepth``.
    case overLimit
  }

  /// The depth of the selection sets of a document, through its fields, its inline fragments and
  /// the fragments that it spreads. A fragment is read one time, whatever the count of its
  /// spreads, so the time is linear and no step calls itself.
  private struct SelectionDepth {
    /// The fragments of the document, by name.
    private var fragments: [String: FragmentDefinition] = [:]

    /// The depth of each selection set that is read.
    private var depths: [ObjectIdentifier: Int] = [:]

    /// Reads each selection set of a document.
    ///
    /// - Parameter document: The document.
    /// - Throws: ``Fault``.
    static func check(_ document: Document) throws(Fault) {
      var depth = SelectionDepth()
      var operations: [SelectionSet] = []
      for definition in document.definitions {
        if let operation = definition as? OperationDefinition {
          operations.append(operation.selectionSet)
        } else if let fragment = definition as? FragmentDefinition {
          guard depth.fragments.updateValue(fragment, forKey: fragment.name.value) == nil else {
            throw .unreadable
          }
        } else {
          // A definition or an extension of the type system ends the process
          // in the engine.
          throw .unreadable
        }
      }
      for set in operations + depth.fragments.values.map(\.selectionSet) {
        try depth.read(from: set)
      }
    }

    /// Reads a selection set and each set that it needs.
    ///
    /// - Parameter root: The set.
    /// - Throws: ``Fault``.
    private mutating func read(from root: SelectionSet) throws(Fault) {
      var unread = [root]
      var waiting: Set<ObjectIdentifier> = []
      while let set = unread.last {
        let id = ObjectIdentifier(set)
        if depths[id] != nil {
          unread.removeLast()
          continue
        }
        let needed = setsInside(set).filter { depths[ObjectIdentifier($0)] == nil }
        if needed.isEmpty {
          unread.removeLast()
          let deepest = setsInside(set).compactMap { depths[ObjectIdentifier($0)] }.max() ?? 0
          guard deepest < GraphQLDocumentLimits.mostDepth else {
            throw .overLimit
          }
          depths[id] = deepest + 1
        } else if waiting.insert(id).inserted {
          unread += needed
        } else {
          // The sets that it waits for wait for it: a cycle of fragments.
          throw .unreadable
        }
      }
    }

    /// The selection sets that a set needs: those of its fields, of its
    /// inline fragments and of the fragments that it spreads. A fragment that
    /// the document does not define has no set: the engine reports it.
    ///
    /// - Parameter set: The set.
    /// - Returns: The sets.
    private func setsInside(_ set: SelectionSet) -> [SelectionSet] {
      set.selections.compactMap { selection in
        if let field = selection as? Field {
          field.selectionSet
        } else if let inline = selection as? InlineFragment {
          inline.selectionSet
        } else if let spread = selection as? FragmentSpread {
          fragments[spread.name.value]?.selectionSet
        } else {
          nil
        }
      }
    }
  }
}
