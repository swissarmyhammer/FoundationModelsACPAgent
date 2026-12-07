import Foundation
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent

/// Each mapping key and each string that ``ConfigurationYAML`` writes stays one
/// YAML scalar: a parse of the text gives exactly the same key and the same
/// string (^m9778hf).
@Suite struct ConfigurationYAMLKeyTests {
  /// Texts that a plain YAML scalar or a simple escape does not keep.
  static let texts = [
    "", " ", " a", "a ", "a b", "a: b", "a:", ":", "a # b", "#", "'", "\"", "\\", "\\n", "-", "- a",
    "?", "? a",
    "!tag", "&anchor", "*alias", "%", "@", "`", "|", ">", "{", "}", "[a]", "a,b", "<<", "=", "~",
    "null", "Null",
    "true", "False", "yes", "off", "y", "1", "-1", "0x1F", "0o7", "1.5", "1e3", ".inf", ".nan",
    "2026-12-06",
    "12:30:45", "---", "...", "a\nb", "a\r\nb", "a\rb", "a\n  b: 1", "\ta", "a\tb", "a\u{0}b",
    "a\u{1B}b",
    "a\u{7F}b", "a\u{85}b", "a\u{A0}b", "a\u{2028}b", "a\u{2029}b", "a\u{FEFF}b", "\u{FFFE}",
    "caf\u{E9}",
    "cafe\u{301}", "\u{1F980}", "\"\u{301}: 1", "\\\u{301}", "\n\u{301}", "key", "X-Api-Key",
    "tools.web",
  ]

  /// The text of a settings level keeps each key, also below a list, and each
  /// string value. The profile writer and the settings store write this text.
  @Test(arguments: texts)
  func aLevelTextKeepsEachKeyAndEachString(text: String) throws {
    let leaf = YAMLValue.dictionary([text: .string(text)])
    let tree = YAMLValue.dictionary([text: leaf, "list": .array([leaf, .string(text)])])

    let parsed = try YAMLValue.parse(ConfigurationYAML.levelText(of: tree))

    #expect(parsed == tree)
    #expect(Self.scalars(of: parsed) == Self.scalars(of: tree))
  }

  /// The document of a configuration keeps each key.
  @Test(arguments: texts)
  func aDocumentKeepsEachKey(text: String) throws {
    var configuration = AgentConfiguration()
    configuration.profiles = ProfilesConfiguration(entries: [text: ProfileSettings(effort: text)])

    let parsed = try YAMLValue.parse(ConfigurationYAML.documentText(for: configuration))

    #expect(
      parsed.value(at: ["profiles"]) == .dictionary([text: .dictionary(["effort": .string(text)])]))
  }

  /// The text of a level refuses a key or a string that starts with U+FEFF: the
  /// YAML reader drops a leading U+FEFF of each scalar, thus a load would give
  /// an other key, for example `marketplaces` for `\u{FEFF}marketplaces`. A
  /// U+FEFF that is not first stays (``texts``). Each writer of a file (the
  /// settings store, the profile store and the profile file) writes this text.
  /// `documentText(for:)` needs no such check: it shows a configuration that a
  /// load made, and a parse never gives a leading U+FEFF; its JSON step also
  /// drops one before the text is made.
  @Test(arguments: [
    YAMLValue.dictionary(["\u{FEFF}marketplaces": .bool(true)]),
    .dictionary(["tools": .dictionary(["git": .string("\u{FEFF}a")])]),
    .dictionary(["tools": .array([.dictionary(["\u{FEFF}": .null])])]),
  ])
  func aLeadingByteOrderMarkIsRefused(tree: YAMLValue) {
    #expect(throws: ConfigurationYAML.EmitError.self) {
      try ConfigurationYAML.levelText(of: tree)
    }
  }

  /// A key that is a simple word has no quotes, thus a file stays easy to read.
  @Test func aSimpleKeyHasNoQuotes() throws {
    let tree = YAMLValue.dictionary(["tools": .dictionary(["X-Api_Key2": .bool(true)])])

    #expect(try ConfigurationYAML.levelText(of: tree) == "tools:\n  X-Api_Key2: true\n")
  }

  /// The Unicode scalars of each key and each string of a tree, sorted. Two
  /// strings can be equal in Swift with different scalars.
  ///
  /// - Parameter value: The tree.
  /// - Returns: The scalars of each text.
  private static func scalars(of value: YAMLValue) -> [String] {
    func texts(of value: YAMLValue) -> [String] {
      switch value {
      case .string(let text): [text]
      case .array(let items): items.flatMap(texts(of:))
      case .dictionary(let keys): keys.flatMap { [$0.key] + texts(of: $0.value) }
      case .null, .int, .double, .bool: []
      }
    }
    return texts(of: value).map { text in
      text.unicodeScalars.map { String($0.value) }.joined(separator: " ")
    }.sorted()
  }
}
