import Foundation
import FoundationModelsExtras

/// Emits an ``AgentConfiguration`` as commented block YAML (cli-plan.md
/// §5.11).
///
/// **This is the one generator, and it has four callers.** The `/config`
/// builtin prints the text; `/config export` writes it to a layer's
/// `config.yaml`, so a file can shadow each builtin default; `config show`
/// prints it,
/// with the layer of each key under `--source`; and `config init` writes
/// the defaults of a fresh `config.yaml` with it. Two front doors write
/// the same file, so they must write the same bytes, and one generator is
/// how they cannot drift. The one difference is the `profile` key:
/// `config init` leaves it out (``ProfileForm/byFit``), so the default by
/// fit applies.
///
/// The text round-trips through ``ConfigurationLoader``: it names only
/// schema keys, and it names every one of them, so the loader reads it
/// back to the same configuration. The one exception is a
/// ``ConfiguredSecret``, such as an API key: no document shows its value
/// (see ``SecretForm``).
///
/// The value tree comes from the configuration's own `Codable` encoding, so
/// the per-tool codecs (a disabled tool as `false`, the `mcp:` server list, a
/// transcript location word) each serialize exactly as the loader decodes
/// them. Every string scalar is emitted double-quoted, so a value that
/// carries YAML punctuation stays one scalar. A mapping key is plain only when
/// it is a simple word, and double-quoted in each other case, so each key
/// stays one key: a key with a colon, a `#` or a line break cannot add lines
/// to the text.
public enum ConfigurationYAML {
  /// A shape the emitter cannot serialize.
  public enum EmitError: Error, Equatable, CustomStringConvertible {
    /// The encoded configuration was not a mapping of sections.
    case notAMapping

    /// A key or a string starts with the byte order mark U+FEFF. The YAML
    /// reader (Yams, `Parser.swift`: `String(bytes:encoding: .utf8)`) drops a
    /// leading U+FEFF of each scalar, thus a parse of the text would give a
    /// different key or string, and no escape keeps it. The value is the
    /// text with the mark written as `\u{FEFF}`.
    case unkeptText(String)

    /// The text of the error.
    public var description: String {
      switch self {
      case .notAMapping:
        "the configuration is not a mapping of sections"
      case .unkeptText(let text):
        "the key or the string \"\(text)\" starts with U+FEFF, which a load of the file drops; remove it"
      }
    }
  }

  /// The byte order mark, which the YAML reader drops at the start of a scalar.
  private static let byteOrderMark: Unicode.Scalar = "\u{FEFF}"

  /// What each key line carries after its value.
  public enum KeyAnnotation: Equatable, Sendable {
    /// Nothing: the plain document `/config` prints.
    case none

    /// A trailing comment that names the layer that set the key
    /// (cli-plan.md §5.11), from the loader's per-key source map. A
    /// key with no entry names `builtin`.
    case sources([String: DotfolderStack.Source])
  }

  /// How the document holds each ``ConfiguredSecret``, such as an API key
  /// of `tools.web.apiKeys`.
  public enum SecretForm: Equatable, Sendable {
    /// Each secret key shows. A literal value shows as
    /// ``ConfiguredSecret/redactedForm``, and a reference shows as
    /// `keychain:<name>`. This is the form a person reads: `/config`
    /// and `config show`.
    case redacted

    /// No literal secret shows, and each reference shows as
    /// `keychain:<name>`, because a reference holds no key. A map with
    /// no reference is empty. This is the form of a document that goes
    /// into a layer file: `/config export` and `config init`. An empty
    /// map in a higher layer keeps the keys of the lower layers,
    /// because the layers merge by key, thus the export does not change
    /// the effective web keys. The `mcp` server list replaces the lists
    /// of the lower layers, thus a literal header of an MCP server is
    /// not in force after an export: give the header as a
    /// `keychain:<name>` reference to keep it.
    case omitted
  }

  /// How the document holds the `profile` key.
  public enum ProfileForm: Equatable, Sendable {
    /// The key shows with the name of the profile of the configuration.
    /// This is the form of `/config`, `/config export` and `config show`.
    case named

    /// The key is not in the document. Comments name the default profiles
    /// and tell that the agent uses the largest profile that fits the Mac
    /// (decision D203). This is the form of `config init`: the file does
    /// not pin a profile, and its text is the same on every Mac.
    case byFit
  }

  /// One emitted line: its text, and the dotted key path of the key it
  /// declares. A comment, a sequence item, and a key inside a sequence
  /// item declare no key path: a sequence replaces wholesale across
  /// layers, so its own key carries the whole item.
  private struct Line {
    /// The line, indented, without a newline.
    let text: String

    /// The dotted key path, or `nil` when the line declares no key.
    let keyPath: String?
  }

  /// The number of spaces one indentation level adds.
  private static let indentWidth = 2

  /// The inline text of an empty mapping.
  private static let emptyMappingText = "{}"

  /// The text between a key line and its layer annotation.
  private static let annotationPrefix = "  # "

  /// The first character of a key that the text holds with no quotes.
  private static let plainKeyStart = CharacterSet(
    charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_")

  /// Each character of a key that the text holds with no quotes.
  private static let plainKeyCharacters = plainKeyStart.union(
    CharacterSet(charactersIn: "0123456789-"))

  /// The words that YAML 1.1 reads as a Boolean or as `null`. A key that is one
  /// of them, in any case, gets quotes.
  private static let reservedWords: Set<String> = [
    "y", "n", "yes", "no", "true", "false", "on", "off", "null",
  ]

  /// The escape of each character that a double-quoted scalar cannot hold as it
  /// is, or that YAML reads as a line break.
  private static let namedEscapes: [Unicode.Scalar: String] = [
    "\\": "\\\\", "\"": "\\\"", "\n": "\\n", "\r": "\\r", "\t": "\\t",
  ]

  /// The highest value of a character that a `\xXX` escape holds.
  private static let byteEscapeLimit: UInt32 = 0xFF

  /// The `printf` form of the escape of a character up to ``byteEscapeLimit``:
  /// `\x` and two hexadecimal digits (YAML 1.1, 5.7 Escape Sequences).
  private static let byteEscapeFormat = "\\x%02X"

  /// The `printf` form of the escape of each other character that the text
  /// cannot hold as it is: `\u` and four hexadecimal digits. Each such
  /// character is below U+10000 (``printableRanges``).
  private static let unicodeEscapeFormat = "\\u%04X"

  /// The characters that a double-quoted scalar holds as they are: the
  /// printable characters of YAML 1.1 (`c-printable`, 5.1 Character Set),
  /// with no U+0085, U+2028 and U+2029, which YAML reads as a line break, and
  /// no U+FEFF, which the reader drops at the start of a scalar.
  private static let printableRanges: [ClosedRange<UInt32>] = [
    0x20...0x7E, 0xA0...0x2027, 0x202A...0xD7FF, 0xE000...0xFEFE, 0xFF00...0xFFFD,
    0x10000...0x10FFFF,
  ]

  /// The Objective-C type encoding of a double-precision float.
  private static let objCDoubleType = "d"

  /// The Objective-C type encoding of a single-precision float.
  private static let objCFloatType = "f"

  /// The top-level sections, in the order the document emits them: the
  /// order of the coding keys of ``AgentConfiguration``. The coding keys
  /// are the one list of the section names, so a new section has one
  /// place to go.
  private static let sectionOrder = AgentConfiguration.CodingKeys.allCases.map(\.stringValue)

  /// The comment printed above each top-level section, keyed by the
  /// YAML spelling of the section's coding key.
  private static let sectionComments: [String: String] = [
    AgentConfiguration.CodingKeys.profile.stringValue:
      "The model profile: the name of a profile file (profiles/<name>.yaml), such as large or small.",
    AgentConfiguration.CodingKeys.tools.stringValue:
      "The tool roster: each capability is on unless set to false.",
    AgentConfiguration.CodingKeys.compaction.stringValue:
      "The token-budget thresholds of the self-folding session.",
    AgentConfiguration.CodingKeys.repetition.stringValue:
      "The detector that stops a generate call that repeats itself.",
    AgentConfiguration.CodingKeys.theme.stringValue:
      "The appearance that a host applies: system, light or dark.",
    AgentConfiguration.CodingKeys.keymap.stringValue:
      "The key bindings of the editor of a host: cua, vim or emacs.",
    AgentConfiguration.CodingKeys.fonts.stringValue:
      "The font family and size of each role of a host: ui, display and code.",
    AgentConfiguration.CodingKeys.statusline.stringValue:
      "The status line of the chat header of a host: a preset, and changes to its modules.",
    AgentConfiguration.CodingKeys.statusbar.stringValue:
      "The status bar of the composer of a host: a preset, and changes to its modules.",
    AgentConfiguration.CodingKeys.sessions.stringValue:
      "The sessions: recap turns the one-sentence recap of each session on or off.",
    AgentConfiguration.CodingKeys.spotlight.stringValue:
      "The Spotlight items of the app: one switch for each kind of item, and enabled for all items.",
    AgentConfiguration.CodingKeys.cluster.stringValue:
      "The Mac cluster of the Router, read at the user level only: enabled, hosts, sshKey, policy "
        + "and workerDirectory.",
    AgentConfiguration.CodingKeys.profiles.stringValue:
      "The settings of each model profile, by its name: effort is the default reasoning effort of new sessions.",
  ]

  /// The YAML spelling of the `profile` section.
  private static let profileSection = AgentConfiguration.CodingKeys.profile.stringValue

  /// The comments that stand in place of the `profile` key in the
  /// ``ProfileForm/byFit`` form. They name the default profiles from the
  /// largest to the smallest, so the text is the same on every Mac.
  private static let byFitProfileComments = [
    "# No profile is set, so the agent uses the largest default profile of the marketplace that "
      + "fits this Mac: " + DefaultProfiles.names.joined(separator: ", ")
      + ". It uses \(DefaultProfiles.smallestName) when it cannot read the fit.",
    "# To select a profile, add a line such as: "
      + "\(profileSection): \"\(DefaultProfiles.smallestName)\"",
  ]

  /// The comment printed at the top of the document.
  private static let headerComment =
    "# The effective configuration. Edit and reload, or eject with /config export."

  /// Renders `configuration` as commented block YAML.
  ///
  /// - Parameters:
  ///   - configuration: The configuration to render.
  ///   - annotation: What each key line carries after its value.
  ///   - secrets: How the document holds each secret. The default,
  ///     ``SecretForm/redacted``, is the form a person reads.
  ///   - profile: How the document holds the `profile` key. The default,
  ///     ``ProfileForm/named``, shows the key.
  /// - Returns: The YAML document, newline-terminated.
  /// - Throws: ``EmitError/notAMapping`` when the encoded configuration is
  ///   not a mapping, or a `JSONEncoder`/`JSONSerialization` error.
  public static func documentText(
    for configuration: AgentConfiguration, annotation: KeyAnnotation = .none,
    secrets: SecretForm = .redacted, profile: ProfileForm = .named
  ) throws -> String {
    try lines(of: configuration, secrets: secrets, profile: profile)
      .map { annotated(line: $0, with: annotation) }
      .joined(separator: "\n") + "\n"
  }

  /// Every key path of `configuration`'s tree, dotted, in the order the
  /// document emits them. A key inside a sequence item is not listed —
  /// see ``Line``.
  ///
  /// - Parameter configuration: The configuration to walk.
  /// - Returns: The dotted key paths.
  /// - Throws: What ``documentText(for:annotation:)`` throws.
  public static func keyPaths(of configuration: AgentConfiguration) throws -> [String] {
    try lines(of: configuration, secrets: .redacted).compactMap(\.keyPath)
  }

  /// Renders the tree of one settings level as block YAML: the text that
  /// ``SettingsStore`` writes to the `config.yaml` of the level.
  ///
  /// The text holds the keys of the tree only, in key order, with no
  /// comment. A string scalar is double-quoted, thus a `keychain:<name>`
  /// reference stays the same text. The text parses back to the same
  /// tree.
  ///
  /// - Parameter root: The tree of the level: a mapping, or `.null` for a
  ///   level that sets no key.
  /// - Returns: The YAML document, newline-terminated. A level that sets no
  ///   key gives the empty mapping `{}`.
  /// - Throws: ``EmitError/notAMapping`` when `root` is a scalar or a list,
  ///   and ``EmitError/unkeptText(_:)`` for a key or a string that a parse
  ///   would not keep.
  static func levelText(of root: YAMLValue) throws -> String {
    let mapping = root == .null ? YAMLValue.dictionary([:]) : root
    guard case .dictionary(let sections) = mapping else {
      throw EmitError.notAMapping
    }
    try requireKeptTexts(in: mapping.serializationValue)
    guard !sections.isEmpty else {
      return emptyMappingText + "\n"
    }
    return childLines(of: mapping.serializationValue, keyPath: [], indent: 0)
      .map(\.text)
      .joined(separator: "\n") + "\n"
  }

  /// The text of `line` with `annotation` applied: the layer comment
  /// after a key line, and the text alone otherwise.
  ///
  /// - Parameters:
  ///   - line: The line to annotate.
  ///   - annotation: What the key line carries after its value.
  /// - Returns: The annotated text.
  private static func annotated(line: Line, with annotation: KeyAnnotation) -> String {
    switch annotation {
    case .none:
      return line.text
    case .sources(let sources):
      guard let keyPath = line.keyPath else {
        return line.text
      }
      return line.text + annotationPrefix + ConfigurationLayerName(sources[keyPath]).rawValue
    }
  }

  /// The lines of the document: the header, then each section under its
  /// comment.
  ///
  /// - Parameters:
  ///   - configuration: The configuration to render.
  ///   - secrets: How the document holds each secret.
  ///   - profile: How the document holds the `profile` key.
  /// - Returns: The lines, in document order.
  /// - Throws: ``EmitError/notAMapping`` when the encoded configuration is
  ///   not a mapping, or a `JSONEncoder`/`JSONSerialization` error.
  private static func lines(
    of configuration: AgentConfiguration, secrets: SecretForm, profile: ProfileForm = .named
  ) throws -> [Line] {
    let encoder = JSONEncoder()
    encoder.userInfo[.omitsConfiguredSecrets] = secrets == .omitted
    let encoded = try JSONSerialization.jsonObject(with: encoder.encode(configuration))
    guard let sections = encoded as? [String: Any] else {
      throw EmitError.notAMapping
    }
    return [Line(text: headerComment, keyPath: nil)]
      + sectionOrder.flatMap { section -> [Line] in
        guard let value = sections[section] else {
          return []
        }
        let comment = sectionComments[section].map { [Line(text: "# \($0)", keyPath: nil)] } ?? []
        if section == profileSection, profile == .byFit {
          return comment + byFitProfileComments.map { Line(text: $0, keyPath: nil) }
        }
        return comment
          + entryLines(
            key: section, value: completed(value: value, forSection: section),
            keyPath: [section], indent: 0)
      }
  }

  /// One section's body with every key of its schema present.
  ///
  /// The `Codable` synthesis leaves an optional property out of the
  /// encoding when it is `nil`, so `compaction.hardCeiling` and its
  /// kind would never reach the document. A person cannot edit a key
  /// they cannot see, and `config init` promises every key of the
  /// schema (cli-plan.md §5.11), so an absent key comes back here as
  /// `null` — the value the loader reads as the same absence, which
  /// keeps the round trip exact.
  ///
  /// - Parameters:
  ///   - value: The encoded section body.
  ///   - section: The section's YAML spelling.
  /// - Returns: The body with a `null` for each key the encoding left
  ///   out; `value` unchanged for a body that is not a mapping and for
  ///   the open-ended `tools:` roster and `profiles:` section, whose own
  ///   keys always encode.
  private static func completed(value: Any, forSection section: String) -> Any {
    guard let mapping = value as? [String: Any],
      let schema = AgentConfiguration.sectionSchemas[section]
    else {
      return value
    }
    let knownKeys: Set<String>
    switch schema {
    case .checked(let keys), .checkedWithRetired(let keys, _):
      knownKeys = keys
    case .toolRoster, .namedEntries, .scalar, .retired:
      return value
    }
    return mapping.merging(knownKeys.map { ($0, NSNull() as Any) }) { present, _ in present }
  }

  /// `key: value` at `indent`, with a non-scalar value continued on the
  /// following lines.
  ///
  /// - Parameters:
  ///   - key: The mapping key.
  ///   - value: The `JSONSerialization` value to emit.
  ///   - keyPath: The key path of `key`, or `nil` inside a sequence item.
  ///   - indent: The indentation level of the key.
  /// - Returns: The lines of the entry.
  private static func entryLines(key: String, value: Any, keyPath: [String]?, indent: Int) -> [Line]
  {
    leadLines(
      lead: "\(keyText(key)):", value: value, keyPath: keyPath,
      declaredKeyPath: keyPath?.joined(separator: LoadedConfiguration.keyPathSeparator),
      indent: indent)
  }

  /// A line that opens with `lead`: a scalar rides the lead on the same
  /// line, and any other value hangs under a bare lead on the following
  /// lines. The mapping entry (`key:`) and the sequence item (`-`) share
  /// this shape, and differ in the lead and in the key path alone.
  ///
  /// - Parameters:
  ///   - lead: The text that opens the line, after the indentation.
  ///   - value: The `JSONSerialization` value to emit.
  ///   - keyPath: The key path that the members of `value` extend, or `nil`
  ///     inside a sequence item.
  ///   - declaredKeyPath: The key path that the line declares, or `nil` for a
  ///     line that declares none.
  ///   - indent: The indentation level of the lead.
  /// - Returns: The lines of the value, the first one with the lead.
  private static func leadLines(
    lead: String, value: Any, keyPath: [String]?, declaredKeyPath: String?, indent: Int
  ) -> [Line] {
    let pad = indentation(atLevel: indent)
    if let scalar = scalarText(value) {
      return [Line(text: "\(pad)\(lead) \(scalar)", keyPath: declaredKeyPath)]
    }
    return [Line(text: "\(pad)\(lead)", keyPath: declaredKeyPath)]
      + childLines(of: value, keyPath: keyPath, indent: indent + 1)
  }

  /// The members of a non-empty mapping or sequence at `indent`.
  ///
  /// - Parameters:
  ///   - value: The mapping or sequence to emit.
  ///   - keyPath: The key path of `value`, or `nil` inside a sequence
  ///     item.
  ///   - indent: The indentation level of the members.
  /// - Returns: The lines of the members; none for a scalar.
  private static func childLines(of value: Any, keyPath: [String]?, indent: Int) -> [Line] {
    if let mapping = value as? [String: Any] {
      return mapping.keys.sorted().flatMap { key in
        entryLines(
          key: key, value: mapping[key] ?? NSNull(), keyPath: keyPath.map { $0 + [key] },
          indent: indent)
      }
    }
    if let sequence = value as? [Any] {
      return sequence.flatMap { sequenceItemLines(of: $0, indent: indent) }
    }
    return []
  }

  /// One block-sequence item at `indent`: a scalar rides the dash, and a
  /// mapping or nested sequence hangs under a bare dash. No line of an
  /// item declares a key path — see ``Line``.
  ///
  /// - Parameters:
  ///   - value: The item to emit.
  ///   - indent: The indentation level of the dash.
  /// - Returns: The lines of the item.
  private static func sequenceItemLines(of value: Any, indent: Int) -> [Line] {
    leadLines(lead: "-", value: value, keyPath: nil, declaredKeyPath: nil, indent: indent)
  }

  /// Checks that a parse of the text keeps each key and each string of a
  /// value: none starts with U+FEFF (``EmitError/unkeptText(_:)``).
  ///
  /// - Parameter value: The `JSONSerialization` value.
  /// - Throws: ``EmitError/unkeptText(_:)`` for the first key or string that
  ///   starts with U+FEFF.
  private static func requireKeptTexts(in value: Any) throws {
    func check(_ text: String) throws {
      guard text.unicodeScalars.first != byteOrderMark else {
        throw EmitError.unkeptText("\\u{FEFF}" + text.dropFirst())
      }
    }
    switch value {
    case let string as String:
      try check(string)
    case let mapping as [String: Any]:
      for (key, child) in mapping {
        try check(key)
        try requireKeptTexts(in: child)
      }
    case let sequence as [Any]:
      for item in sequence {
        try requireKeptTexts(in: item)
      }
    default:
      return
    }
  }

  /// The inline text of a scalar or an empty collection, or `nil` when the
  /// value needs block form on following lines.
  ///
  /// - Parameter value: The `JSONSerialization` value.
  /// - Returns: The inline text, or `nil` for a non-empty mapping or
  ///   sequence.
  private static func scalarText(_ value: Any) -> String? {
    if let number = value as? NSNumber {
      return numberText(number)
    }
    if let string = value as? String {
      return quoted(string)
    }
    if value is NSNull {
      return "null"
    }
    if let mapping = value as? [String: Any] {
      return mapping.isEmpty ? emptyMappingText : nil
    }
    if let sequence = value as? [Any] {
      return sequence.isEmpty ? "[]" : nil
    }
    return nil
  }

  /// The YAML text of a JSON number, keeping a boolean, an integer and a
  /// floating-point value distinct so the loader re-resolves each as itself.
  ///
  /// - Parameter number: The `JSONSerialization` number.
  /// - Returns: `true`/`false`, an integer, or a floating-point literal.
  private static func numberText(_ number: NSNumber) -> String {
    if CFGetTypeID(number) == CFBooleanGetTypeID() {
      return number.boolValue ? "true" : "false"
    }
    let objCType = String(cString: number.objCType)
    if objCType == objCDoubleType || objCType == objCFloatType {
      return String(number.doubleValue)
    }
    return String(number.intValue)
  }

  /// The text of a mapping key: the key with no quotes when it is a simple
  /// word, else the double-quoted scalar (``quoted(_:)``). A parse of the text
  /// gives exactly the same key.
  ///
  /// - Parameter key: The mapping key.
  /// - Returns: The text of the key.
  private static func keyText(_ key: String) -> String {
    isPlainKey(key) ? key : quoted(key)
  }

  /// Whether a key is a simple word: an ASCII letter or `_` first, then ASCII
  /// letters, digits, `_` and `-`, and not a word that YAML reads as a Boolean
  /// or as `null`. The check is on the Unicode scalars, thus a combining mark
  /// after a character is not a simple word.
  ///
  /// - Parameter key: The mapping key.
  /// - Returns: `true` when the text can hold the key with no quotes.
  private static func isPlainKey(_ key: String) -> Bool {
    guard let first = key.unicodeScalars.first, plainKeyStart.contains(first),
      key.unicodeScalars.allSatisfy(plainKeyCharacters.contains)
    else {
      return false
    }
    return !reservedWords.contains(key.lowercased())
  }

  /// A double-quoted, escaped scalar, so a value that carries a colon, a
  /// hash or a backslash stays one YAML scalar. A line break, a carriage
  /// return and a tab are escapes too, because YAML folds a line break in
  /// a double-quoted scalar into a space, and the value would change. Each
  /// character that YAML does not take in a scalar, and each character that
  /// YAML reads as a line break (U+0085, U+2028, U+2029), is a numeric escape.
  /// The escape works on the Unicode scalars, thus a combining mark after a
  /// quote does not hide the quote.
  ///
  /// - Parameter value: The string to quote.
  /// - Returns: The quoted scalar.
  private static func quoted(_ value: String) -> String {
    var escaped = ""
    for scalar in value.unicodeScalars {
      if let named = namedEscapes[scalar] {
        escaped += named
      } else if isPrintable(scalar) {
        escaped.unicodeScalars.append(scalar)
      } else if scalar.value <= byteEscapeLimit {
        escaped += String(format: byteEscapeFormat, scalar.value)
      } else {
        escaped += String(format: unicodeEscapeFormat, scalar.value)
      }
    }
    return "\"\(escaped)\""
  }

  /// Whether a double-quoted scalar can hold a character as it is: a printable
  /// character of YAML that YAML does not read as a line break.
  ///
  /// - Parameter scalar: The character.
  /// - Returns: `true` for a character of ``printableRanges``.
  private static func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
    printableRanges.contains { $0.contains(scalar.value) }
  }

  /// The indentation prefix of a level.
  ///
  /// - Parameter level: The indentation level.
  /// - Returns: The leading spaces.
  private static func indentation(atLevel level: Int) -> String {
    String(repeating: " ", count: level * indentWidth)
  }
}
