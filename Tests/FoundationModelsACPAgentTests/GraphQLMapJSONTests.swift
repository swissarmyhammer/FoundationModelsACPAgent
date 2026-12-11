import Foundation
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// The one decode of JSON text to a GraphQL `Map` reads each value one time.
///
/// `Map.init(from:)` of the GraphQL package decodes each object two times at each level, so
/// the time doubles with each level: a short text of nested objects holds the process.
///
/// The tests count the decode visits. They do not measure time.
@Suite struct GraphQLMapJSONTests {
  /// The depths of the nested objects of the tests. Each is small enough that a decode that
  /// doubles at each level still ends.
  private static let depths = [18, 19]

  /// JSON text of objects nested in objects, with a number in the innermost one.
  ///
  /// - Parameter depth: The count of the objects.
  /// - Returns: The text.
  private static func nestedObjects(_ depth: Int) -> Data {
    Data((String(repeating: #"{"a":"#, count: depth) + "1" + String(repeating: "}", count: depth)).utf8)
  }

  /// The decode visits each value one time: each object, and the number.
  @Test(arguments: depths)
  func theDecodeVisitsEachValueOneTime(depth: Int) throws {
    let visits = DecodeVisits()

    _ = try GraphQLMapJSON.map(from: Self.nestedObjects(depth), counting: visits)

    #expect(visits.count == depth + 1)
  }

  /// A text at the depth limit is decoded, and a text one level deeper is refused: the
  /// decode calls itself for each level.
  @Test func aTextDeeperThanTheLimitIsRefused() throws {
    _ = try GraphQLMapJSON.map(from: Self.nestedObjects(GraphQLDocumentLimits.mostDepth))

    #expect(throws: GraphQLFieldDenial.self) {
      try GraphQLMapJSON.map(from: Self.nestedObjects(GraphQLDocumentLimits.mostDepth + 1))
    }
  }

  /// A text with a zero byte is refused: the decoder of Foundation reads it as UTF-16, so the
  /// depth of its bytes is not the depth that the decoder reads.
  @Test func aTextWithAZeroByteIsRefused() throws {
    let utf16 = try #require(#"{"a":1}"#.data(using: .utf16LittleEndian))

    #expect(throws: GraphQLFieldDenial.self) {
      try GraphQLMapJSON.map(from: utf16)
    }
  }

  /// A bracket in a string is no level.
  @Test func aBracketInAStringIsNoLevel() throws {
    let brackets = String(repeating: "[{", count: GraphQLDocumentLimits.mostDepth)

    let map = try GraphQLMapJSON.map(from: Data(#"["\"\#(brackets)"]"#.utf8))

    #expect(map == .array([.string("\"" + brackets)]))
  }

  /// Each kind of JSON value becomes its `Map` value, with the keys of an object in sorted
  /// order.
  @Test func eachKindOfValueBecomesItsMapValue() throws {
    let map = try GraphQLMapJSON.map(
      from: Data(#"{"b":true,"n":1.5,"z":null,"s":"text","l":[0,[],{}]}"#.utf8))

    #expect(
      map
        == .dictionary([
          "b": .bool(true),
          "l": .array([.number(Number(Double(0))), .array([]), .dictionary([:])]),
          "n": .number(Number(1.5)), "s": .string("text"), "z": .null,
        ]))
  }
}
