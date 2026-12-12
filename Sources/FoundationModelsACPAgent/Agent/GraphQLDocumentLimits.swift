/// The limits of a GraphQL document of a model or of a client, which
/// ``GraphQLDocumentGuard`` applies before the document is parsed. A document
/// over one of them does not run. Each limit has its measurement beside it.
enum GraphQLDocumentLimits {
  /// The most bytes of one call: the UTF-8 bytes of the document, and of the
  /// strings and the keys of its variables.
  ///
  /// Source: FoundationModelsExtras' document limits, 1 MiB.
  static let mostBytes = 1_048_576

  /// The most tokens of one document, with each comment as one token.
  ///
  /// Source: graphql-java, class `graphql.parser.ParserOptions`, the default
  /// `MAX_QUERY_TOKENS = 15_000` (read in its source file on 2026-12-10).
  ///
  /// Measured on Mac15,14 (Apple M3 Ultra), task thread stack of 536,576
  /// bytes, debug build: a document of 15,000 field tokens parses. Comments
  /// count, because the parser keeps a chain of a token for each one, and the
  /// release of 100,000 of them overflows the stack. The measurement of
  /// ``mostDepth`` by FoundationModelsMultitool shows that a whole call of
  /// 15,000 tokens holds. `GraphQLDepthLimitTests` runs one through the
  /// tunnel.
  static let mostTokens = 15_000

  /// The deepest nesting of one document: of the brackets of its text, and
  /// of its selection sets through its fields and its fragments. The parser,
  /// the gate and the engine call themselves for each level.
  ///
  /// The engine uses the most stack, in its validation: GraphQL 4.4.0 keys a
  /// dictionary by `OperationDefinition`, whose `==` compares the selection
  /// sets with one call for each level, also for fields that no schema has.
  /// The parser alone takes far deeper documents (140 levels), so its
  /// measurement does not give this limit.
  ///
  /// Source: the measurement of FoundationModelsMultitool of a whole call on
  /// a painted stack (m3u1, Apple M3 Ultra, macOS 27.2, Swift 6.4.2, debug
  /// build), on the smallest stack that runs a document, the 536,576 bytes of
  /// a task thread: 16,128 bytes as a base, and for each level 10,400 bytes
  /// in the engine alone, 9,584 through a composed endpoint and 3,792 through
  /// a chain of fragments. The stack overflows at about 50 levels. At 30
  /// levels a call uses 328,128 bytes, a margin of 39 percent. The standard
  /// introspection query is 18 levels deep, and the documents of the app are
  /// at most 10. `GraphQLDepthLimitTests` runs documents of this depth
  /// through the whole path of the agent.
  static let mostDepth = 30

  /// The deepest nesting of one value: of the `[` and `{` inside the
  /// parentheses of arguments, of directive arguments and of variable
  /// definitions, and of the lists and objects of the value of a variable.
  ///
  /// Measured by the security review of FoundationModelsExtras on the engine
  /// (GraphQL 4.4.0): a valid list 100 to 125 levels deep overflows the
  /// stack. The engine prints an invalid value in its error, and its printer
  /// prints the items of a long list two times at each level: a document of
  /// 144 bytes with a value 22 levels deep took 32 s, and each level doubles
  /// the time. So one value of 10 levels takes less than 10 ms, and the limit
  /// leaves a margin of 90 levels before the stack. The measurement of
  /// ``mostDepth`` shows that a value of 10 levels holds in a whole call.
  static let mostValueDepth = 10
}
