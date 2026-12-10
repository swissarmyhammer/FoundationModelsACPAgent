import CryptoKit
import Foundation
import FoundationModelsExtras

/// The address of one configuration entry that holds a `keychain:`
/// reference (card ^m9df7c5): where the entry sends its secret.
///
/// - An http MCP server: its `url`.
/// - A stdio MCP server: its `command`, its `args` and its `env`.
/// - A web API key: its provider (the provider has fixed endpoints).
/// - The `cluster` section: its `hosts`, its `user` and its `sshKey`.
///
/// Each address also holds the `keychain:` references of its entry, so a
/// changed reference is a changed address too.
///
/// The address keeps a text that a person reads (``text``) and a digest of
/// each fact (``fingerprint``). The record file holds only these two, so it
/// holds no `env` value, no header value and no path or query of a url,
/// which can hold a token. The arguments of a stdio server show in the
/// text, so that a person sees what runs.
public struct SecretAddress: Codable, Hashable, Sendable {
  /// The text of the address that a person reads: for an http server the
  /// scheme, the host and the port of its url, the number of the segments
  /// of its path, the names of its query keys and the names of its
  /// headers; for a stdio server its command, its arguments
  /// (``shownArguments(_:)`` hides each one that looks like a secret) and
  /// the names of its env values. It holds no value of a header, an env or
  /// a query.
  public let text: String

  /// The text of the address for the log: ``text`` with no argument of a
  /// stdio server, only their number.
  public let logText: String

  /// The SHA-256 digest of each fact of the address, in hexadecimal.
  let fingerprint: String

  /// Makes an address.
  ///
  /// - Parameters:
  ///   - text: The text that a person reads.
  ///   - logText: The text for the log, or `nil` for `text`.
  ///   - facts: Each fact of the address by its name. The address keeps
  ///     only their digest.
  init(text: String, logText: String? = nil, facts: [String: String]) {
    self.text = text
    self.logText = logText ?? text
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    // A map of strings always encodes; the empty data of a failed encode
    // gives one digest for each such map, which matches no real record.
    let data = (try? encoder.encode(facts)) ?? Data()
    fingerprint = SHA256.hash(data: data).map { String(format: Self.byteFormat, $0) }.joined()
  }

  /// The separator of the items of a list in one fact, such as the
  /// arguments of a stdio server: a NUL character, which no argument of a
  /// process and no host name can hold.
  static let listSeparator = "\u{0}"

  /// The format of one byte of the digest: two lowercase hexadecimal digits.
  private static let byteFormat = "%02x"

  /// The facts of the `keychain:` references of a map of secrets, with
  /// `prefix` before each key, such as `headers.Authorization`.
  ///
  /// - Parameters:
  ///   - secrets: The map of secrets.
  ///   - prefix: The name of the map.
  /// - Returns: The plain form of each secret by its key: the reference
  ///   text, or the literal value, which only the digest keeps.
  static func facts(of secrets: [String: ConfiguredSecret], prefix: String) -> [String: String] {
    Dictionary(
      uniqueKeysWithValues: secrets.map { key, secret in
        (prefix + LoadedConfiguration.keyPathSeparator + key, secret.plainForm)
      })
  }

  /// The text of a url that a person reads: the scheme, the host and the
  /// port only. The user, the password, the path, the query and the
  /// fragment can hold a token, so they never show (``urlDetails(_:)``
  /// tells their shape).
  ///
  /// - Parameter url: The url text.
  /// - Returns: The text, or a fixed text for a value that is not a url.
  static func shownURL(_ url: String) -> String {
    guard let components = URLComponents(string: url), let host = components.host else {
      return notAURLText
    }
    var shown = URLComponents()
    shown.scheme = components.scheme
    shown.host = host
    shown.port = components.port
    return shown.string ?? notAURLText
  }

  /// The shape of the parts of a url that ``shownURL(_:)`` does not show:
  /// the number of the segments of the path, and the names of the query
  /// keys, with no value.
  ///
  /// - Parameter url: The url text.
  /// - Returns: The details, such as `path: 2 segments` and
  ///   `query keys: token, x`; none for a url with no path and no query.
  static func urlDetails(_ url: String) -> [String] {
    guard let components = URLComponents(string: url) else {
      return []
    }
    let segments = components.path.split(separator: "/").count
    let keys = Set((components.queryItems ?? []).map(\.name)).sorted()
    return (segments == 0 ? [] : ["path: \(segments) \(segments == 1 ? "segment" : "segments")"])
      + names(keys, label: "query keys")
  }

  /// The detail of a list of names, such as `headers: Authorization`, or
  /// none for no name.
  ///
  /// - Parameters:
  ///   - names: The names, in the order to show.
  ///   - label: The label of the list.
  /// - Returns: One detail, or none.
  static func names(_ names: [String], label: String) -> [String] {
    names.isEmpty ? [] : ["\(label): \(names.joined(separator: ", "))"]
  }

  /// A text with its details in parentheses, joined with `; `.
  ///
  /// - Parameters:
  ///   - base: The text.
  ///   - details: The details, or none.
  /// - Returns: The text.
  static func text(_ base: String, details: [String]) -> String {
    details.isEmpty ? base : "\(base) (\(details.joined(separator: "; ")))"
  }

  /// The text that stands for an argument that looks like a secret.
  static let hiddenText = "<hidden>"

  /// The words of a flag name or of an assignment name whose value is a
  /// secret.
  private static let secretWords = [
    "token", "key", "secret", "password", "passwd", "auth", "bearer", "credential",
  ]

  /// The short flags whose value is a secret: `-t` (a token).
  private static let secretShortFlags: Set<String> = ["-t"]

  /// The length from which an opaque argument is a secret (the order of
  /// the coordinator for card ^m9df7c5: 20 characters).
  private static let opaqueLength = 20

  /// The characters of an opaque argument: letters, digits and `_.+/=-`.
  private static let opaqueCharacters = CharacterSet.alphanumerics.union(
    CharacterSet(charactersIn: "_.+/=-"))

  /// The starts of a path, which is not a secret.
  private static let pathStarts = ["/", "./", "~"]

  /// The arguments of a stdio server as a person reads them: the one rule
  /// that hides an argument that looks like a secret (card ^m9df7c5).
  ///
  /// - The argument after a flag whose name holds a secret word (`token`,
  ///   `key`, `secret`, `password`, `passwd`, `auth`, `bearer`,
  ///   `credential`), or after `-t`, is ``hiddenText``.
  /// - A `name=value` argument whose name holds a secret word shows as
  ///   `name=<hidden>`.
  /// - A url argument with a user or a query shows its shape
  ///   (``shownURL(_:)`` and ``urlDetails(_:)``).
  /// - An argument of 20 or more characters of letters, digits and `_.+/=-`
  ///   is ``hiddenText``, unless it is a path (it starts with `/`, `./` or
  ///   `~`) or a package spec (it holds a `/`, or an `@` after its first
  ///   character). Thus `@scope/pkg` and `pkg@1.2.3` stay visible.
  ///
  /// - Parameter args: The arguments.
  /// - Returns: The arguments that a person reads, in order.
  static func shownArguments(_ args: [String]) -> [String] {
    args.enumerated().map { index, argument in
      if index > 0, isSecretFlag(args[index - 1]) {
        return hiddenText
      }
      if let equals = argument.firstIndex(of: "="), argument.first != "=",
        holdsSecretWord(String(argument[..<equals]))
      {
        return String(argument[..<equals]) + "=" + hiddenText
      }
      if let components = URLComponents(string: argument), components.host != nil,
        components.user != nil || components.password != nil || components.query != nil
      {
        return text(shownURL(argument), details: urlDetails(argument))
      }
      return isOpaque(argument) ? hiddenText : argument
    }
  }

  /// Tells if an argument is a flag whose value is a secret.
  ///
  /// - Parameter argument: The argument.
  /// - Returns: `true` for such a flag with no `=` value of its own.
  private static func isSecretFlag(_ argument: String) -> Bool {
    guard argument.hasPrefix("-"), !argument.contains("=") else {
      return false
    }
    return secretShortFlags.contains(argument) || holdsSecretWord(argument)
  }

  /// Tells if a name holds a secret word, in any case.
  ///
  /// - Parameter name: The name.
  /// - Returns: `true` when it holds one.
  private static func holdsSecretWord(_ name: String) -> Bool {
    let lowered = name.lowercased()
    return secretWords.contains { lowered.contains($0) }
  }

  /// Tells if an argument is an opaque value: long, of the opaque
  /// characters only, and not a path or a package spec.
  ///
  /// - Parameter argument: The argument.
  /// - Returns: `true` for an opaque value.
  private static func isOpaque(_ argument: String) -> Bool {
    argument.count >= opaqueLength
      && argument.unicodeScalars.allSatisfy(opaqueCharacters.contains)
      && !pathStarts.contains { argument.hasPrefix($0) }
      && !argument.contains("/")
      && !argument.dropFirst().contains("@")
  }

  /// The text of a url value that does not parse.
  static let notAURLText = "an address that is not a URL"
}

/// The level of the configuration that holds an entry with a secret.
public enum SecretAddressScope: Hashable, Sendable, Codable {
  /// The user level (and the defaults layer of the host below it).
  case user

  /// The session level of one project: the absolute path of its working
  /// directory, with each symbolic link resolved.
  case project(String)

  /// The text of the user level in the record file. A project path always
  /// starts with `/`, so the two forms never meet.
  private static let userText = "user"

  /// The scope of a project folder.
  ///
  /// - Parameter workingDirectory: The working directory of the project.
  /// - Returns: The scope, with the path of the folder with each symbolic
  ///   link resolved, so that two spellings of one folder agree.
  public static func project(of workingDirectory: URL) -> Self {
    .project(workingDirectory.standardizedFileURL.resolvingSymlinksInPath().path)
  }

  /// Decodes the scope from its one text.
  ///
  /// - Parameter decoder: The decoder.
  /// - Throws: `DecodingError` for a value that is not a string.
  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    self = text == Self.userText ? .user : .project(text)
  }

  /// Encodes the scope as one text: `user`, or the path of the project.
  ///
  /// - Parameter encoder: The encoder.
  /// - Throws: The error of the encoder.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .user:
      try container.encode(Self.userText)
    case .project(let path):
      try container.encode(path)
    }
  }
}

/// One entry of the configuration that holds a `keychain:` reference, with
/// its address now (card ^m9df7c5).
public struct SecretAddressEntry: Codable, Hashable, Sendable {
  /// The kind of an entry.
  public enum Kind: String, Codable, Hashable, Sendable {
    /// A server of the `tools.mcp` list.
    case mcpServer

    /// A key of `tools.web.apiKeys`.
    case webAPIKey

    /// The `cluster` section.
    case cluster

    /// The text that a person reads when the address of an entry of this
    /// kind is not the recorded address: the entry gets no secret until the
    /// person enters it again.
    ///
    /// - Parameters:
    ///   - name: The name of the entry.
    ///   - address: The text of the address of the entry now.
    /// - Returns: The text.
    public func changedText(name: String, address: String) -> String {
      switch self {
      case .mcpServer:
        "The address of the MCP server \u{201C}\(name)\u{201D} changed to \(address). "
          + "Enter its token again in Tools."
      case .webAPIKey:
        "The address of the web API key \u{201C}\(name)\u{201D} changed to \(address). "
          + "Enter its key again in Tools."
      case .cluster:
        "The address of the Mac cluster changed to \(address). Enter its password again in Settings."
      }
    }
  }

  /// The level that holds the entry.
  public let scope: SecretAddressScope

  /// The dotted key path of the entry, such as `tools.mcp.github`,
  /// `tools.web.apiKeys.tavily` or `cluster`.
  public let keyPath: String

  /// The kind of the entry.
  public let kind: Kind

  /// The name of the entry that a person reads: the name of the server, the
  /// name of the key, or `cluster`.
  public let name: String

  /// The address of the entry.
  public let address: SecretAddress

  /// The separator of the name and the address in a line that a person
  /// reads.
  static let lineSeparator = " \u{2192} "

  /// The line of this entry that a person reads: `github → https://…`.
  public var line: String {
    name + Self.lineSeparator + address.text
  }

  /// The line of this entry for the log: the name and the log text of the
  /// address (``SecretAddress/logText``), with no argument of a stdio
  /// server.
  var logLine: String {
    name + Self.lineSeparator + address.logText
  }

  /// Tells if this entry is the same entry as another one, at another
  /// address or the same: the same scope and the same key path.
  ///
  /// - Parameter other: The other entry.
  /// - Returns: `true` for the same entry.
  func isSameEntry(as other: SecretAddressEntry) -> Bool {
    scope == other.scope && keyPath == other.keyPath
  }
}
