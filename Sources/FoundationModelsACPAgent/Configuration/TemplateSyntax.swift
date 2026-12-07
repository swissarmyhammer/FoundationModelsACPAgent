/// The template tags of a text, as the template engine reads them: each
/// expression `{{ ... }}`, block tag `{% ... %}` and comment tag `{# ... #}`.
///
/// The scan follows the lexer of Stencil, the template engine of the settings
/// files: a tag starts at a `{` that the next character makes a `{{`, `{%` or
/// `{#`, and it ends at the first end mark (`}}`, `%}` or `#}`) after it, also
/// on a later line. A tag with no end goes to the end of the text. The scan
/// works on the Unicode scalars, as the lexer does, thus a combining mark after
/// a mark does not hide the tag.
enum TemplateSyntax {
  /// One tag of a text.
  struct Tag: Hashable, Comparable {
    /// The second character of the start of the tag: `{`, `%` or `#`.
    let kind: Unicode.Scalar

    /// The text of the tag from its start to its end, or to the end of the
    /// text for a tag with no end.
    let text: String

    /// `true` for a block tag `{% ... %}` or a comment tag `{# ... #}`.
    var isBlockOrComment: Bool {
      kind != TemplateSyntax.brace
    }

    /// Orders two tags by their kind, then by their text.
    ///
    /// - Parameters:
    ///   - lhs: A tag.
    ///   - rhs: A tag.
    /// - Returns: `true` when `lhs` comes first.
    static func < (lhs: Tag, rhs: Tag) -> Bool {
      (lhs.kind.value, lhs.text) < (rhs.kind.value, rhs.text)
    }
  }

  /// The first character of each tag.
  static let brace: Unicode.Scalar = "{"

  /// The last character of each tag.
  private static let closingBrace: Unicode.Scalar = "}"

  /// The end mark of each kind of tag, before the closing brace.
  private static let endMarks: [Unicode.Scalar: Unicode.Scalar] = ["{": "}", "%": "%", "#": "#"]

  /// The tags of a text, in the order of the text.
  ///
  /// - Parameter text: The text.
  /// - Returns: The tags.
  static func tags(in text: String) -> [Tag] {
    let scalars = Array(text.unicodeScalars)
    var tags: [Tag] = []
    var index = scalars.startIndex
    while let start = tagStart(in: scalars, from: index) {
      let kind = scalars[start + 1]
      let end = tagEnd(in: scalars, from: start, mark: endMarks[kind] ?? closingBrace)
      var tagText = ""
      tagText.unicodeScalars.append(contentsOf: scalars[start..<end])
      tags.append(Tag(kind: kind, text: tagText))
      index = end
    }
    return tags
  }

  /// Whether a text holds a template tag, also a tag with no end.
  ///
  /// - Parameter text: The text.
  /// - Returns: `true` when the text holds a tag.
  static func holdsTag(_ text: String) -> Bool {
    tagStart(in: Array(text.unicodeScalars), from: 0) != nil
  }

  /// The index of the next start of a tag.
  ///
  /// - Parameters:
  ///   - scalars: The characters of the text.
  ///   - index: The index where the search starts.
  /// - Returns: The index of the `{` of the start, or `nil`.
  private static func tagStart(in scalars: [Unicode.Scalar], from index: Int) -> Int? {
    var position = index
    while position + 1 < scalars.count {
      if scalars[position] == brace, endMarks[scalars[position + 1]] != nil {
        return position
      }
      position += 1
    }
    return nil
  }

  /// The index after the end of a tag.
  ///
  /// - Parameters:
  ///   - scalars: The characters of the text.
  ///   - start: The index of the start of the tag.
  ///   - mark: The end mark of the tag.
  /// - Returns: The index after the closing brace, or the end of the text.
  private static func tagEnd(in scalars: [Unicode.Scalar], from start: Int, mark: Unicode.Scalar)
    -> Int
  {
    var position = start
    var afterMark = false
    while position < scalars.count {
      if afterMark, scalars[position] == closingBrace {
        return position + 1
      }
      afterMark = scalars[position] == mark
      position += 1
    }
    return scalars.count
  }
}
