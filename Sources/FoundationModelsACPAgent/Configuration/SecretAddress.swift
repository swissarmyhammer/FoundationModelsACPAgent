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
/// holds no literal `env` value, no argument and no full url, which can hold
/// a token.
public struct SecretAddress: Codable, Hashable, Sendable {
  /// The text of the address that a person reads, for example the url of
  /// an http server with no user, no query and no fragment, or the command
  /// of a stdio server. It holds no secret value.
  public let text: String

  /// The SHA-256 digest of each fact of the address, in hexadecimal.
  let fingerprint: String

  /// Makes an address.
  ///
  /// - Parameters:
  ///   - text: The text that a person reads.
  ///   - facts: Each fact of the address by its name. The address keeps
  ///     only their digest.
  init(text: String, facts: [String: String]) {
    self.text = text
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

  /// The text of a url that a person reads: the scheme, the host, the port
  /// and the path, with no user, no password, no query and no fragment,
  /// which can hold a token.
  ///
  /// - Parameter url: The url text.
  /// - Returns: The text, or a fixed text for a value that is not a url.
  static func shownURL(_ url: String) -> String {
    guard let components = URLComponents(string: url), components.host != nil,
      let shown = components.removingSecretParts().string
    else {
      return notAURLText
    }
    return shown
  }

  /// The text of a url value that does not parse.
  static let notAURLText = "an address that is not a URL"
}

extension URLComponents {
  /// These components with no user, no password, no query and no fragment.
  ///
  /// - Returns: The components.
  fileprivate func removingSecretParts() -> URLComponents {
    var components = self
    components.user = nil
    components.password = nil
    components.query = nil
    components.fragment = nil
    return components
  }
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
    /// - Parameter name: The name of the entry.
    /// - Returns: The text.
    public func changedText(name: String) -> String {
      switch self {
      case .mcpServer:
        "The address of the MCP server \u{201C}\(name)\u{201D} changed. Enter its token again in Tools."
      case .webAPIKey:
        "The address of the web API key \u{201C}\(name)\u{201D} changed. Enter its key again in Tools."
      case .cluster:
        "The address of the Mac cluster changed. Enter its password again in Settings."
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

  /// Tells if this entry is the same entry as another one, at another
  /// address or the same: the same scope and the same key path.
  ///
  /// - Parameter other: The other entry.
  /// - Returns: `true` for the same entry.
  func isSameEntry(as other: SecretAddressEntry) -> Bool {
    scope == other.scope && keyPath == other.keyPath
  }
}
