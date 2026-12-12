import Foundation
import FoundationModelsExtras
import FoundationModelsMultitool
import FoundationModelsSkills

// MARK: - The per-tool codec

/// The option type of one mapping-bodied `tools:` entry.
/// The body is the tool package's own option type — there is no `enabled:`
/// key, because `false` sits outside the body — and `init()` is the
/// defaults an enabling shape (`absent`, `{}`, null, `true`) gives. The
/// exceptions are the ``SwitchableToolOptions`` bodies, which also take
/// `enabled:`.
public protocol ToolSectionOptions: Codable, Equatable, Sendable {
  /// The defaults the tool gets when the config enables it without a body.
  init()
}

/// The option type of a tool body that also takes `enabled:`, so that a
/// config can say `tools.<name>.enabled: false` beside the scalar
/// `<name>: false` of the shared codec. ``WebToolOptions`` and
/// ``SwitchOnlyToolOptions`` are these bodies.
public protocol SwitchableToolOptions: ToolSectionOptions {
  /// Whether the capability mounts.
  var enabled: Bool { get }
}

extension SingleValueDecodingContainer {
  /// The scalar probe of a `tools:` entry: the codec first checks for a
  /// scalar boolean,
  /// then decodes the body. `nil` means the value is not a boolean.
  var scalarBooleanFlag: Bool? {
    try? decode(Bool.self)
  }
}

extension Encoder {
  /// Encodes one `tools:` entry: `false` for an entry that is off, and the
  /// body for an entry that is on. The entry types (``ToolSection`` and
  /// ``MCPToolSection``) share this one write, so the way a disabled entry
  /// is written cannot differ.
  ///
  /// - Parameter body: The body of an entry that is on, or `nil` for an
  ///   entry that is off.
  /// - Throws: The error of the encoder.
  func encodeToolSection<Body: Encodable>(body: Body?) throws {
    var container = singleValueContainer()
    if let body {
      try container.encode(body)
    } else {
      try container.encode(false)
    }
  }
}

/// One tool's decoded `tools:` entry. One rule, five
/// shapes: an absent key, `{}`, null and `true` each give `.enabled` with
/// the option defaults; a mapping body gives `.enabled` with the decoded
/// options; and a scalar `false` gives `.disabled`. Absent and null decode
/// at the section level through `decodeIfPresent`, so this codec sees the
/// other three shapes.
public enum ToolSection<Options: ToolSectionOptions>: Codable, Equatable, Sendable {
  /// The tool is off: it is not constructed and never reaches the model.
  case disabled

  /// The tool is on, with these options.
  case enabled(Options)

  /// Decodes the scalar boolean first, then the mapping body.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = container.scalarBooleanFlag {
      self = flag ? .enabled(Options()) : .disabled
      return
    }
    self = .enabled(try container.decode(Options.self))
  }

  /// Encodes `false` for `.disabled` and the option body for `.enabled`.
  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .disabled:
      try encoder.encodeToolSection(body: Options?.none)
    case .enabled(let options):
      try encoder.encodeToolSection(body: options)
    }
  }
}

// MARK: - The option bodies

/// The `tools.files:` body — the three flags and the exclude list of
/// `withFiles(root:additionalRoots:readOnly:allowSymlinks:recordsChanges:excludePatterns:folderWatch:)`
/// that config may set. The root set is session state, not
/// config, so it is not here.
///
/// ```yaml
/// tools:
///   files:
///     exclude:
///       - .acp-agent/
///       - build/
/// ```
public struct FilesToolOptions: ToolSectionOptions, KeyCheckedSection {
  /// Whether the writing verbs are refused.
  public var readOnly: Bool

  /// Whether a path may traverse a symbolic link.
  public var allowSymlinks: Bool

  /// Whether each change is recorded for the session.
  public var recordsChanges: Bool

  /// The exclude patterns, in gitignore syntax, that the search verbs of
  /// the files capability (`files.search`, `files.list` and each other verb
  /// that walks a tree) skip. A read or a write of an explicit path does
  /// not change, and a call that sets `respectGitIgnore: false` does not
  /// turn these patterns off.
  ///
  /// `nil` means that no layer set the key. ``ConfigurationLoader`` then
  /// puts in ``defaultExclude(dotfolderName:)``, thus a loaded
  /// configuration holds the list in effect. A list replaces the default,
  /// and an empty list turns the exclusion off. A configuration that does
  /// not come from the loader and keeps `nil` excludes no path.
  public var exclude: [String]?

  /// The YAML spelling of each key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case readOnly, allowSymlinks, recordsChanges, exclude
  }

  /// Makes options; each omitted flag keeps the builder call's default,
  /// which is `false`, and an omitted exclude list is `nil`.
  public init(
    readOnly: Bool = false, allowSymlinks: Bool = false, recordsChanges: Bool = false,
    exclude: [String]? = nil
  ) {
    self.readOnly = readOnly
    self.allowSymlinks = allowSymlinks
    self.recordsChanges = recordsChanges
    self.exclude = exclude
  }

  /// The defaults: writable, no symlink traversal, no change recording,
  /// and no exclude list set.
  public init() {
    self.init(readOnly: false)
  }

  /// Decodes each present key and keeps the default for each absent one.
  public init(from decoder: any Decoder) throws {
    self.init()
    let container = try decoder.container(keyedBy: CodingKeys.self)
    readOnly = try container.decodeIfPresent(Bool.self, forKey: .readOnly) ?? readOnly
    allowSymlinks =
      try container.decodeIfPresent(Bool.self, forKey: .allowSymlinks) ?? allowSymlinks
    recordsChanges =
      try container.decodeIfPresent(Bool.self, forKey: .recordsChanges) ?? recordsChanges
    exclude = try container.decodeIfPresent([String].self, forKey: .exclude)
  }

  /// The default exclude list of a host whose dotfolder is `.<name>/`:
  /// the dotfolder itself, which holds the transcripts of the agent. The
  /// search verbs then do not give the agent its own earlier output as a
  /// search result.
  ///
  /// - Parameter name: The dotfolder name of the host, such as
  ///   `acp-agent`.
  /// - Returns: The one gitignore pattern `.<name>/`.
  public static func defaultExclude(dotfolderName name: DotfolderName) -> [String] {
    [".\(name.rawValue)/"]
  }
}

/// The `tools.shell:` body — the one option of the shell capability that
/// config may set: the directory of its shell store. The chunk stream and
/// the session id are runtime wiring, so neither of them is here.
public struct ShellToolOptions: ToolSectionOptions, KeyCheckedSection {
  /// Where the shell capability stores command output, or `nil` for the
  /// shell store of the project in the local root of the home
  /// (``AgentHome/shellStoreDirectory(of:)``). The sessions of one store
  /// directory share one store.
  ///
  /// Only the user can read the log of the store. The agent does not change
  /// the mode of a folder that is there, or of another file in it. The
  /// default folder of the project is the folder of the agent, also when this
  /// value names it.
  public var storeDirectory: URL?

  /// The YAML spelling of each key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case storeDirectory
  }

  /// Makes options with the store directory stated.
  public init(storeDirectory: URL?) {
    self.storeDirectory = storeDirectory
  }

  /// The default: the capability's own store location.
  public init() {
    self.init(storeDirectory: nil)
  }

  /// Decodes `storeDirectory` from a path string when present.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    storeDirectory = try container.decodeIfPresent(String.self, forKey: .storeDirectory)
      .map { URL(fileURLWithPath: $0, isDirectory: true) }
  }

  /// Encodes the same path string `init(from:)` reads.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(storeDirectory?.path, forKey: .storeDirectory)
  }
}

/// The `tools.codeContext:` body. The workspace root is the session working
/// directory and the embedder is the profile's embedding slot, so neither is
/// here.
public struct CodeContextToolOptions: ToolSectionOptions, KeyCheckedSection {
  /// Whether a language server that is not installed is installed
  /// automatically.
  public var autoInstall: Bool

  /// Whether the index embeds each chunk with the profile's embedding
  /// slot, which is what the `search` verb of the `code` tool ranks with. The embedding
  /// pass of a large repository is long, and it uses the same GPU as the
  /// model. With `false`, the context gets no embedder, so the index calls
  /// no model: each other verb works, and `search` answers with an
  /// error that says the embedding layer is off.
  public var semanticSearch: Bool

  /// The YAML spelling of each key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case autoInstall, semanticSearch
  }

  /// Makes options with each policy stated.
  public init(autoInstall: Bool = true, semanticSearch: Bool = true) {
    self.autoInstall = autoInstall
    self.semanticSearch = semanticSearch
  }

  /// The defaults: automatic install is on, as in the code context
  /// package, and semantic search is on.
  public init() {
    self.init(autoInstall: true)
  }

  /// Decodes each present key and keeps the default for each absent one.
  public init(from decoder: any Decoder) throws {
    self.init()
    let container = try decoder.container(keyedBy: CodingKeys.self)
    autoInstall = try container.decodeIfPresent(Bool.self, forKey: .autoInstall) ?? autoInstall
    semanticSearch =
      try container.decodeIfPresent(Bool.self, forKey: .semanticSearch) ?? semanticSearch
  }
}

/// The name of one key of the `tools.web.apiKeys` map. Each name selects one
/// keyed search provider of the Multitool web capability (task ^ba231ka).
///
/// The cases are in the order of the Multitool provider table. The agent
/// does not set the provider order: a key only adds its provider, and
/// Multitool puts the providers in its table order.
public enum WebAPIKeyName: String, CaseIterable, Hashable, Sendable {
  /// The Brave Search API.
  case brave
  /// The Tavily search API.
  case tavily
  /// The Exa search API.
  case exa
  /// The Serper search API.
  case serper
  /// The Kagi search API.
  case kagi
  /// The base URL of a SearXNG instance that the user runs. It is not a
  /// key, but it selects a provider in the same way.
  case searxngURL

  /// The environment variable that Multitool reads for this provider. A
  /// configured value is put into the environment under this name, and it
  /// wins over the process environment.
  public var environmentVariable: String {
    switch self {
    case .brave: "BRAVE_SEARCH_API_KEY"
    case .searxngURL: "SEARXNG_URL"
    case .tavily, .exa, .serper, .kagi: rawValue.uppercased() + "_API_KEY"
    }
  }

  /// Each valid key name, in the provider table order. An error that
  /// refuses an unknown name lists them.
  public static var validNames: [String] {
    allCases.map(\.rawValue)
  }
}

/// The `tools.web:` body (task ^ba231ka): whether the web capability mounts,
/// and the API keys that select keyed search providers.
///
/// ```yaml
/// tools:
///   web:
///     enabled: true
///     apiKeys:
///       tavily: tvly-...
/// ```
///
/// The web body has an `enabled:` key, so that a config can say
/// `tools.web.enabled: false`. The scalar `web: false` of the shared codec
/// turns the tool off too.
///
/// No form of this type shows a key value: each key is a
/// ``ConfiguredSecret``: a literal, or a `keychain:<name>` reference whose
/// value ``ConfigurationLoader`` gets from its ``SecretStore``. An encoder
/// that sets ``Swift/CodingUserInfoKey/omitsConfiguredSecrets`` gets an
/// `apiKeys` map with the references only.
public struct WebToolOptions: SwitchableToolOptions, KeyCheckedSection {
  /// Whether the web capability mounts.
  public var enabled: Bool

  /// The configured API keys, by provider key name.
  public var apiKeys: [WebAPIKeyName: ConfiguredSecret]

  /// The YAML spelling of each key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case enabled, apiKeys
  }

  /// The keys whose value is a mapping of ``ConfiguredSecret`` values: each key of such a mapping
  /// is a secret key of the `settings` engine (``SettingsSecretKeys``).
  static let secretMapKeys: [CodingKeys] = [.apiKeys]

  /// Makes options.
  ///
  /// - Parameters:
  ///   - enabled: Whether the web capability mounts. The default is `true`.
  ///   - apiKeys: The configured API keys. The default is none, thus the
  ///     keys come from the process environment alone.
  public init(enabled: Bool = true, apiKeys: [WebAPIKeyName: ConfiguredSecret] = [:]) {
    self.enabled = enabled
    self.apiKeys = apiKeys
  }

  /// The defaults: on, with no configured key.
  public init() {
    self.init(enabled: true)
  }

  /// Decodes each present key and keeps the default for each absent one.
  /// A key name of `apiKeys` that is not a ``WebAPIKeyName`` is an error
  /// that names the valid names.
  public init(from decoder: any Decoder) throws {
    self.init()
    let container = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
    let named =
      try container.decodeIfPresent([String: ConfiguredSecret].self, forKey: .apiKeys) ?? [:]
    apiKeys = try Dictionary(
      uniqueKeysWithValues: named.map { name, secret in
        guard let keyName = WebAPIKeyName(rawValue: name) else {
          throw DecodingError.dataCorruptedError(
            forKey: .apiKeys, in: container,
            debugDescription: ConfigurationError.unknownMapKey(
              section: Self.apiKeysSection, key: name, validKeys: WebAPIKeyName.validNames
            ).description)
        }
        return (keyName, secret)
      })
  }

  /// Encodes `enabled`, and each key name with the shown form of its
  /// value: `keychain:<name>` for a reference, and the redacted form for a
  /// literal. With ``Swift/CodingUserInfoKey/omitsConfiguredSecrets`` set,
  /// the `apiKeys` map holds the references only.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(enabled, forKey: .enabled)
    let written = encoder.writtenSecrets(apiKeys)
    try container.encode(
      Dictionary(uniqueKeysWithValues: written.map { ($0.key.rawValue, $0.value) }),
      forKey: .apiKeys)
  }

  /// The dotted section of the `apiKeys` map, such as an error names.
  static var apiKeysSection: String {
    ToolsConfiguration.dottedSection(ToolsConfiguration.CodingKeys.web.stringValue)
      + LoadedConfiguration.keyPathSeparator + CodingKeys.apiKeys.stringValue
  }

  /// The process environment with each configured key put in under the
  /// variable of its provider. A configured key wins over the process
  /// environment for the same variable. A reference that has no value puts
  /// nothing in, thus it never gives an empty key.
  ///
  /// - Parameter processEnvironment: The environment of the process.
  /// - Returns: The environment that the web capability reads its keys
  ///   from.
  public func environment(mergedOver processEnvironment: [String: String]) -> [String: String] {
    processEnvironment.merging(
      apiKeys.compactMap { name, secret in secret.value.map { (name.environmentVariable, $0) } }
    ) { _, configured in configured }
  }

  /// These options with the value of each `keychain:<name>` reference
  /// from `store`. A literal key does not change.
  ///
  /// A reference to the item of another key (``SecretItemName``), a
  /// reference with no item, or a reference whose lookup throws, is left
  /// out, thus its key acts as not set. A reference to another item adds
  /// one ``ConfigurationWarning/otherItemSecret(keyPath:reference:ownItem:)``.
  /// A reference with no item adds one
  /// ``ConfigurationWarning/unresolvedSecret(keyPath:reference:)`` to
  /// `warnings`. A reference whose lookup throws adds one
  /// ``ConfigurationWarning/unreadableSecret(keyPath:reference:)``. The
  /// warnings come in the provider table order. No warning holds a value.
  ///
  /// A key whose address is not in the record of the addresses of the
  /// secrets (card ^m9df7c5) acts as not set, and adds one
  /// ``ConfigurationWarning/secretAddressChanged(keyPath:kind:name:address:)``.
  ///
  /// - Parameters:
  ///   - store: The store that gives the value of each reference.
  ///   - secretGuard: The rules of the references that span more than one
  ///     key: a key with an item that two or more keys name acts as not set,
  ///     and so does a key with an address that the record does not hold.
  ///   - warnings: The warnings of the load. This adds one warning for
  ///     each reference that has no value.
  /// - Returns: The options with each reference resolved.
  func resolvingSecrets(
    through store: any SecretStore, secretGuard: SecretReferenceGuard,
    warnings: inout [ConfigurationWarning]
  ) -> WebToolOptions {
    var resolved = self
    for name in WebAPIKeyName.allCases {
      if let refusal = secretGuard.addressRefusal(of: Self.keyPath(of: name)) {
        warnings.append(refusal)
        resolved.apiKeys[name] = nil
        continue
      }
      resolved.apiKeys[name] = apiKeys[name]?.resolved(
        through: store, keyPath: Self.keyPath(of: name), ownItem: SecretItemName.webAPIKey(name),
        sharedNames: secretGuard.sharedNames, warnings: &warnings)
    }
    return resolved
  }

  /// The dotted key path of one key of the `apiKeys` map, such as
  /// `tools.web.apiKeys.tavily`.
  ///
  /// - Parameter name: The key name.
  /// - Returns: The key path.
  static func keyPath(of name: WebAPIKeyName) -> String {
    apiKeysSection + LoadedConfiguration.keyPathSeparator + name.rawValue
  }
}

extension WebToolOptions: CustomStringConvertible {
  /// Whether the tool is on, and the configured key names. It never
  /// shows a key value.
  public var description: String {
    let names = WebAPIKeyName.allCases.filter { apiKeys[$0] != nil }.map(\.rawValue)
    return "WebToolOptions(enabled: \(enabled), apiKeys: [\(names.joined(separator: ", "))])"
  }
}

extension ToolSection where Options: SwitchableToolOptions {
  /// The options of a section that mounts the capability, or `nil` when
  /// the section is off by either shape: the scalar `<name>: false`, or
  /// the body `<name>: {enabled: false}`.
  public var mountedOptions: Options? {
    guard case .enabled(let options) = self, options.enabled else {
      return nil
    }
    return options
  }
}

/// The body of a tool section whose only key is `enabled`: whether the
/// capability mounts. The capability is on by default, and the scalar
/// `<name>: false` of the shared codec turns it off too.
/// ``EnvironmentToolOptions`` is a name of this type.
public struct SwitchOnlyToolOptions: SwitchableToolOptions, KeyCheckedSection {
  /// Whether the capability mounts.
  public var enabled: Bool

  /// The YAML spelling of each key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case enabled
  }

  /// Makes options.
  ///
  /// - Parameter enabled: Whether the capability mounts. The default is
  ///   `true`.
  public init(enabled: Bool = true) {
    self.enabled = enabled
  }

  /// The defaults: on.
  public init() {
    self.init(enabled: true)
  }

  /// Decodes `enabled` when present, and keeps the default when absent.
  public init(from decoder: any Decoder) throws {
    self.init()
    let container = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
  }
}

/// The `tools.environment:` body: whether the environment capability mounts.
///
/// ```yaml
/// tools:
///   environment:
///     enabled: true
/// ```
///
/// The GraphQL group `environment` — its fields `variables`, `os` and `now` —
/// only reads the process, thus the capability is on by default (the user
/// decided this on 2026-10-09). `variables` gives the model each variable of
/// the agent process, secrets too: set `enabled: false` to keep them out of
/// the model context. The section has no variable filter.
public typealias EnvironmentToolOptions = SwitchOnlyToolOptions

// MARK: - The mcp entry

/// One config-derived MCP server entry: a name and
/// exactly one transport. `env` and `headers` are YAML mappings here; the
/// MCP composition changes them into the wire's `{name, value}` pairs.
///
/// Each `env` and `headers` value is a ``ConfiguredSecret`` (ACPA-18,
/// D98(d)): a literal, or a `keychain:<name>` reference whose value
/// ``ConfigurationLoader`` gets from its ``SecretStore``. Each document
/// shows a reference as `keychain:<name>`. A literal header shows as
/// ``ConfiguredSecret/redactedForm``, because a header carries a token, and
/// a document for a layer file writes no literal header. A literal env value
/// shows as it is, because an env value is often not a secret, for example
/// `PATH`.
public struct MCPServerConfiguration: Codable, Equatable, Sendable, KeyCheckedSection {
  /// How a server is reached. There are two transports:
  /// stdio and http. v2 removed `sse`, and the ACP tunnel is
  /// unstable-schema only.
  public enum Transport: Equatable, Sendable {
    /// A spawned subprocess speaking stdio. The command must be an
    /// absolute path; the MCP composition enforces that at spawn, and
    /// `env` layers onto the inherited environment.
    case stdio(command: String, args: [String], env: [String: ConfiguredSecret])

    /// A remote endpoint speaking http, with the headers carrying any
    /// authorization.
    case http(url: String, headers: [String: ConfiguredSecret])
  }

  /// The server's name — the noun its tools mount under, as
  /// `tools.<name>.<verb>`.
  public var name: String

  /// How the server is reached.
  public var transport: Transport

  /// True (the default) when the agent connects the server. A server that
  /// is turned off stays in the file and does not connect.
  public var enabled: Bool

  /// The tags of the server. They are labels for a person and a model: the
  /// connect does not read them. The file keeps them in the order that the
  /// registry of the servers gave (``MCPServerEntry/tags``).
  public var tags: [String]

  /// The YAML spelling of each key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case name, command, args, env, url, headers, enabled, tags
  }

  /// The keys whose value is a mapping of ``ConfiguredSecret`` values: each key of such a mapping
  /// is a secret key of the `settings` engine (``SettingsSecretKeys``).
  static let secretMapKeys: [CodingKeys] = [.headers, .env]

  /// Makes a server entry.
  ///
  /// - Parameters:
  ///   - name: The name of the server.
  ///   - transport: How the server is reached.
  ///   - enabled: True (the default) when the agent connects the server.
  ///   - tags: The tags of the server. The default is none.
  public init(name: String, transport: Transport, enabled: Bool = true, tags: [String] = []) {
    self.name = name
    self.transport = transport
    self.enabled = enabled
    self.tags = tags
  }

  /// Decodes the entry. Exactly one of `command` and `url` picks the
  /// transport, and each remaining key must belong to that transport.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
    let command = try container.decodeIfPresent(String.self, forKey: .command)
    let url = try container.decodeIfPresent(String.self, forKey: .url)
    switch (command, url) {
    case (let command?, nil):
      try Self.check(container, excludes: .headers, forTransport: "command")
      transport = .stdio(
        command: command,
        args: try container.decodeIfPresent([String].self, forKey: .args) ?? [],
        env: try container.decodeIfPresent([String: ConfiguredSecret].self, forKey: .env) ?? [:])
    case (nil, let url?):
      try Self.check(container, excludes: .args, forTransport: "url")
      try Self.check(container, excludes: .env, forTransport: "url")
      transport = .http(
        url: url,
        headers: try container.decodeIfPresent([String: ConfiguredSecret].self, forKey: .headers)
          ?? [:])
    case (nil, nil), (.some, .some):
      throw DecodingError.dataCorruptedError(
        forKey: .command, in: container,
        debugDescription:
          "mcp server \"\(name)\" must set exactly one of command (stdio) and url (http)")
    }
  }

  /// Encodes the same keys `init(from:)` reads. A reference encodes as
  /// `keychain:<name>`, and never as its value. A literal header encodes as
  /// the redacted form, and with
  /// ``Swift/CodingUserInfoKey/omitsConfiguredSecrets`` set, the `headers`
  /// map holds the references only. A literal env value encodes as the
  /// redacted form in a document that a person reads (`/config`,
  /// `config show`, card ^42v3rrv), and as it is in a document for a layer
  /// file, where the server needs it.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(name, forKey: .name)
    switch transport {
    case .stdio(let command, let args, let env):
      try container.encode(command, forKey: .command)
      try container.encode(args, forKey: .args)
      try container.encode(
        env.mapValues { encoder.omitsConfiguredSecrets ? $0.plainForm : $0.shownForm },
        forKey: .env)
    case .http(let url, let headers):
      try container.encode(url, forKey: .url)
      try container.encode(encoder.writtenSecrets(headers), forKey: .headers)
    }
    if !enabled {
      try container.encode(enabled, forKey: .enabled)
    }
    if !tags.isEmpty {
      try container.encode(tags, forKey: .tags)
    }
  }

  /// This entry with the value of each `keychain:<name>` reference of its
  /// `env` or `headers` map from `store`. A literal does not change.
  ///
  /// A reference to the Keychain item of another key (``SecretItemName``,
  /// card ^42v3rrv) leaves out the whole server: the server is not
  /// connected, so no secret of another key goes to its host. Each such
  /// reference adds one
  /// ``ConfigurationWarning/otherItemSecret(keyPath:reference:ownItem:)``.
  /// A reference with no value leaves out only its variable or header,
  /// and the server stays. It adds one warning, whose key path names the
  /// server and the key, such as `tools.mcp.github.headers.Authorization`.
  ///
  /// - Parameters:
  ///   - store: The store that gives the value of each reference.
  ///   - sharedNames: The items that two or more keys name; a server with
  ///     one of them is not connected.
  ///   - warnings: The warnings of the load.
  /// - Returns: The entry with each reference resolved, or `nil` when a
  ///   reference names the item of another key.
  func resolvingSecrets(
    through store: any SecretStore, sharedNames: Set<String>,
    warnings: inout [ConfigurationWarning]
  ) -> MCPServerConfiguration? {
    var entryWarnings: [ConfigurationWarning] = []
    var resolved = self
    switch transport {
    case .stdio(let command, let args, let env):
      resolved.transport = .stdio(
        command: command, args: args,
        env: env.resolvingSecrets(
          through: store, section: keyPath(of: .env), ownItem: ownItem(of: MCPSecretKey.env),
          sharedNames: sharedNames, warnings: &entryWarnings))
    case .http(let url, let headers):
      resolved.transport = .http(
        url: url,
        headers: headers.resolvingSecrets(
          through: store, section: keyPath(of: .headers),
          ownItem: ownItem(of: MCPSecretKey.header), sharedNames: sharedNames,
          warnings: &entryWarnings))
    }
    warnings += entryWarnings
    let refused = entryWarnings.contains { $0.isOtherItemSecret || $0.isSharedSecret }
    return refused ? nil : resolved
  }

  /// Gives the own item of one key of a map of this entry.
  ///
  /// - Parameter secretKey: Makes the kind of the secret from the key of
  ///   the map.
  /// - Returns: The function from the key of the map to its own item, or to
  ///   `nil` when the server owns no item (``SecretItemName/mcpServerOwnItem(_:_:)``).
  private func ownItem(of secretKey: @escaping (String) -> MCPSecretKey) -> (String) -> String? {
    { [name] key in SecretItemName.mcpServerOwnItem(name, secretKey(key)) }
  }

  /// Each `keychain:` reference of the `env` or `headers` map of this
  /// entry, with the dotted key path of its key.
  var secretReferences: [(keyPath: String, reference: String)] {
    let (map, mapKey): ([String: ConfiguredSecret], CodingKeys) =
      switch transport {
      case .stdio(_, _, let env): (env, .env)
      case .http(_, let headers): (headers, .headers)
      }
    return map.keys.sorted().compactMap { key in
      map[key]?.reference.map { reference in
        (keyPath(of: mapKey) + LoadedConfiguration.keyPathSeparator + key, reference)
      }
    }
  }

  /// The own items of the keys of the `env` or `headers` map of this entry
  /// (``SecretItemName/mcpServer(_:_:)``).
  var ownItems: [String] {
    switch transport {
    case .stdio(_, _, let env):
      env.keys.map { SecretItemName.mcpServer(name, .env($0)) }
    case .http(_, let headers):
      headers.keys.map { SecretItemName.mcpServer(name, .header($0)) }
    }
  }

  /// The address of this entry for the record of the addresses of the
  /// secrets (``SecretAddress``, card ^m9df7c5): the `url` and the headers
  /// of an http server, or the `command`, the `args` and the `env` of a
  /// stdio server. A person reads the scheme, the host and the port of the
  /// url, or the name of the program and the numbers of its arguments and
  /// environment names (``programText(command:arguments:environment:)``);
  /// each other fact stays in the digest only.
  var secretAddress: SecretAddress {
    switch transport {
    case .stdio(let command, let args, let env):
      SecretAddress(
        text: Self.programText(command: command, arguments: args.count, environment: env.count),
        facts: SecretAddress.facts(of: env, prefix: CodingKeys.env.stringValue).merging([
          CodingKeys.command.stringValue: command,
          CodingKeys.args.stringValue: args.joined(separator: SecretAddress.listSeparator),
        ]) { _, fact in fact })
    case .http(let url, let headers):
      SecretAddress(
        text: SecretAddress.shownURL(url),
        facts: SecretAddress.facts(of: headers, prefix: CodingKeys.headers.stringValue).merging([
          CodingKeys.url.stringValue: url
        ]) { _, fact in fact })
    }
  }

  /// Tells if this entry has the same place as another entry: the same
  /// address (``hasSameAddress(as:)``) and the same literal `env` values.
  /// The references can differ: a rename and a restore move the items of
  /// a server to its name (``SecretAddressWriteRecord``, card ^m9df7c5).
  ///
  /// - Parameter other: The other entry.
  /// - Returns: `true` for the same place.
  func hasSamePlace(as other: MCPServerConfiguration) -> Bool {
    hasSameAddress(as: other) && Self.bytes(of: literalEnv) == Self.bytes(of: other.literalEnv)
  }

  /// Tells if the place of two servers is the same as `==` of Swift compares
  /// texts, which counts two spellings of one text as equal. It is true more
  /// often than ``hasSamePlace(as:)``. Only a check that a match makes
  /// stricter uses it.
  ///
  /// - Parameter other: The other server.
  /// - Returns: `true` for places that are equal as texts.
  func hasEquivalentPlace(as other: MCPServerConfiguration) -> Bool {
    addressParts == other.addressParts && literalEnv == other.literalEnv
  }

  /// The names and the values of an environment, as bytes.
  ///
  /// - Parameter environment: The environment.
  /// - Returns: One pair for each name.
  private static func bytes(of environment: [String: String]) -> Set<[[UInt8]]> {
    Set(environment.map { [$0.key.exactBytes, $0.value.exactBytes] })
  }

  /// The transport and the texts of the address: the command and the
  /// arguments of a stdio server, or the URL of an http server.
  private var addressParts: [String] {
    switch transport {
    case .stdio(let command, let args, _):
      [CodingKeys.command.stringValue, command] + args
    case .http(let url, _):
      [CodingKeys.url.stringValue, url]
    }
  }

  /// The literal values of the `env` of a stdio server, by their names;
  /// none for an http server.
  private var literalEnv: [String: String] {
    guard case .stdio(_, _, let env) = transport else {
      return [:]
    }
    return env.compactMapValues { $0.reference == nil ? $0.value : nil }
  }

  /// The text of the address of a stdio server: the name of its program
  /// and the numbers of its arguments and of its environment names, such
  /// as `npx, 3 arguments, 1 environment name`. No argument and no value
  /// shows: an argument can hold a token.
  ///
  /// - Parameters:
  ///   - command: The command of the server.
  ///   - arguments: The number of the arguments.
  ///   - environment: The number of the environment names.
  /// - Returns: The text.
  static func programText(command: String, arguments: Int, environment: Int) -> String {
    let program = (command as NSString).lastPathComponent
    return "\(program), \(arguments) \(arguments == 1 ? "argument" : "arguments"), "
      + "\(environment) \(environment == 1 ? "environment name" : "environment names")"
  }

  /// The dotted key path of one server of the `tools.mcp` list, such as
  /// `tools.mcp.github`. The name stands in place of the list index, so
  /// that a warning and a record name the server.
  ///
  /// - Parameter name: The name of the server.
  /// - Returns: The key path.
  static func keyPath(ofServer name: String) -> String {
    [ToolsConfiguration.dottedSection(ToolsConfiguration.CodingKeys.mcp.stringValue), name]
      .joined(separator: LoadedConfiguration.keyPathSeparator)
  }

  /// Tells if this entry has the same address as another entry: the same
  /// `url` of an http server, or the same `command` and `args` of a stdio
  /// server.
  ///
  /// - Parameter other: The other entry.
  /// - Returns: `true` for the same address.
  func hasSameAddress(as other: MCPServerConfiguration) -> Bool {
    addressParts.map(\.exactBytes) == other.addressParts.map(\.exactBytes)
  }

  /// The dotted key path of one map of this entry, such as
  /// `tools.mcp.github.env`. The server name stands in place of the list
  /// index, so that a warning names the server.
  ///
  /// - Parameter key: The key of the map.
  /// - Returns: The key path.
  private func keyPath(of key: CodingKeys) -> String {
    Self.keyPath(ofServer: name) + LoadedConfiguration.keyPathSeparator + key.stringValue
  }

  /// Throws when `key` is present although it belongs to the other
  /// transport than the one `transportKey` picked.
  private static func check(
    _ container: KeyedDecodingContainer<CodingKeys>, excludes key: CodingKeys,
    forTransport transportKey: String
  ) throws {
    if container.contains(key) {
      throw DecodingError.dataCorruptedError(
        forKey: key, in: container,
        debugDescription:
          "mcp server key \"\(key.stringValue)\" does not apply to a \(transportKey) server")
    }
  }
}

/// The `mcp:` entry — the one tool section whose body is a list (servers,
/// not options). The three states: omitted means on with no
/// configured servers (the client's per-session `mcpServers` still
/// connect), a list means those servers plus the client's, and a scalar
/// `false` means fully off — the MCP composition then also refuses
/// client-supplied servers and logs the refusal.
public enum MCPToolSection: Codable, Equatable, Sendable {
  /// MCP is fully off, and client-supplied servers are refused too. This
  /// differs from `.enabled(servers: [])`, which still accepts them.
  case disabled

  /// MCP is on with these config-derived servers, in document order.
  case enabled(servers: [MCPServerConfiguration])

  /// Decodes the scalar boolean first, then the server list.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    if let flag = container.scalarBooleanFlag {
      self = flag ? .enabled(servers: []) : .disabled
      return
    }
    self = .enabled(servers: try container.decode([MCPServerConfiguration].self))
  }

  /// The MCP servers of the `tools.mcp` list of a settings tree.
  ///
  /// - Parameter root: The tree of a level, or a merged tree.
  /// - Returns: The servers, or none when the tree has no list, the list is
  ///   off, or the list does not decode.
  static func servers(in root: YAMLValue) -> [MCPServerConfiguration] {
    guard let list = root.value(at: SecretAddressEntries.mcpKeyPath),
      case .enabled(let servers)? = try? list.decoded(as: MCPToolSection.self)
    else {
      return []
    }
    return servers
  }

  /// The names that two or more servers of the `tools.mcp` list of a
  /// settings tree have. The record of the addresses of the secrets knows a
  /// server by its name, thus no server of such a name gets a secret.
  ///
  /// - Parameter root: The tree of a level, or a merged tree.
  /// - Returns: The names.
  static func repeatedNames(in root: YAMLValue) -> Set<String> {
    servers(in: root).map(\.name).repeatedElements
  }

  /// Encodes `false` for `.disabled` and the server list for `.enabled`.
  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .disabled:
      try encoder.encodeToolSection(body: [MCPServerConfiguration]?.none)
    case .enabled(let servers):
      try encoder.encodeToolSection(body: servers)
    }
  }

  /// This section with the value of each `keychain:<name>` reference of
  /// each server from `store`. A section that is off holds no server. A
  /// server with a reference to the item of another key, and a server that
  /// the project rules of `secretGuard` refuse, is left out (card ^42v3rrv).
  /// A server with a reference whose name another server has too is left out
  /// (``ConfigurationWarning/duplicateServerName(name:)``).
  /// A server whose address is not in the record of the addresses of the
  /// secrets is left out too, with one
  /// ``ConfigurationWarning/secretAddressChanged(keyPath:kind:name:address:)``
  /// (card ^m9df7c5).
  ///
  /// - Parameters:
  ///   - store: The store that gives the value of each reference.
  ///   - secretGuard: The rules of the references that span more than one
  ///     key.
  ///   - warnings: The warnings of the load. The warnings come in the
  ///     order of the servers.
  /// - Returns: The section with each reference resolved.
  func resolvingSecrets(
    through store: any SecretStore, secretGuard: SecretReferenceGuard,
    warnings: inout [ConfigurationWarning]
  ) -> MCPToolSection {
    switch self {
    case .disabled:
      .disabled
    case .enabled(let servers):
      .enabled(
        servers: servers.compactMap { server in
          let refusals =
            secretGuard.duplicateRefusals(of: server) + secretGuard.projectRefusals(of: server)
          guard refusals.isEmpty else {
            warnings += refusals
            return nil
          }
          if let refusal = secretGuard.addressRefusal(
            of: MCPServerConfiguration.keyPath(ofServer: server.name))
          {
            warnings.append(refusal)
            return nil
          }
          return server.resolvingSecrets(
            through: store, sharedNames: secretGuard.sharedNames, warnings: &warnings)
        })
    }
  }
}

// MARK: - The tools section

/// The `tools:` section: the roster of built-in
/// capabilities, each on unless the config sets it off. Absence enables —
/// a user with no config gets every capability with its defaults — and
/// disabling is per tool: there is no `tools: false` switch and no `only:`
/// allowlist.
///
/// The skills tool and the standalone `agents` tool are always on (the user
/// decided this on 2026-10-19). The roster has no entry for them, because the
/// skills section has no option, and the agents section has no option other
/// than `enabled`. A config that tries to turn one of them off still loads: the
/// loader gives a ``ConfigurationWarning/cannotDisable(section:)`` warning, and
/// the tool stays on.
public struct ToolsConfiguration: Codable, Equatable, Sendable, KeyCheckedSection {
  /// The files capability's entry.
  public var files = ToolSection<FilesToolOptions>.enabled(FilesToolOptions())

  /// The shell capability's entry.
  public var shell = ToolSection<ShellToolOptions>.enabled(ShellToolOptions())

  /// The repository of the default marketplace. It is the HTTPS form: a
  /// marketplace URL is HTTPS only, and this public repository needs no
  /// credential.
  public static let defaultMarketplaceURL = "https://github.com/swissarmyhammer/skills.git"

  /// The branch of the default marketplace.
  public static let defaultMarketplaceRef = "main"

  /// The default marketplace list: the one marketplace
  /// ``defaultMarketplaceURL`` on ``defaultMarketplaceRef``.
  public static let defaultMarketplaces = [
    MarketplaceSource(defaultMarketplaceURL, ref: defaultMarketplaceRef)
  ]

  /// The marketplaces that give skills, agents and model profiles, in document
  /// order. The marketplace layers are below the full local stack, and the last
  /// entry wins over the entries before it. An empty list turns the
  /// marketplaces off.
  ///
  /// In an entry, `url` is necessary, and `ref`, `sha`, `path`, `alias`,
  /// `select`, `autoUpdate` and `enabled` are optional. An entry with
  /// `enabled: false` stays in the list and gives nothing.
  ///
  /// ```yaml
  /// tools:
  ///   marketplaces:
  ///     - url: https://github.com/swissarmyhammer/skills.git
  ///       ref: main
  /// ```
  ///
  /// The old key `tools.skills.marketplaces` is an alias of this key
  /// (``MarketplacesSettingKey``).
  public var marketplaces = defaultMarketplaces

  /// The Trash of the marketplace list of the layer (card ^xpkx32w): one
  /// record for each marketplace that `trash marketplace` took out of
  /// ``marketplaces``, with its trash ID, its index in the list and its trash
  /// time (`TrashedItem` of Extras). `restore marketplace` puts it back, and
  /// `empty trash` removes its record. A session reads no source of the
  /// Trash.
  ///
  /// ```yaml
  /// tools:
  ///   marketplacesTrash:
  ///     - trashID: 01M9...
  ///       item:
  ///         url: https://github.com/example/skills.git
  ///       index: 0
  ///       trashed: 2026-12-08T13:00:00Z
  /// ```
  public var marketplacesTrash: [TrashedItem<MarketplaceSource>] = []

  /// The default of ``marketplaceFetchTimeoutSeconds`` (the user,
  /// 2026-12-11).
  public static let defaultMarketplaceFetchTimeoutSeconds = 60

  /// The time limit, in seconds, of each fetch of a marketplace. It is a
  /// positive whole number: no value turns the limit off. A fetch that takes
  /// longer fails, and the marketplace keeps its last good snapshot.
  ///
  /// ```yaml
  /// tools:
  ///   marketplaceFetchTimeoutSeconds: 60
  /// ```
  public var marketplaceFetchTimeoutSeconds = defaultMarketplaceFetchTimeoutSeconds

  /// ``marketplaceFetchTimeoutSeconds`` as a duration.
  var marketplaceFetchTimeout: Duration { .seconds(marketplaceFetchTimeoutSeconds) }

  /// The code context capability's entry.
  public var codeContext = ToolSection<CodeContextToolOptions>.enabled(CodeContextToolOptions())

  /// The web capability's entry: `tools.web.search` and
  /// `tools.web.read`, with the keyless providers when no key is set.
  public var web = ToolSection<WebToolOptions>.enabled(WebToolOptions())

  /// The environment capability's entry: the read-only
  /// `tools.environment` verbs `variables`, `os` and `now`.
  public var environment = ToolSection<EnvironmentToolOptions>.enabled(EnvironmentToolOptions())

  /// The mcp entry — the one list-bodied section.
  public var mcp = MCPToolSection.enabled(servers: [])

  /// The Trash of the MCP servers of the layer (card ^qjhygat): one record
  /// for each server that `trash mcp server` took out of ``mcp``, with its
  /// trash ID, its index in the list and its trash time (`TrashedItem` of
  /// Extras). `restore mcp server` puts it back, and `empty trash` removes
  /// its record. A session connects no server of the Trash. Each secret of a
  /// record is an item of its trash ID (`mcp.trash.<trashID>.header.<n>`).
  ///
  /// ```yaml
  /// tools:
  ///   mcpTrash:
  ///     - trashID: 01M9...
  ///       item:
  ///         name: remote
  ///         url: https://example.com/mcp
  ///       index: 0
  ///       trashed: 2026-12-08T13:00:00Z
  /// ```
  public var mcpTrash: [TrashedItem<MCPServerConfiguration>] = []

  /// The YAML spelling of each tool key.
  public enum CodingKeys: String, CodingKey, CaseIterable {
    case files, shell, marketplaces, marketplacesTrash, marketplaceFetchTimeoutSeconds
    case codeContext, web, environment
    case mcp, mcpTrash
  }

  /// The key of the `skills` tool under `tools:`. The tool is always on and has
  /// no option, thus the roster has no property and no coding key for it. The
  /// key stays known, as ``agentsKey`` does.
  static let skillsKey = "skills"

  /// The key of the standalone `agents` tool under `tools:`. The tool is
  /// always on, thus the roster has no property and no coding key for it.
  /// The key stays known, so that the loader gives no unknown-tool-section
  /// warning for it.
  static let agentsKey = "agents"

  /// The key of the `git` group under `tools:`. The group is always on (the
  /// user's decision of 2026-12-09, card ^zrrkt8x): its verbs only read the
  /// repository, and the rules gate each change. The key stays known, as
  /// ``agentsKey`` does, so a file that still has it loads.
  static let gitKey = "git"

  /// The key of the `kanban` group under `tools:`. The group is always on (the
  /// user's decision of 2026-12-09, card ^zrrkt8x): the rules gate each change
  /// of the board. The key stays known, as ``agentsKey`` does, so a file that
  /// still has it loads.
  static let kanbanKey = "kanban"

  /// The body keys of a section of a tool that is always on and that had a
  /// switch: `agents`, `git` and `kanban`. `enabled` is the one key: the value
  /// `true` changes nothing, and the value `false` gives a warning.
  static let switchBodyKeys: Set<String> = [SwitchOnlyToolOptions.CodingKeys.enabled.stringValue]

  /// The body keys of each tool that is always on and is not in the roster.
  static let alwaysOnBodyKeys: [String: Set<String>] = [
    skillsKey: [], agentsKey: switchBodyKeys, gitKey: switchBodyKeys, kanbanKey: switchBodyKeys,
  ]

  /// The default roster: every built-in on, with its defaults.
  public init() {}

  /// Decodes each named tool and keeps the enabled default for each
  /// absent or null one. A key that names no tool, and the keys of the tools
  /// that are always on (``alwaysOnBodyKeys``), are not read here: the loader
  /// checks them before the decode.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    files =
      try container.decodeIfPresent(ToolSection<FilesToolOptions>.self, forKey: .files)
      ?? files
    shell =
      try container.decodeIfPresent(ToolSection<ShellToolOptions>.self, forKey: .shell)
      ?? shell
    marketplaces =
      try container.decodeIfPresent([MarketplaceSource].self, forKey: .marketplaces) ?? marketplaces
    marketplacesTrash =
      try container.decodeIfPresent(
        [TrashedItem<MarketplaceSource>].self, forKey: .marketplacesTrash)
      ?? marketplacesTrash
    marketplaceFetchTimeoutSeconds =
      try container.decodeIfPresent(Int.self, forKey: .marketplaceFetchTimeoutSeconds)
      ?? marketplaceFetchTimeoutSeconds
    guard marketplaceFetchTimeoutSeconds > 0 else {
      throw DecodingError.dataCorruptedError(
        forKey: .marketplaceFetchTimeoutSeconds, in: container,
        debugDescription: "The value is a positive whole number of seconds.")
    }
    codeContext =
      try container.decodeIfPresent(
        ToolSection<CodeContextToolOptions>.self, forKey: .codeContext)
      ?? codeContext
    web = try container.decodeIfPresent(ToolSection<WebToolOptions>.self, forKey: .web) ?? web
    environment =
      try container.decodeIfPresent(
        ToolSection<EnvironmentToolOptions>.self, forKey: .environment)
      ?? environment
    mcp = try container.decodeIfPresent(MCPToolSection.self, forKey: .mcp) ?? mcp
    mcpTrash =
      try container.decodeIfPresent([TrashedItem<MCPServerConfiguration>].self, forKey: .mcpTrash)
      ?? mcpTrash
  }
}

extension ToolsConfiguration {
  /// The known body keys of each mapping-bodied tool of the roster, by the
  /// tool's YAML spelling. `mcp` is not here: its body is a list of server
  /// entries, each checked against `MCPServerConfiguration.knownKeys`.
  /// `marketplaces`, `marketplacesTrash` and `mcpTrash` are not here: each
  /// body is a list. `marketplaceFetchTimeoutSeconds` has no body: it is a
  /// number. The sections of the tools that are always on (`skills`,
  /// `agents`, `git` and `kanban`) are not here
  /// either, because the roster has no entry for them: ``alwaysOnBodyKeys``
  /// holds their keys. The tests of
  /// ``BuiltinConfigurationFile`` read it to make sure that the builtin
  /// file names each key.
  static let optionKeys: [String: Set<String>] = [
    CodingKeys.files.stringValue: FilesToolOptions.knownKeys,
    CodingKeys.shell.stringValue: ShellToolOptions.knownKeys,
    CodingKeys.codeContext.stringValue: CodeContextToolOptions.knownKeys,
    CodingKeys.web.stringValue: WebToolOptions.knownKeys,
    CodingKeys.environment.stringValue: EnvironmentToolOptions.knownKeys,
  ]

  /// The key checks of the `tools:` body, run by the
  /// loader before the decode.
  ///
  /// - Returns: One warning per unknown tool key and one per entry that
  ///   tries to turn off a tool that is always on, in key order. An
  ///   unknown tool section is a warning only, unlike an unknown key in
  ///   a checked section.
  /// - Throws: `ConfigurationError.unknownKey` for a key a known tool
  ///   body does not decode, named with the dotted section, such as
  ///   `tools.shell`.
  static func schemaWarnings(inBody body: YAMLValue) throws -> [ConfigurationWarning] {
    guard case .dictionary(let sections) = body else {
      return []
    }
    return try sections.sorted { $0.key < $1.key }.compactMap { section in
      try schemaWarning(forTool: section.key, body: section.value)
    }
  }

  /// The warning one tool entry gives, after its body keys pass.
  ///
  /// - Returns: The unknown-tool-section warning when no tool has this
  ///   name; the cannot-disable warning when the entry tries to turn off
  ///   a tool that is always on; `nil` when the tool is known and its body
  ///   keys pass.
  /// - Throws: `ConfigurationError.unknownKey` for the first key, in key
  ///   order, that the tool's body does not decode.
  private static func schemaWarning(forTool name: String, body: YAMLValue) throws
    -> ConfigurationWarning?
  {
    if name == CodingKeys.mcp.stringValue {
      try checkServerEntryKeys(inBody: body)
      return nil
    }
    if name == CodingKeys.marketplaces.stringValue
      || name == CodingKeys.marketplacesTrash.stringValue
      || name == CodingKeys.marketplaceFetchTimeoutSeconds.stringValue
      || name == CodingKeys.mcpTrash.stringValue
    {
      return nil
    }
    guard let bodyKeys = bodyKeys(ofTool: name) else {
      return .unknownToolSection(name: name)
    }
    try ConfigurationError.checkKeys(
      of: body, against: bodyKeys, section: dottedSection(name))
    if name == CodingKeys.web.stringValue {
      try checkAPIKeyNames(inBody: body)
    }
    return turnsOffAnAlwaysOnTool(name, body: body) ? .cannotDisable(section: name) : nil
  }

  /// The known body keys of one tool.
  ///
  /// - Parameter name: The key of the tool under `tools:`.
  /// - Returns: The body keys, or `nil` when no tool has this name.
  private static func bodyKeys(ofTool name: String) -> Set<String>? {
    alwaysOnBodyKeys[name] ?? optionKeys[name]
  }

  /// Whether one entry tries to turn off a tool that is always on: the
  /// scalar `false` of `skills`, `agents`, `git` or `kanban`, or the body
  /// `{enabled: false}` of `agents`, `git` or `kanban`.
  ///
  /// - Parameters:
  ///   - name: The key of the tool under `tools:`.
  ///   - body: The body of the entry.
  /// - Returns: `true` when the entry asks for the tool to be off.
  private static func turnsOffAnAlwaysOnTool(_ name: String, body: YAMLValue) -> Bool {
    switch (name, body) {
    case (skillsKey, .bool(false)), (agentsKey, .bool(false)), (gitKey, .bool(false)),
      (kanbanKey, .bool(false)):
      return true
    case (agentsKey, .dictionary(let keys)), (gitKey, .dictionary(let keys)),
      (kanbanKey, .dictionary(let keys)):
      return keys[SwitchOnlyToolOptions.CodingKeys.enabled.stringValue] == .bool(false)
    default:
      return false
    }
  }

  /// Checks each key of the `apiKeys` map of a `web:` body against the
  /// provider key names. A body or a map that is not a mapping has no
  /// keys to check: the decode reports its shape error.
  ///
  /// - Parameter body: The `web:` body.
  /// - Throws: `ConfigurationError.unknownMapKey` for the first key, in
  ///   key order, that names no provider. The error lists the valid names.
  private static func checkAPIKeyNames(inBody body: YAMLValue) throws {
    guard case .dictionary(let keys) = body,
      case .dictionary(let names)? = keys[WebToolOptions.CodingKeys.apiKeys.stringValue]
    else {
      return
    }
    let unknown = names.keys.sorted().first { WebAPIKeyName(rawValue: $0) == nil }
    if let unknown {
      throw ConfigurationError.unknownMapKey(
        section: WebToolOptions.apiKeysSection, key: unknown,
        validKeys: WebAPIKeyName.validNames)
    }
  }

  /// Checks each mapping entry of an `mcp:` server list against the
  /// server entry's known keys. A body that is not a list, and an entry
  /// that is not a mapping, has no keys to check: the decode reports its
  /// shape error.
  private static func checkServerEntryKeys(inBody body: YAMLValue) throws {
    guard case .array(let entries) = body else {
      return
    }
    for entry in entries {
      try ConfigurationError.checkKeys(
        of: entry, against: MCPServerConfiguration.knownKeys,
        section: dottedSection(CodingKeys.mcp.stringValue))
    }
  }

  /// The dotted section name of one tool, such as `tools.shell`. An error
  /// inside a tool body carries it, and so does the log record of an
  /// unknown tool section.
  ///
  /// - Parameter name: The key of the tool under `tools:`.
  /// - Returns: The key path of the tool section.
  static func dottedSection(_ name: String) -> String {
    "\(AgentConfiguration.CodingKeys.tools.stringValue).\(name)"
  }

  /// The roster with each default that the dotfolder name gives: an
  /// enabled files section with no exclude list gets
  /// ``FilesToolOptions/defaultExclude(dotfolderName:)``. A set list, an
  /// empty list included, and a disabled files section do not change.
  ///
  /// - Parameter name: The dotfolder name of the loader.
  /// - Returns: The roster with the defaults put in.
  func resolvingDotfolderDefaults(_ name: DotfolderName) -> ToolsConfiguration {
    guard case .enabled(var options) = files, options.exclude == nil else {
      return self
    }
    options.exclude = FilesToolOptions.defaultExclude(dotfolderName: name)
    var resolved = self
    resolved.files = .enabled(options)
    return resolved
  }
}
