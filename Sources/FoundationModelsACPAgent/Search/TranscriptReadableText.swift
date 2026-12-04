import Foundation

/// The readable text of a part of a transcript, for the index and the snippets of the transcript
/// search.
///
/// The text of a tool call is often JSON, and a string value of that JSON can be JSON again. The
/// text of an agent message is often Markdown. The readable text keeps only what a person reads:
///
/// - For JSON, the string values, unescaped, one on each line. The keys, the quotes, the
///   punctuation, the numbers and the literals go away. A string value that holds JSON or
///   Markdown again gets the same rules, to ``maximumDepth`` levels.
/// - JSON that a cut made incomplete gives the string values up to the cut.
/// - For Markdown, the plain text: no emphasis marks, the text of a link or the alt text of an
///   image in place of the link, no code fence lines, no heading, quote or list marks, no table
///   rules or pipes.
/// - Each URL becomes its host.
/// - The lines are trimmed, and empty lines and runs of spaces go away.
///
/// A JSON value starts at a `{` or a `[` whose next character that is not white space is `"`,
/// `}` or `]`, or more openers before one of these. Thus the `[` of a Markdown link does not
/// start a JSON value.
enum TranscriptReadableText {
  /// The most levels of JSON in a JSON string value that the readable text opens.
  static let maximumDepth = 4

  /// The characters after the openers of a JSON value (white space skipped) that start it.
  private static let jsonValueStarts: Set<Character> = ["\"", "}", "]"]

  /// The characters that open a JSON object or array.
  private static let jsonOpeners: Set<Character> = ["{", "["]

  /// The characters that close a JSON object or array.
  private static let jsonClosers: Set<Character> = ["}", "]"]

  /// The characters that can start a Markdown mark, a URL or a JSON value. A text with none of
  /// them needs only the clean-up of its white space.
  private static let markCharacters: Set<Character> = [
    "*", "_", "~", "`", "[", "]", "!", "<", "#", "|", ">", "{", ":", "-", "+",
  ]

  /// The base of a `\u` escape of JSON.
  private static let hexRadix = 16

  /// The number of hex digits of a `\u` escape of JSON.
  private static let unicodeEscapeLength = 4

  /// The range of the first half of a UTF-16 surrogate pair.
  private static let highSurrogates: ClosedRange<UInt32> = 0xD800...0xDBFF

  /// The range of the second half of a UTF-16 surrogate pair.
  private static let lowSurrogates: ClosedRange<UInt32> = 0xDC00...0xDFFF

  /// The first code point above the basic plane of Unicode.
  private static let supplementaryBase: UInt32 = 0x10000

  /// The number of bits of the second half of a UTF-16 surrogate pair.
  private static let surrogateBits: UInt32 = 10

  /// One replacement of the Markdown to plain text.
  private struct Replacement: @unchecked Sendable {
    /// The pattern.
    let expression: NSRegularExpression

    /// The template of the replacement.
    let template: String

    /// Makes a replacement.
    ///
    /// - Parameters:
    ///   - pattern: The ICU pattern. A pattern of this file always compiles.
    ///   - template: The template of the replacement.
    ///   - options: The options of the pattern.
    init(_ pattern: String, _ template: String, options: NSRegularExpression.Options = []) {
      do {
        expression = try NSRegularExpression(pattern: pattern, options: options)
      } catch {
        preconditionFailure("A Markdown pattern of the transcript search does not compile.")
      }
      self.template = template
    }

    /// The text with each match replaced.
    ///
    /// - Parameter text: The text.
    /// - Returns: The new text.
    func apply(to text: String) -> String {
      expression.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
  }

  /// The replacements of Markdown to plain text, in the order that they apply.
  private static let markdownReplacements: [Replacement] = [
    // Code fence lines.
    Replacement(#"^[ \t]*(```|~~~).*$"#, "", options: .anchorsMatchLines),
    // Table rules, such as |---|:---:|.
    Replacement(#"^[ \t]*\|?[ \t]*:?-{2,}:?[ \t]*(\|[ \t]*:?-{2,}:?[ \t]*)*\|?[ \t]*$"#, "", options: .anchorsMatchLines),
    // Horizontal rules.
    Replacement(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#, "", options: .anchorsMatchLines),
    // Images: the alt text.
    Replacement(#"!\[([^\]\n]*)\]\([^)\n]*\)"#, "$1"),
    // Links: the link text.
    Replacement(#"\[([^\]\n]+)\]\([^)\n]*\)"#, "$1"),
    // Reference links: the link text.
    Replacement(#"\[([^\]\n]+)\]\[[^\]\n]*\]"#, "$1"),
    // Autolinks: the URL.
    Replacement(#"<((?:https?|ftp)://[^>\s]+)>"#, "$1"),
    // Headings.
    Replacement(#"^[ \t]{0,3}#{1,6}[ \t]+"#, "", options: .anchorsMatchLines),
    // Quotes.
    Replacement(#"^[ \t]*(>[ \t]?)+"#, "", options: .anchorsMatchLines),
    // Bullets.
    Replacement(#"^([ \t]*)[-*+][ \t]+"#, "$1", options: .anchorsMatchLines),
    // Strong emphasis and strike-through.
    Replacement(#"(\*\*|~~)"#, ""),
    Replacement(#"(?<![\p{L}\p{N}_])__(?=\S)(.+?)(?<=\S)__(?![\p{L}\p{N}_])"#, "$1"),
    // Emphasis.
    Replacement(#"(?<![\p{L}\p{N}*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\p{L}\p{N}*])"#, "$1"),
    Replacement(#"(?<![\p{L}\p{N}_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\p{L}\p{N}_])"#, "$1"),
    // Inline code.
    Replacement(#"`+([^`\n]+?)`+"#, "$1"),
    // Table pipes.
    Replacement(#"[ \t]*\|[ \t]*"#, " "),
  ]

  /// A URL: a scheme with `://`, then characters that are not white space, quotes, brackets or
  /// angle brackets. The URL does not end with the punctuation of a sentence.
  private static let urlPattern = Replacement(
    #"\b(?:https?|ftp)://[^\s<>()\[\]{}"'`]+(?<![.,;:!?])"#, "")

  /// The readable text of a text.
  ///
  /// - Parameter text: The text.
  /// - Returns: The readable text, with its lines trimmed and no empty line.
  static func readable(_ text: String) -> String {
    lines(of: text, depth: 0).joined(separator: "\n")
  }

  /// The readable lines of a text.
  ///
  /// - Parameters:
  ///   - text: The text.
  ///   - depth: The level of JSON in a JSON string value of the text.
  /// - Returns: The lines, trimmed, with no empty line.
  private static func lines(of text: String, depth: Int) -> [String] {
    var scanner = Scanner(Array(text))
    var lines: [String] = []
    var plain = ""
    while let character = scanner.current {
      guard jsonOpeners.contains(character), scanner.startsJSONValue() else {
        plain.append(character)
        scanner.advance()
        continue
      }
      lines += plainLines(of: plain)
      plain = ""
      for value in scanner.stringValuesOfJSONValue() {
        lines += depth < maximumDepth ? Self.lines(of: value, depth: depth + 1) : plainLines(of: value)
      }
    }
    return lines + plainLines(of: plain)
  }

  /// The plain lines of a text with no JSON: the Markdown as plain text, each URL as its host,
  /// the lines trimmed, with no empty line and no run of spaces.
  ///
  /// - Parameter text: The text.
  /// - Returns: The lines.
  private static func plainLines(of text: String) -> [String] {
    guard !text.isEmpty else {
      return []
    }
    var plain = text
    if plain.contains(where: markCharacters.contains) {
      plain = markdownReplacements.reduce(plain) { $1.apply(to: $0) }
      plain = hosts(in: plain)
    }
    return plain.split(whereSeparator: \.isNewline).compactMap { line in
      let words = line.split(whereSeparator: \.isWhitespace)
      return words.isEmpty ? nil : words.joined(separator: " ")
    }
  }

  /// A text with each URL changed to its host.
  ///
  /// - Parameter text: The text.
  /// - Returns: The text.
  private static func hosts(in text: String) -> String {
    let expression = urlPattern.expression
    let matches = expression.matches(in: text, range: NSRange(text.startIndex..., in: text))
    guard !matches.isEmpty else {
      return text
    }
    var result = ""
    var cursor = text.startIndex
    for match in matches {
      guard let range = Range(match.range, in: text) else {
        continue
      }
      result += text[cursor..<range.lowerBound]
      let url = String(text[range])
      result += URLComponents(string: url)?.host ?? url
      cursor = range.upperBound
    }
    result += text[cursor...]
    return result
  }

  /// A walk over the characters of a text.
  private struct Scanner {
    /// The characters.
    let characters: [Character]

    /// The place of the walk.
    var index = 0

    /// Makes a walk from the start of a text.
    ///
    /// - Parameter characters: The characters of the text.
    init(_ characters: [Character]) {
      self.characters = characters
    }

    /// The character at the place, or `nil` at the end.
    var current: Character? {
      index < characters.count ? characters[index] : nil
    }

    /// Moves to the next character.
    mutating func advance() {
      index += 1
    }

    /// The place of the next character that is not white space, from a place.
    ///
    /// - Parameter start: The place.
    /// - Returns: The place, or the count of the characters.
    func nextNonWhitespace(from start: Int) -> Int {
      var place = start
      while place < characters.count, characters[place].isWhitespace {
        place += 1
      }
      return place
    }

    /// Tells whether the `{` or `[` at the place starts a JSON value: the next character that is
    /// not white space is `"`, `}` or `]`, or a `{` or a `[` that starts a JSON value again.
    /// Thus `[[note]]` is not JSON, and `[{"a":"b"}]` is.
    ///
    /// - Returns: True when the opener starts a JSON value.
    func startsJSONValue() -> Bool {
      var next = nextNonWhitespace(from: index + 1)
      while next < characters.count, TranscriptReadableText.jsonOpeners.contains(characters[next]) {
        next = nextNonWhitespace(from: next + 1)
      }
      return next < characters.count && TranscriptReadableText.jsonValueStarts.contains(characters[next])
    }

    /// Reads the JSON value at the place, to its end or to the end of the text, and gives its
    /// string values that are not keys, unescaped.
    ///
    /// - Returns: The string values, in order.
    mutating func stringValuesOfJSONValue() -> [String] {
      var values: [String] = []
      var depth = 0
      repeat {
        guard let character = current else {
          break
        }
        if TranscriptReadableText.jsonOpeners.contains(character) {
          depth += 1
          advance()
        } else if TranscriptReadableText.jsonClosers.contains(character) {
          depth -= 1
          advance()
        } else if character == "\"" {
          advance()
          let value = readString()
          let next = nextNonWhitespace(from: index)
          let isKey = next < characters.count && characters[next] == ":"
          if !isKey, !value.isEmpty {
            values.append(value)
          }
        } else {
          advance()
        }
      } while depth > 0
      return values
    }

    /// Reads a JSON string after its opening quote, to its closing quote or to the end of the
    /// text, and unescapes it.
    ///
    /// - Returns: The unescaped string.
    private mutating func readString() -> String {
      var scalars = String.UnicodeScalarView()
      var pendingHigh: UInt32?
      while let character = current {
        advance()
        if character == "\"" {
          break
        }
        guard character == "\\", let escaped = current else {
          pendingHigh = nil
          scalars.append(contentsOf: character.unicodeScalars)
          continue
        }
        advance()
        if escaped == "u", let code = readUnicodeEscape() {
          if TranscriptReadableText.highSurrogates.contains(code) {
            pendingHigh = code
            continue
          }
          if let high = pendingHigh, TranscriptReadableText.lowSurrogates.contains(code) {
            let value =
              TranscriptReadableText.supplementaryBase
              + ((high - TranscriptReadableText.highSurrogates.lowerBound)
                << TranscriptReadableText.surrogateBits)
              + (code - TranscriptReadableText.lowSurrogates.lowerBound)
            pendingHigh = nil
            if let scalar = Unicode.Scalar(value) {
              scalars.append(scalar)
            }
            continue
          }
          pendingHigh = nil
          if let scalar = Unicode.Scalar(code) {
            scalars.append(scalar)
          }
          continue
        }
        pendingHigh = nil
        scalars.append(contentsOf: Self.unescaped(escaped).unicodeScalars)
      }
      return String(scalars)
    }

    /// Reads the four hex digits of a `\u` escape.
    ///
    /// - Returns: The code unit, or `nil` when the four characters are not hex digits. Then the
    ///   place does not move.
    private mutating func readUnicodeEscape() -> UInt32? {
      let end = index + TranscriptReadableText.unicodeEscapeLength
      guard end <= characters.count,
        let code = UInt32(String(characters[index..<end]), radix: TranscriptReadableText.hexRadix)
      else {
        return nil
      }
      index = end
      return code
    }

    /// The character of a one-character escape of JSON.
    ///
    /// - Parameter escaped: The character after the backslash.
    /// - Returns: The character. An unknown escape gives the character itself.
    private static func unescaped(_ escaped: Character) -> Character {
      switch escaped {
      case "n", "r": "\n"
      case "t", "b", "f": " "
      default: escaped
      }
    }
  }
}
