import Foundation
import FoundationModelsExtras
import GraphQL
import Testing

@testable import FoundationModelsACPAgent

/// A JSON text of the model or of a client is checked, then decoded to a GraphQL `Map`
/// with the check and the decode of Multitool.
@Suite struct ModelJSONTextTests {
  /// JSON text of objects nested in objects, with a number in the innermost one.
  ///
  /// - Parameter depth: The count of the objects.
  /// - Returns: The text.
  private static func nestedObjects(_ depth: Int) -> Data {
    Data((String(repeating: #"{"a":"#, count: depth) + "1" + String(repeating: "}", count: depth)).utf8)
  }

  /// A text at the depth limit is decoded, and a text one level deeper is refused: the
  /// decode calls itself for each level.
  @Test func aTextDeeperThanTheLimitIsRefused() throws {
    _ = try ModelJSONText.map(from: Self.nestedObjects(GraphQLDocumentLimits.mostDepth))

    #expect(throws: GraphQLFieldDenial.self) {
      try ModelJSONText.map(from: Self.nestedObjects(GraphQLDocumentLimits.mostDepth + 1))
    }
  }

  /// A text with a zero byte is refused: the decoder of Foundation reads it as UTF-16, so the
  /// depth of its bytes is not the depth that the decoder reads.
  @Test func aTextWithAZeroByteIsRefused() throws {
    let utf16 = try #require(#"{"a":1}"#.data(using: .utf16LittleEndian))

    #expect(throws: GraphQLFieldDenial.self) {
      try ModelJSONText.map(from: utf16)
    }
  }

  /// A bracket in a string is no level.
  @Test func aBracketInAStringIsNoLevel() throws {
    let brackets = String(repeating: "[{", count: GraphQLDocumentLimits.mostDepth)

    let map = try ModelJSONText.map(from: Data(#"["\"\#(brackets)"]"#.utf8))

    #expect(map == .array([.string("\"" + brackets)]))
  }

  /// Each kind of JSON value becomes its `Map` value. The order of the keys is not fixed, so
  /// the test compares the values by key.
  @Test func eachKindOfValueBecomesItsMapValue() throws {
    let map = try ModelJSONText.map(
      from: Data(#"{"b":true,"n":1.5,"z":null,"s":"text","l":[0,[],{}]}"#.utf8))

    let fields = try #require(map.dictionary)
    #expect(
      Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0.value) })
        == [
          "b": .bool(true),
          "l": .array([.number(Number(Double(0))), .array([]), .dictionary([:])]),
          "n": .number(Number(1.5)), "s": .string("text"), "z": .null,
        ])
  }
}
