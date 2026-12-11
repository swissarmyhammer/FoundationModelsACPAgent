import Foundation
import GraphQL
import OrderedCollections
import Synchronization

/// The count of the values that one decode of ``GraphQLMapJSON`` visits, for
/// a test.
final class DecodeVisits: Sendable {
  /// The count.
  private let visits = Mutex(0)

  /// The count of the visits.
  var count: Int { visits.withLock { $0 } }

  /// Counts one visit.
  func add() {
    visits.withLock { $0 += 1 }
  }
}

/// The one decode of JSON text to a GraphQL `Map`.
///
/// Do not decode a `Map` with `JSONDecoder` directly. `Map.init(from:)` of
/// the GraphQL package decodes each object two times at each level, so the
/// time doubles with each level: about 200 bytes of nested objects hold the
/// process.
enum GraphQLMapJSON {
  /// The key of the counter in the `userInfo` of the decoder.
  fileprivate static let visitsKey = "GraphQLMapJSON.visits"

  /// Decodes JSON text, and reads each value one time. The keys of each
  /// object are in sorted order. First it refuses a text that
  /// ``JSONTextCheck`` refuses, for example a text that is too deep: the
  /// decode calls itself for each level.
  ///
  /// - Parameters:
  ///   - data: The JSON text.
  ///   - visits: The counter of the visits, or `nil`.
  /// - Returns: The value.
  /// - Throws: The `GraphQLFieldDenial` of ``JSONTextCheck``; a
  ///   `DecodingError` when the text is not JSON.
  static func map(from data: Data, counting visits: DecodeVisits? = nil) throws -> Map {
    if let refusal = JSONTextCheck.refusal(ofJSONText: String(decoding: data, as: UTF8.self)) {
      throw refusal
    }
    let decoder = JSONDecoder()
    if let visits, let key = CodingUserInfoKey(rawValue: visitsKey) {
      decoder.userInfo[key] = visits
    }
    return try decoder.decode(OnePassValue.self, from: data).map
  }
}

/// One JSON value, as a `Map`.
private struct OnePassValue: Decodable {
  /// A key of a JSON object: each text.
  private struct Key: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(stringValue: String) {
      self.stringValue = stringValue
    }

    init?(intValue: Int) {
      nil
    }
  }

  /// The value.
  let map: Map

  /// Decodes one value. It asks for the container of an object, then of a
  /// list: such a question reads no value inside, so each value is decoded
  /// one time.
  init(from decoder: any Decoder) throws {
    if let key = CodingUserInfoKey(rawValue: GraphQLMapJSON.visitsKey) {
      (decoder.userInfo[key] as? DecodeVisits)?.add()
    }
    if let object = try? decoder.container(keyedBy: Key.self) {
      var fields = OrderedDictionary<String, Map>()
      for key in object.allKeys.sorted(by: { $0.stringValue < $1.stringValue }) {
        fields[key.stringValue] = try object.decode(OnePassValue.self, forKey: key).map
      }
      map = .dictionary(fields)
    } else if var list = try? decoder.unkeyedContainer() {
      var items: [Map] = []
      while !list.isAtEnd {
        items.append(try list.decode(OnePassValue.self).map)
      }
      map = .array(items)
    } else {
      map = try Self.scalar(in: decoder.singleValueContainer())
    }
  }

  /// The value that is not an object and not a list. A number is a `Double`,
  /// as `Map.init(from:)` gives it.
  ///
  /// - Parameter container: The container of the value.
  /// - Returns: The value.
  /// - Throws: A `DecodingError` for a value of no JSON kind.
  private static func scalar(in container: any SingleValueDecodingContainer) throws -> Map {
    if container.decodeNil() {
      return .null
    }
    if let flag = try? container.decode(Bool.self) {
      return .bool(flag)
    }
    if let number = try? container.decode(Double.self) {
      return .number(Number(number))
    }
    return .string(try container.decode(String.self))
  }
}
