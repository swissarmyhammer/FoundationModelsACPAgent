/// The limits of a GraphQL document of a model or of a client, which
/// ``OverlappingFields`` applies before the document is parsed. A document
/// over one of them does not run. Each limit has its measurement beside it.
enum GraphQLDocumentLimits {
  /// The most tokens of one document, with each comment as one token.
  ///
  /// Source: graphql-java, class `graphql.parser.ParserOptions`, the default
  /// `MAX_QUERY_TOKENS = 15_000` (read in its source file on 2026-12-10).
  ///
  /// Measured on Mac15,14 (Apple M3 Ultra), task thread stack of 536,576
  /// bytes, debug build: a document of 15,000 field tokens parses. Comments
  /// count, because the parser keeps a chain of a token for each one, and the
  /// release of 100,000 of them overflows the stack.
  static let mostTokens = 15_000

  /// The deepest nesting of one document: of the brackets of its text, and
  /// of its selection sets through its fields and its fragments. The parser,
  /// the gate and the engine call themselves for each level.
  ///
  /// Measured on Mac15,14 (Apple M3 Ultra), task thread stack of 536,576
  /// bytes, debug build: the parser takes a document 140 levels deep and
  /// overflows the stack at 166. The limit leaves a margin of 40 levels. It
  /// is also the default recursion limit of Protocol Buffers
  /// (`google/protobuf/io/coded_stream.h`).
  static let mostDepth = 100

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
  /// leaves a margin of 90 levels before the stack.
  static let mostValueDepth = 10
}
