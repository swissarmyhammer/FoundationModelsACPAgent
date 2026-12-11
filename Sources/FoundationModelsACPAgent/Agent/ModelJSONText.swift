import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import GraphQL

/// A JSON text of the model or of a client, before a check or a decode reads
/// it.
///
/// `JSONTextCheck` of Multitool refuses a key two times in one object, a zero
/// byte and a text that is too deep. It reads one text. A consumer also
/// decodes the JSON text that is the value of `variables` or `arguments`, so
/// this check asks `JSONTextCheck` about each such text too.
///
/// It is not a syntax check: a text that is no JSON gets no refusal for that,
/// and each caller fails closed when the decode fails.
enum ModelJSONText {
  /// The keys whose text value is JSON text that a consumer decodes too: the
  /// variables of a GraphQL call, and the wrapper of the arguments of a tool.
  private static let keysOfJSONText: Set<String> = ["variables", "arguments"]

  /// The refusal of a JSON text.
  ///
  /// - Parameter text: The text.
  /// - Returns: The refusal, or `nil` when the text can be read.
  static func refusal(of text: String) -> GraphQLFieldDenial? {
    if let refusal = JSONTextCheck.refusal(ofJSONText: text) {
      return GraphQLFieldDenial(
        code: refusal.code,
        message: [refusal.message, refusal.correction].compactMap { $0 }.joined(separator: " "))
    }
    // The check above limits the depth, so the parser and the walk can call
    // themselves for each level.
    return value(in: text).flatMap(refusalOfInnerText(in:))
  }

  /// Decodes a JSON text to a GraphQL `Map`, after ``refusal(of:)``.
  ///
  /// - Parameter data: The JSON text.
  /// - Returns: The value.
  /// - Throws: The `GraphQLFieldDenial` of ``refusal(of:)``; a
  ///   `DecodingError` when the text is not JSON.
  static func map(from data: Data) throws -> Map {
    if let refusal = refusal(of: String(decoding: data, as: UTF8.self)) {
      throw refusal
    }
    return try Map.decodingJSON(data)
  }

  /// The parsed value of a text. A text can have a Markdown code fence around
  /// it, so the value is the part from the first bracket to the last one.
  ///
  /// - Parameter text: The text.
  /// - Returns: The value, or `nil` when the text has no object and no list
  ///   that parses.
  private static func value(in text: String) -> Any? {
    guard let start = text.firstIndex(where: { "{[".contains($0) }),
      let end = text.lastIndex(where: { "}]".contains($0) }), start < end
    else {
      return nil
    }
    return try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8))
  }

  /// The refusal of the first JSON text in a value that is refused.
  ///
  /// - Parameter value: A parsed JSON value.
  /// - Returns: The refusal, or `nil`.
  private static func refusalOfInnerText(in value: Any) -> GraphQLFieldDenial? {
    if let list = value as? [Any] {
      return list.lazy.compactMap(refusalOfInnerText(in:)).first
    }
    guard let object = value as? [String: Any] else {
      return nil
    }
    return object.lazy.compactMap { key, child in
      if keysOfJSONText.contains(key), let text = child as? String {
        return refusal(of: text)
      }
      return refusalOfInnerText(in: child)
    }.first
  }
}
