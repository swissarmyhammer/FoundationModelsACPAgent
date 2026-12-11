import CryptoKit
import Foundation
import FoundationModelsExtras

/// The address of one configuration entry that holds a `keychain:`
/// reference (card ^m9df7c5): where the entry sends its secret.
///
/// - An http MCP server: its `url`.
/// - A stdio MCP server: its `command`, its `args` and its `env`.
/// - A web API key: its provider (the provider has fixed endpoints).
/// - The `cluster` section: its `hosts`, its `user` and its `sshKey`. The
///   hosts of the cluster are not bound now (``SecretAddressEntry/Kind/bound``).
/// - A secret key of the `cluster` section with a free item name (D101): the
///   item name (``SecretAddressEntry/Kind/clusterItem``).
///
/// Each address also holds the `keychain:` references of its entry, so a
/// changed reference is a changed address too.
///
/// The address keeps a text that a person reads (``text``) and a digest of
/// each fact (``fingerprint``). The text shows only what cannot hold a
/// secret by its shape: the scheme, the host and the port of a url; the
/// name of the program of a stdio server and the numbers of its arguments
/// and of its environment names; the host names of the cluster; the
/// provider of a web key. The digest covers the full address, so a change
/// of a part that the text does not show still changes the address. Two
/// addresses are equal when their digests are equal: the text is never
/// part of the equality, so a change of the display keeps each record.
public struct SecretAddress: Codable, Hashable, Sendable {
  /// The text of the address that a person reads. It holds no part that
  /// can hold a secret.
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

  /// Tells if two addresses are equal: the same digest of their facts. The
  /// text is not compared.
  ///
  /// - Parameters:
  ///   - lhs: An address.
  ///   - rhs: Another address.
  /// - Returns: `true` for the same digest.
  public static func == (lhs: SecretAddress, rhs: SecretAddress) -> Bool {
    lhs.fingerprint == rhs.fingerprint
  }

  /// Hashes the digest of the facts, and not the text.
  ///
  /// - Parameter hasher: The hasher.
  public func hash(into hasher: inout Hasher) {
    hasher.combine(fingerprint)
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
  /// fragment can hold a token, so they never show.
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

    /// The `cluster` section: its hosts. It is not in ``bound`` now.
    case cluster

    /// One secret key of the `cluster` section that names a free item (D101):
    /// the address is the item name (review of 7ed85c9e, finding F1). The
    /// own item `cluster-<key>` needs no record, and an item that another key
    /// owns or names is refused by the rules of the items (card ^42v3rrv).
    case clusterItem

    /// The kinds whose secret is bound to its address: the one place of
    /// the exemption of the cluster.
    ///
    /// The HOSTS of the `cluster` section are not bound until the app has a
    /// repair path for them (the interim decision of 2026-12-10). With that
    /// bind, a changed host list turned the cluster off, and the app had no
    /// way to turn it on again. Thus ``cluster`` gets no record, no refusal,
    /// no warning and no doctor error, as before card ^m9df7c5. A cluster
    /// entry in a record file is ignored. The code of that bind stays: add
    /// ``cluster`` to this list to bind the hosts again.
    ///
    /// The ITEM NAMES of the cluster secrets are bound (``clusterItem``,
    /// review of 7ed85c9e, finding F1). Each secret of the cluster
    /// (`password`, `adminPassword`, `sshKeyPassphrase`) resolves only from
    /// its own item `cluster-<key>`, or from a free item name that a person
    /// wrote for that key, or that the first load of the home found in the
    /// file. A hand edit or a model to another item name turns the cluster
    /// off. The rules of the items (card ^42v3rrv) still apply, and a write
    /// that is not a person's can give a cluster secret only its own item
    /// (``SecretItemName/modelOwnItemKeyPaths``).
    ///
    /// What stays open until the repair path lands: a model's change of the
    /// hosts sends each cluster secret that resolves (its own item, or an
    /// item that a person recorded) to the new host, as at a8047616.
    static let bound: Set<Kind> = [.mcpServer, .webAPIKey, .clusterItem]

    /// Tells if the secret of an entry of this kind is bound to its address
    /// (``bound``).
    var isBound: Bool {
      Self.bound.contains(self)
    }

    /// The text that a person reads when the address of an entry of this
    /// kind is not the recorded address: the one text of the warning, the
    /// doctor and the `problems` query. An MCP server and a web API key get
    /// no secret until the person enters it again in Tools. The app has no
    /// place for the cluster, thus its text says only what happened: the
    /// cluster is off for the start. The text of ``cluster`` shows only while
    /// it is in ``bound``. The text of ``clusterItem`` names no item: only the
    /// correction of the doctor names it.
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
        "The hosts of the cluster changed to \(address). The cluster is off."
      case .clusterItem:
        "The cluster setting \u{201C}\(name)\u{201D} names a Keychain item that you didn\u{2019}t set. "
          + "The cluster is off."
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

  /// Tells if two entries are equal: the same scope, key path, kind and
  /// address digest. The name and the text are not compared.
  ///
  /// - Parameters:
  ///   - lhs: An entry.
  ///   - rhs: Another entry.
  /// - Returns: `true` for equal entries.
  public static func == (lhs: SecretAddressEntry, rhs: SecretAddressEntry) -> Bool {
    lhs.scope == rhs.scope && lhs.keyPath.hasSameBytes(as: rhs.keyPath) && lhs.kind == rhs.kind
      && lhs.address == rhs.address
  }

  /// Hashes the scope, the key path, the kind and the address digest.
  ///
  /// - Parameter hasher: The hasher.
  public func hash(into hasher: inout Hasher) {
    hasher.combine(scope)
    hasher.combine(keyPath)
    hasher.combine(kind)
    hasher.combine(address)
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
