import Foundation
import FoundationModelsExtras

/// The check of a JSON text before a step decodes it, or reads it for a
/// security decision. It reads the bytes one time. It is not a syntax check:
/// a text that is no JSON gets no refusal for that, and each caller fails
/// closed when the decode fails.
///
/// It refuses:
///
/// - An object with a key two times, at any depth, also in the JSON text of
///   `variables` or `arguments` (`DUPLICATE_KEY`). One decoder can keep the
///   first value and another the last, so a check can read one value and the
///   call can run with the other. Keys are compared after their escapes, as
///   UTF-8 bytes.
/// - A zero byte (`DOCUMENT_LIMIT`). JSON in UTF-8 has none, and
///   `JSONDecoder` reads such a text as UTF-16 or UTF-32, so these bytes are
///   not what it reads.
/// - Objects and lists deeper than ``GraphQLDocumentLimits/mostDepth``
///   (`DOCUMENT_LIMIT`), because a decoder calls itself for each level.
///
/// This is the one such check of the agent. Multitool is going to give it
/// with the same name and codes (`JSONTextCheck.refusal(ofJSONText:)`), and
/// that replaces this one.
enum JSONTextCheck {
  /// The code of a text with a key two times in one object.
  static let duplicateKeyCode = "DUPLICATE_KEY"

  /// The refusal of a key two times.
  private static var duplicateKey: GraphQLFieldDenial {
    GraphQLFieldDenial(
      code: duplicateKeyCode,
      message: "An object of the JSON text has one key two times. Give each key one time.")
  }

  /// The keys whose text value is JSON text that a consumer decodes too: the
  /// variables of a GraphQL call, and the wrapper of the arguments of a tool.
  private static let keysOfJSONText: Set<String> = ["variables", "arguments"]

  /// The refusal of a JSON text.
  ///
  /// - Parameter text: The text.
  /// - Returns: The refusal, or `nil` when the text can be read.
  static func refusal(ofJSONText text: String) -> GraphQLFieldDenial? {
    let bytes = Array(text.utf8)
    guard !bytes.contains(0) else {
      return OverlappingFields.overLimit
    }
    // One entry for each open object (its keys) and list (`nil`).
    var open: [Set<[UInt8]>?] = []
    var lastKey: String?
    var place = 0
    while place < bytes.count {
      switch bytes[place] {
      case UInt8(ascii: "{"), UInt8(ascii: "["):
        open.append(bytes[place] == UInt8(ascii: "{") ? Set() : nil)
        lastKey = nil
        if open.count > GraphQLDocumentLimits.mostDepth {
          return OverlappingFields.overLimit
        }
      case UInt8(ascii: "}"), UInt8(ascii: "]"):
        _ = open.popLast()
      case UInt8(ascii: ","):
        lastKey = nil
      case UInt8(ascii: "\""):
        guard let end = endOfString(in: bytes, from: place) else {
          return nil
        }
        let token = bytes[place...end]
        if isKey(endingAt: end, in: bytes), var keys = open.last ?? nil {
          guard let key = decodedString(of: token) else {
            return OverlappingFields.overLimit
          }
          guard keys.insert(Array(key.utf8)).inserted else {
            return duplicateKey
          }
          open[open.count - 1] = keys
          lastKey = key
        } else if let key = lastKey, keysOfJSONText.contains(key),
          let inner = decodedString(of: token),
          let refusal = refusal(ofJSONText: inner)
        {
          return refusal
        }
        place = end
      default:
        break
      }
      place += 1
    }
    return nil
  }

  /// The place of the quote that ends the string that starts at `start`.
  private static func endOfString(in bytes: [UInt8], from start: Int) -> Int? {
    var place = start + 1
    while place < bytes.count {
      switch bytes[place] {
      case UInt8(ascii: "\""): return place
      case UInt8(ascii: "\\"): place += 2
      default: place += 1
      }
    }
    return nil
  }

  /// `true` when a `:` follows the string that ends at `end`.
  private static func isKey(endingAt end: Int, in bytes: [UInt8]) -> Bool {
    let spaces: Set<UInt8> = [
      UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"),
    ]
    return bytes[(end + 1)...].first { !spaces.contains($0) } == UInt8(ascii: ":")
  }

  /// The text of a string token, with its escapes read.
  private static func decodedString(of token: ArraySlice<UInt8>) -> String? {
    (try? JSONSerialization.jsonObject(with: Data(token), options: [.fragmentsAllowed])) as? String
  }
}
