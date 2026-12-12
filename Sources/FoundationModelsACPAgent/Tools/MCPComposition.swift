import Foundation
import FoundationModelsACP
import FoundationModelsMultitool
import Logging
import MCP
import Tracing

import enum FoundationModelsExtras.ToolMode
import enum FoundationModelsExtras.UserPresence

/// Errors thrown while the MCP composition connects a server.
enum MCPCompositionError: Error, CustomStringConvertible, Equatable {
  /// An http server entry carries a `url` that does not parse into a URL
  /// with a scheme.
  case invalidServerURL(serverName: String, url: String)

  /// A `disconnect()` or a newer connect of the same server replaced a connect, while the task of
  /// the connect was not cancelled. Multitool ends such a connect with `CancellationError`, as it
  /// ends a connect that its caller cancelled; the agent tells the two apart with
  /// `Task.isCancelled`.
  case connectReplaced

  /// A human-readable description of this error.
  var description: String {
    switch self {
    case .invalidServerURL(let serverName, let url):
      return "mcp server \"\(serverName)\" has a url that does not parse: \"\(url)\""
    case .connectReplaced:
      return "a disconnect or a newer connect replaced the connect"
    }
  }
}

/// The MCP composition: two sources become one ordered
/// server roster, the roster connects before the registry build, and a
/// surface refresher watches every connected server.
///
/// **The two sources, in order.** The config-derived `mcp:` servers come
/// first, then the client-supplied per-session `mcpServers`. The client list
/// has session scope and is never persisted, because the `headers` of an
/// http entry carry bearer tokens; `session/resume` supplies it again.
///
/// **The collision rule.** A client-supplied server whose name
/// collides with an already accepted server — a config-derived one, or an
/// earlier client-supplied one — is refused and logged, and the session
/// still starts. The server name is the noun of its tools, so a name
/// collision is a noun collision. Config is the user's own committed intent;
/// a silent replacement would let a connecting editor shadow a trusted
/// server.
///
/// **`mcp: false`.** MCP is fully off, and the client's servers are
/// refused as well, with one logged refusal that names them. This differs
/// from `mcp: []`, which still accepts the client's servers.
///
/// **The `sandboxed` tool mode.** A sandboxed process cannot start a
/// child process, thus the roster refuses each stdio server, from the
/// config and from the client, with one logged refusal for each
/// (ACPA-19b). The refusal comes before the connect step, so no
/// `StdioServerProcess` starts. Each process that the connect step makes
/// also gets the mode, as a second guard: Multitool refuses to spawn a
/// sandboxed process. An http server is kept.
///
/// **Elicitation.** A composed server has no elicitation handler of the
/// host: the `ToolContext` of the calling run answers each question of a
/// server through Router's mailbox.
enum MCPComposition {
  /// One refused server, and why. Each refusal refuses a client-supplied
  /// server, except ``stdioInSandboxedMode(serverName:)``, which also
  /// refuses a config-derived one.
  enum Refusal: Equatable, Sendable {
    /// `mcp: false` turned MCP fully off, so every client-supplied
    /// server is refused in one entry.
    case mcpDisabled(serverNames: [String])

    /// The client server's name collides with an already accepted
    /// server, so the earlier server keeps the noun.
    case nameCollision(serverName: String)

    /// The client server arrived with a transport this agent does not
    /// know. The name is `nil` when the payload does not carry one.
    case unknownTransport(serverName: String?)

    /// The server has the stdio transport, and the tool mode is
    /// `sandboxed`: a sandboxed process cannot start the server.
    case stdioInSandboxedMode(serverName: String)

    /// The metadata of the log record of this refusal: the name of the
    /// refusal case, and the server name. The `mcp: false` refusal gives
    /// an array of names. A server with no name gives no name value.
    ///
    /// The record holds no other value of the server. An `env` value or
    /// a `headers` value is a secret, and it never goes into a record.
    var logMetadata: Logger.Metadata {
      var metadata: Logger.Metadata = [
        ACPAgentTelemetry.LogMetadataKey.mcpRefusalReason:
          "\(ACPAgentTelemetry.caseName(of: self))"
      ]
      metadata[ACPAgentTelemetry.LogMetadataKey.mcpServerName] = serverNameValue
      return metadata
    }

    /// The message of the log record of this refusal. The `mcp: false`
    /// refusal refuses all client-supplied servers in one record, thus
    /// its message refers to all the servers. Each other refusal refuses
    /// one server, thus its message refers to one server.
    var logMessage: Logger.Message {
      switch self {
      case .mcpDisabled:
        "The composition refused all client-supplied MCP servers, because MCP is off."
      case .nameCollision, .unknownTransport:
        "The composition refused a client-supplied MCP server."
      case .stdioInSandboxedMode:
        "The composition refused a stdio MCP server, because the tool mode is sandboxed."
      }
    }

    /// The reason of the `.failed` outcome of each server that this
    /// refusal refuses.
    var failureReason: ServerOutcome.FailureReason {
      switch self {
      case .mcpDisabled: .mcpDisabled
      case .nameCollision: .nameCollision
      case .unknownTransport: .unknownTransport
      case .stdioInSandboxedMode: .stdioInSandboxedMode
      }
    }

    /// The server name value of the log record, or `nil` when the
    /// refused server has no name.
    private var serverNameValue: Logger.MetadataValue? {
      switch self {
      case .mcpDisabled(let serverNames):
        .array(serverNames.map { .string($0) })
      case .nameCollision(let serverName), .stdioInSandboxedMode(let serverName):
        .string(serverName)
      case .unknownTransport(let serverName):
        serverName.map { .string($0) }
      }
    }
  }

  /// The outcome of one server of the composition: its name, its
  /// transport, its origin, and if it connected or why it did not. The
  /// status report of the session shows the outcomes to the client.
  ///
  /// An outcome holds no `env` value, no `headers` value, no URL, no
  /// command argument and no description of an error. Each of these can
  /// hold a secret, so the reason of a failure is a closed set of agent
  /// texts (``FailureReason``).
  struct ServerOutcome: Equatable, Sendable {
    /// The transport of one server.
    enum Transport: Equatable, Sendable {
      /// A subprocess that speaks MCP on its stdin and stdout.
      case stdio

      /// A server at an http url.
      case http

      /// The wire text of the transport: `stdio` or `http`.
      var wireName: String {
        switch self {
        case .stdio: MCPComposition.stdioTransportName
        case .http: MCPComposition.httpTransportName
        }
      }
    }

    /// The source of the entry of one server. The raw value is the text
    /// of the origin in a log record and in the `origin` member of the
    /// status report (``MCPServerStatusReport``).
    enum Origin: String, Equatable, Sendable {
      /// The `mcp:` section of the configuration.
      case config

      /// The `mcpServers` of the `session/new` or the
      /// `session/resume` request.
      case client
    }

    /// Why one server is not connected. The raw value of each case is
    /// the agent text of the reason.
    enum FailureReason: String, Equatable, Sendable {
      /// The stdio command is not an absolute path.
      case commandNotAbsolute = "The command is not an absolute path."

      /// The http url does not parse into a URL with a scheme.
      case invalidURL = "The url does not parse."

      /// The process of the stdio server did not start.
      case spawnFailed = "The process of the server did not start."

      /// The process of the stdio server did not start, because this
      /// process or the system has too many open files.
      case tooManyOpenFiles =
        "The process of the server did not start, because too many files are open."

      /// The connect or the wait for the ready state failed.
      case connectFailed = "The connect to the server failed."

      /// The transport of the server closed for good, so a retry over it
      /// cannot connect (Multitool `MCPServerError.transportClosed`).
      case transportClosed =
        "The connection to the server closed and cannot open again. Start a new session to connect it."

      /// The process of the stdio server was shut down, and a shutdown is final
      /// (`StdioServerProcessError.shutDown(command:)`).
      case shutDown =
        "The server was shut down. It starts again in a new session or after an enable."

      /// The caller cancelled the connect, or its connection closed.
      case connectCancelled = "The connect to the server was cancelled."

      /// A disconnect or a newer connect of the same server replaced the connect. The caller did
      /// not cancel it.
      case connectReplaced = "A disconnect or a newer connect ended the connect to the server."

      /// The name is the name of an earlier server.
      case nameCollision = "An earlier server has the same name."

      /// The configuration turns MCP off.
      case mcpDisabled = "MCP is off in the configuration."

      /// The agent does not know the transport of the server.
      case unknownTransport = "The transport is not known."

      /// The server has the stdio transport, and the tool mode is
      /// `sandboxed`.
      case stdioInSandboxedMode = "The stdio transport is off in the sandboxed tool mode."

      /// The `errno` values of a spawn that fails because this process or
      /// the system has too many open files. A spawn gives `EBADF` for a
      /// descriptor with the number `OPEN_MAX` or more.
      private static let tooManyOpenFilesCodes: Set<Int32> = [EBADF, EMFILE, ENFILE]

      /// The reason of a connect that threw `error`. The reason is
      /// read from the type and the case of the error, never from its
      /// description.
      ///
      /// - Parameter error: The error the connect threw.
      init(connectError error: any Error) {
        switch error {
        case let error as StdioServerProcess.StdioServerProcessError:
          self.init(stdioError: error)
        case MCPCompositionError.invalidServerURL:
          self = .invalidURL
        case MCPServerError.transportClosed:
          self = .transportClosed
        case MCPCompositionError.connectReplaced:
          self = .connectReplaced
        case is CancellationError:
          self = .connectCancelled
        default:
          self = .connectFailed
        }
      }

      /// The reason of an error of a stdio process.
      ///
      /// - Parameter error: The error of the process.
      private init(stdioError error: StdioServerProcess.StdioServerProcessError) {
        switch error {
        case .commandNotAbsolute:
          self = .commandNotAbsolute
        case .notAvailable:
          self = .stdioInSandboxedMode
        case .spawnFailed(_, let code), .pipeCreationFailed(let code):
          self = Self.tooManyOpenFilesCodes.contains(code) ? .tooManyOpenFiles : .spawnFailed
        case .shutDown:
          self = .shutDown
        }
      }
    }

    /// If the server connected, or why it did not.
    enum Result: Equatable, Sendable {
      /// The server connects now, in the background (``MCPBackgroundConnect``). A session
      /// does not wait for it: the first prompt does.
      case connecting

      /// The server connected and is `.ready`.
      case connected

      /// The server is not connected, for `reason`.
      case failed(reason: FailureReason)

      /// The text of the result in a log record: `connecting`, `connected` or
      /// `failed`.
      var logName: String {
        switch self {
        case .connecting: "connecting"
        case .connected: "connected"
        case .failed: "failed"
        }
      }

      /// The level of the log record of the result: `info` for a
      /// connected server and for a server that connects, `warning` for a failed server.
      var logLevel: Logger.Level {
        switch self {
        case .connecting, .connected: .info
        case .failed: .warning
        }
      }

      /// The message of the log record of the result. The message
      /// does not hold the server name; the metadata holds it.
      var logMessage: Logger.Message {
        switch self {
        case .connecting: "The composition connects an MCP server."
        case .connected: "The composition connected an MCP server."
        case .failed: "The composition did not connect an MCP server."
        }
      }
    }

    /// The server name, and so the noun of its tools.
    let name: String

    /// The transport of the server, or `nil` when the agent does not
    /// know it.
    let transport: Transport?

    /// The source of the entry of the server.
    let origin: Origin

    /// If the server connected, or why it did not.
    let result: Result

    /// The metadata of the log record of this outcome: the server name,
    /// the transport (when the agent knows it), the origin, the result,
    /// and the case name of the reason of a failure.
    ///
    /// The record holds no other value of the server. The outcome holds
    /// no `env` value, no `headers` value, no URL, no command argument
    /// and no description of an error, so the record holds none.
    var logMetadata: Logger.Metadata {
      typealias Key = ACPAgentTelemetry.LogMetadataKey
      var metadata: Logger.Metadata = [
        Key.mcpServerName: "\(name)",
        Key.mcpServerOrigin: "\(origin.rawValue)",
        Key.mcpServerResult: "\(result.logName)",
      ]
      metadata[Key.mcpServerTransport] = transport.map { "\($0.wireName)" }
      if case .failed(let reason) = result {
        metadata[Key.mcpFailureReason] = "\(reason)"
      }
      return metadata
    }
  }

  /// The composed roster: the accepted entries in mount order, and each
  /// refusal in arrival order.
  struct Roster: Equatable, Sendable {
    /// One accepted entry and its source.
    struct Entry: Equatable, Sendable {
      /// The entry, in the config shape.
      let configuration: MCPServerConfiguration

      /// The source of the entry. The outcome of the server carries
      /// it; a connect failure of an entry of each source gives a
      /// `.failed` outcome.
      let origin: ServerOutcome.Origin
    }

    /// The accepted server entries — config-derived first, then the
    /// accepted client-supplied ones.
    let entries: [Entry]

    /// The refused client-supplied servers.
    let refusals: [Refusal]

    /// One `.failed` outcome for each refused server that has a name,
    /// in arrival order.
    let refusalOutcomes: [ServerOutcome]
  }

  /// The connected composition: the servers in mount order, the spawned
  /// stdio subprocesses, the refusals the roster recorded, and the outcome
  /// of each server.
  struct ConnectedServers: Sendable {
    /// The connected servers, each `.ready`, in mount order.
    let servers: [FoundationModelsMultitool.MCPServer]

    /// The shutdown handles of the subprocesses that the stdio entries spawned, for the server
    /// pool. A handle holds no command, no arguments and no env, so no resolved secret stays in
    /// the pool (card `^zwscner`).
    let processes: [StdioServerProcess.ShutdownHandle]

    /// The refused client-supplied servers, already logged.
    let refusals: [Refusal]

    /// The outcome of each entry in mount order, then the outcome of
    /// each refused server that has a name.
    let outcomes: [ServerOutcome]
  }

  /// A client-supplied server after normalization: a config-shaped entry,
  /// or a refusal of a transport this agent does not know.
  private enum NormalizedClientServer {
    /// The entry, shaped like a config-derived one.
    case entry(MCPServerConfiguration)

    /// The transport is unknown; the name is carried when the payload
    /// has one.
    case unknownTransport(serverName: String?)
  }

  // MARK: - The roster

  /// Composes the two sources into one ordered roster:
  /// config-derived entries first, then each accepted client-supplied
  /// entry, with a refusal for each collision — see the collision rule in
  /// the type documentation — and one refusal for every client server
  /// when the section is `mcp: false`. Each refused server that has a name
  /// also gets one `.failed` outcome. In the `sandboxed` mode the roster
  /// then refuses each accepted stdio entry
  /// (``droppingStdioEntries(of:)``).
  ///
  /// - Parameters:
  ///   - mode: The tool mode of the session.
  ///   - section: The decoded `mcp:` section.
  ///   - clientServers: The client-supplied per-session servers, in wire
  ///     order.
  /// - Returns: The composed roster.
  static func composeRoster(
    mode: ToolMode,
    section: MCPToolSection,
    clientServers: [FoundationModelsACP.MCPServer]
  ) -> Roster {
    let roster = composeRoster(section: section, clientServers: clientServers)
    switch mode {
    case .open: return roster
    case .sandboxed: return droppingStdioEntries(of: roster)
    }
  }

  /// Refuses each stdio entry of `roster`, with one refusal and one
  /// `.failed` outcome for each, and keeps every other entry in order.
  ///
  /// - Parameter roster: The roster of the section and the client servers.
  /// - Returns: The roster with no stdio entry.
  private static func droppingStdioEntries(of roster: Roster) -> Roster {
    let isStdio = { (entry: Roster.Entry) in transport(of: entry.configuration.transport) == .stdio }
    let stdioEntries = roster.entries.filter(isStdio)
    let refusals = stdioEntries.map {
      Refusal.stdioInSandboxedMode(serverName: $0.configuration.name)
    }
    let outcomes = stdioEntries.map {
      ServerOutcome(
        name: $0.configuration.name, transport: .stdio, origin: $0.origin,
        result: .failed(reason: .stdioInSandboxedMode))
    }
    return Roster(
      entries: roster.entries.filter { !isStdio($0) },
      refusals: refusals + roster.refusals,
      refusalOutcomes: outcomes + roster.refusalOutcomes)
  }

  /// Composes the roster of the two sources with no regard to the tool
  /// mode: the work of ``composeRoster(mode:section:clientServers:)``
  /// before the mode applies.
  ///
  /// - Parameters:
  ///   - section: The decoded `mcp:` section.
  ///   - clientServers: The client-supplied per-session servers, in wire
  ///     order.
  /// - Returns: The composed roster.
  private static func composeRoster(
    section: MCPToolSection,
    clientServers: [FoundationModelsACP.MCPServer]
  ) -> Roster {
    switch section {
    case .disabled:
      guard !clientServers.isEmpty else {
        return Roster(entries: [], refusals: [], refusalOutcomes: [])
      }
      let refusal = Refusal.mcpDisabled(
        serverNames: clientServers.compactMap(Self.clientServerName))
      return Roster(
        entries: [],
        refusals: [refusal],
        refusalOutcomes: clientServers.compactMap {
          refusalOutcome(of: $0, reason: refusal.failureReason)
        })
    case .enabled(let configEntries):
      return composeEnabledRoster(configEntries: configEntries, clientServers: clientServers)
    }
  }

  /// Appends each accepted client entry after the config entries, and
  /// records a refusal and its outcome for each name collision and
  /// unknown transport.
  ///
  /// A config entry that is turned off (``MCPServerConfiguration/enabled``)
  /// does not connect.
  ///
  /// - Parameters:
  ///   - configEntries: The config-derived entries, in document order.
  ///   - clientServers: The client-supplied servers, in wire order.
  /// - Returns: The composed roster.
  private static func composeEnabledRoster(
    configEntries: [MCPServerConfiguration],
    clientServers: [FoundationModelsACP.MCPServer]
  ) -> Roster {
    let enabledEntries = configEntries.filter(\.enabled)
    var entries = enabledEntries.map { Roster.Entry(configuration: $0, origin: .config) }
    var refusals: [Refusal] = []
    var refusalOutcomes: [ServerOutcome] = []
    var takenNames = Set(enabledEntries.map(\.name))
    for clientServer in clientServers {
      let refusal: Refusal
      switch normalize(clientServer) {
      case .entry(let entry) where !takenNames.contains(entry.name):
        takenNames.insert(entry.name)
        entries.append(Roster.Entry(configuration: entry, origin: .client))
        continue
      case .entry(let entry):
        refusal = .nameCollision(serverName: entry.name)
      case .unknownTransport(let serverName):
        refusal = .unknownTransport(serverName: serverName)
      }
      refusals.append(refusal)
      if let outcome = refusalOutcome(of: clientServer, reason: refusal.failureReason) {
        refusalOutcomes.append(outcome)
      }
    }
    return Roster(entries: entries, refusals: refusals, refusalOutcomes: refusalOutcomes)
  }

  /// The `.failed` outcome of one refused client-supplied server, or `nil`
  /// when the server has no name to show.
  ///
  /// - Parameters:
  ///   - clientServer: The refused wire value.
  ///   - reason: Why the server is refused.
  /// - Returns: The outcome, when the server has a name.
  private static func refusalOutcome(
    of clientServer: FoundationModelsACP.MCPServer,
    reason: ServerOutcome.FailureReason
  ) -> ServerOutcome? {
    guard let name = clientServerName(of: clientServer) else {
      return nil
    }
    return ServerOutcome(
      name: name, transport: clientTransport(of: clientServer), origin: .client,
      result: .failed(reason: reason))
  }

  /// The transport of one client-supplied server, or `nil` for a
  /// transport this agent does not know.
  ///
  /// - Parameter clientServer: The wire value to read.
  /// - Returns: The transport, when the agent knows it.
  private static func clientTransport(
    of clientServer: FoundationModelsACP.MCPServer
  ) -> ServerOutcome.Transport? {
    switch clientServer {
    case .stdio: .stdio
    case .http: .http
    case .unknown: nil
    }
  }

  /// Normalizes one client-supplied server into the config entry shape.
  ///
  /// The wire's `env` and `headers` are `{name, value}` pair lists; a
  /// repeated name keeps the later value. Each value is a literal
  /// ``ConfiguredSecret``: a client value that starts with `keychain:` is
  /// not a reference, and no secret store reads it.
  ///
  /// - Parameter clientServer: The wire value to normalize.
  /// - Returns: The normalized entry, or the unknown-transport marker.
  private static func normalize(
    _ clientServer: FoundationModelsACP.MCPServer
  ) -> NormalizedClientServer {
    switch clientServer {
    case .stdio(let stdio):
      let env = literalSecrets(stdio.env ?? [], name: \.name, value: \.value)
      return .entry(
        MCPServerConfiguration(
          name: stdio.name,
          transport: .stdio(
            command: stdio.command.rawValue, args: stdio.args ?? [], env: env)))
    case .http(let http):
      let headers = literalSecrets(http.headers ?? [], name: \.name, value: \.value)
      return .entry(
        MCPServerConfiguration(
          name: http.name, transport: .http(url: http.url, headers: headers)))
    case .unknown(_, let payload):
      return .unknownTransport(serverName: Self.name(inUnknownPayload: payload))
    }
  }

  /// The map of one wire `{name, value}` pair list, such as the `env` list
  /// of a stdio server or the `headers` list of an http server. Each value
  /// is a literal ``ConfiguredSecret``. A repeated name keeps the later
  /// value.
  ///
  /// - Parameters:
  ///   - pairs: The wire pairs, in wire order.
  ///   - name: The key path of the name of one pair.
  ///   - value: The key path of the value of one pair.
  /// - Returns: The map from each name to its literal value.
  private static func literalSecrets<Pair>(
    _ pairs: [Pair], name: KeyPath<Pair, String>, value: KeyPath<Pair, String>
  ) -> [String: ConfiguredSecret] {
    var secrets: [String: ConfiguredSecret] = [:]
    for pair in pairs {
      secrets[pair[keyPath: name]] = ConfiguredSecret(pair[keyPath: value])
    }
    return secrets
  }

  /// The `name` member of one client-supplied server, or `nil` for an
  /// unknown transport whose payload carries none.
  ///
  /// - Parameter clientServer: The wire value to read.
  /// - Returns: The server name, when there is one.
  private static func clientServerName(
    of clientServer: FoundationModelsACP.MCPServer
  ) -> String? {
    switch clientServer {
    case .stdio(let stdio):
      return stdio.name
    case .http(let http):
      return http.name
    case .unknown(_, let payload):
      return name(inUnknownPayload: payload)
    }
  }

  /// The `name` member of an unknown-transport payload, when the payload
  /// is an object with a string `name`.
  ///
  /// - Parameter payload: The captured members of the unknown variant.
  /// - Returns: The name, or `nil`.
  private static func name(inUnknownPayload payload: JSONValue) -> String? {
    guard case .object(let members) = payload, case .string(let name)? = members["name"] else {
      return nil
    }
    return name
  }

  // MARK: - The connect step

  /// Composes the roster, logs each refusal, connects every accepted
  /// entry at the same time, waits until each one settled, and gives the
  /// outcome of each server. A session does not use this call: it starts
  /// ``MCPBackgroundConnect`` and goes on at once. This call is the waiting
  /// form, for a caller that needs the finished composition, for example the
  /// `doctor` probe.
  ///
  /// Each stdio entry spawns a `StdioServerProcess`, whose `respawn` is
  /// the server's transport factory, so a reconnect respawns the
  /// subprocess. Each http entry connects through a fresh
  /// `HTTPClientTransport` per attempt, built from the entry's headers.
  /// Every server is awaited to `.ready`, so `withMCP(servers:)` can read
  /// its catalog. A server asks its question through the `ToolContext` of
  /// the calling run — see the type documentation.
  ///
  /// A connect failure of an entry does not throw, for a config-derived
  /// entry and for a client-supplied entry alike: the failed server is
  /// disconnected, its subprocess is shut down, and the entry gets a `.failed`
  /// outcome with the reason. Thus one broken server does not stop the
  /// other servers.
  ///
  /// Each connect makes one attempt: a server that fails gets a `.failed`
  /// outcome at once, with no retry and no delay. There is no time limit: a
  /// server that does not answer holds this call until the caller cancels. Each of
  /// these events ends an attempt with no answer:
  ///
  /// - The stdio process exits.
  /// - The caller cancels its task. This is the `$/cancel_request` of the
  ///   client, or the close of the connection. Each server that did not end
  ///   gets the outcome `.failed` with the reason
  ///   ``ServerOutcome/FailureReason/connectCancelled``.
  ///
  /// - Parameters:
  ///   - mode: The tool mode of the session. In `sandboxed` the roster
  ///     refuses each stdio entry before the connect step, and each
  ///     process gets the mode as a second guard.
  ///   - section: The decoded `mcp:` section.
  ///   - clientServers: The client-supplied per-session servers.
  ///   - userPresence: Whether a user can answer the questions of the
  ///     servers. Each server gets it: a headless server advertises no
  ///     elicitation capability. The session surface and the `doctor`
  ///     probe give it; the default is Multitool's default.
  ///   - httpConfiguration: Changes the session configuration of each http
  ///     server. The default changes nothing.
  /// - Returns: The connected composition.
  static func connectServers(
    mode: ToolMode,
    section: MCPToolSection,
    clientServers: [FoundationModelsACP.MCPServer],
    userPresence: UserPresence = .interactive,
    httpConfiguration: @escaping HTTPConfiguration = { $0 }
  ) async -> ConnectedServers {
    let connect = MCPBackgroundConnect(
      roster: composeRoster(mode: mode, section: section, clientServers: clientServers),
      mode: mode, userPresence: userPresence, httpConfiguration: httpConfiguration)
    connect.start { _, _ in }
    await withTaskCancellationHandler {
      try? await connect.waitUntilSettled()
    } onCancel: {
      Task { await connect.stop() }
    }
    // A cancel ends each connect that runs. `stop()` waits for the end of the connects, thus the
    // outcomes are final when it returns.
    await connect.stop()
    return connect.connected
  }

  /// Changes the session configuration of the `HTTPClientTransport` of each http server after
  /// the headers of the entry are in it. A test gives the configuration of an in-process server
  /// (`LoopbackHTTPServer`); the host gives none.
  typealias HTTPConfiguration = @Sendable (URLSessionConfiguration) -> URLSessionConfiguration

  /// Writes one log record for an outcome: an `info` record for a connected server and for a
  /// server that connects, and a `warning` record for a failed server. The metadata of the record
  /// is ``ServerOutcome/logMetadata``, and the message does not hold the server name.
  ///
  /// - Parameter outcome: The outcome.
  static func log(outcome: ServerOutcome) {
    ACPAgentTelemetry.logger(.mcpComposition).log(
      level: outcome.result.logLevel, outcome.result.logMessage, metadata: outcome.logMetadata)
  }

  /// The ``ACPAgentTelemetry/AttributeKey/mcpServerTransport`` value of a
  /// stdio server.
  private static let stdioTransportName = "stdio"

  /// The ``ACPAgentTelemetry/AttributeKey/mcpServerTransport`` value of an
  /// http server.
  private static let httpTransportName = "http"

  /// Connects one entry and waits until the server is `.ready`.
  ///
  /// The connect runs in one MCP connect span (``AgentTracing``), a child
  /// of the span of the request that composes the session. The span
  /// carries the server name and the transport. A connect that throws gives
  /// the span the error status and the type of the error, never the
  /// description of the error. A slow server can hold the connect for a
  /// long time, so the span writes one "enter" record when it opens. The
  /// span and the record never carry the command arguments, an `env`
  /// value, a `headers` value or the URL.
  ///
  /// A connect that throws also adds one to the `mcp_connect_failures`
  /// counter (``AgentMetrics``), with the transport and never the server
  /// name.
  ///
  /// - Parameters:
  ///   - entry: The entry to connect.
  ///   - mode: The tool mode that a stdio process gets.
  ///   - httpConfiguration: Changes the session configuration of an http server.
  ///   - server: The server to connect, named for the entry. The caller
  ///     disconnects it when the connect throws.
  ///   - spawnedProcesses: Where the shutdown handle of a spawned stdio
  ///     subprocess is recorded — appended before the connect, so the
  ///     caller's failure path can shut it down.
  /// - Throws: What the process construction, the connect, or the ready
  ///   wait throws.
  static func connect(
    entry: MCPServerConfiguration,
    mode: ToolMode,
    httpConfiguration: @escaping HTTPConfiguration,
    server: FoundationModelsMultitool.MCPServer,
    spawnedProcesses: inout [StdioServerProcess.ShutdownHandle]
  ) async throws {
    let transportName = transport(of: entry.transport).wireName
    do {
      try await AgentTracing.withEnteredSpan(
        ACPAgentTelemetry.SpanName.mcpConnect,
        logger: ACPAgentTelemetry.logger(.mcpComposition),
        attributes: { attributes in
          attributes[ACPAgentTelemetry.AttributeKey.mcpServerName] = entry.name
          attributes[ACPAgentTelemetry.AttributeKey.mcpServerTransport] = transportName
        },
        metadata: [ACPAgentTelemetry.LogMetadataKey.mcpServerName: "\(entry.name)"]
      ) { _ in
        try await connectToReady(
          entry: entry, mode: mode, httpConfiguration: httpConfiguration, server: server,
          spawnedProcesses: &spawnedProcesses)
      }
    } catch {
      AgentMetrics.recordMCPConnectFailure(transport: transportName)
      throw error
    }
  }

  /// The transport of one entry, for the connect span and the outcome.
  ///
  /// - Parameter transport: The transport of the entry.
  /// - Returns: `.stdio` or `.http`.
  static func transport(
    of transport: MCPServerConfiguration.Transport
  ) -> ServerOutcome.Transport {
    switch transport {
    case .stdio: .stdio
    case .http: .http
    }
  }

  /// Connects one entry and waits until the server is `.ready`: the work
  /// of ``connect(entry:mode:httpConfiguration:server:spawnedProcesses:)`` in
  /// the connect span.
  ///
  /// A cancel of the caller ends the connect (``connectUntilCancelled(_:via:)``).
  ///
  /// - Parameters:
  ///   - entry: The entry to connect.
  ///   - mode: The tool mode that a stdio process gets. In `sandboxed`
  ///     Multitool refuses to spawn the process
  ///     (`StdioServerProcessError.notAvailable(mode:)`).
  ///   - httpConfiguration: Changes the session configuration of an http server.
  ///   - server: The server to connect.
  ///   - spawnedProcesses: Where the shutdown handle of a spawned stdio subprocess is recorded.
  /// - Throws: What the process construction, the connect, or the ready
  ///   wait throws.
  private static func connectToReady(
    entry: MCPServerConfiguration,
    mode: ToolMode,
    httpConfiguration: @escaping HTTPConfiguration,
    server: FoundationModelsMultitool.MCPServer,
    spawnedProcesses: inout [StdioServerProcess.ShutdownHandle]
  ) async throws {
    switch entry.transport {
    case .stdio(let command, let args, let env):
      let process = try StdioServerProcess(
        command: command, args: args, env: envVariables(env), name: entry.name, mode: mode)
      spawnedProcesses.append(process.shutdownHandle)
      try await connectUntilCancelled(server, via: spawnInLine(process))
    case .http(let url, let headers):
      guard let endpoint = URL(string: url), endpoint.scheme != nil else {
        throw MCPCompositionError.invalidServerURL(serverName: entry.name, url: url)
      }
      try await connectUntilCancelled(
        server,
        via: httpTransportFactory(
          endpoint: endpoint, headers: headers, httpConfiguration: httpConfiguration))
    }
  }

  /// The transport factory of a stdio process: each spawn waits for its turn in
  /// ``StdioSpawnLine``, so no two spawns of the process overlap.
  ///
  /// - Parameter process: The process whose `respawn` the factory calls.
  /// - Returns: The factory.
  static func spawnInLine(_ process: StdioServerProcess) -> TransportFactory {
    { try await StdioSpawnLine.shared.run { try await process.respawn() } }
  }

  /// Makes one connect attempt and waits until the server is `.ready`. A
  /// cancel of the current task ends the attempt. The attempt has no time limit: a server that
  /// does not answer holds it until the cancel.
  ///
  /// `MCPServer.connect(via:)` obeys the cancel of its task and throws
  /// `CancellationError` at once (Multitool, 2026-12-06). It throws the same
  /// error for a connect that a `disconnect()` or a newer connect replaced.
  /// The cancel handler also disconnects the server, so the wait for the
  /// ready state ends and no attempt stays that started before the cancel. An
  /// attempt that starts after it calls the factory in a cancelled task, so
  /// it makes no transport and no process.
  ///
  /// - Parameters:
  ///   - server: The server.
  ///   - factory: Makes the transport of the attempt.
  /// - Throws: `CancellationError` after a cancel of the current task,
  ///   ``MCPCompositionError/connectReplaced`` when a disconnect or a newer
  ///   connect replaced the connect, and what the factory, the connect or the
  ///   ready wait throws.
  static func connectUntilCancelled(
    _ server: FoundationModelsMultitool.MCPServer, via factory: @escaping TransportFactory
  ) async throws {
    do {
      try await withTaskCancellationHandler {
        try await server.connect(via: {
          try Task.checkCancellation()
          return try await factory()
        })
        try await server.waitUntilReady()
      } onCancel: {
        Task { await server.disconnect() }
      }
    } catch {
      // The error of a disconnected server tells of the disconnect, and not
      // of the cancel. A `CancellationError` of a task that no one cancelled
      // tells that a disconnect or a newer connect replaced the connect.
      try Task.checkCancellation()
      if error is CancellationError {
        throw MCPCompositionError.connectReplaced
      }
      throw error
    }
  }

  /// The config env mapping as the ordered pair list a spawn takes, in
  /// name order so a spawn is deterministic. The pairs layer onto the
  /// inherited environment; they never replace it.
  ///
  /// Each pair holds the value of its ``ConfiguredSecret``: the literal,
  /// or the value that the loader got for a `keychain:` reference. A
  /// reference with no value gives no pair, and never an empty one.
  ///
  /// The inherited environment is the environment of the process, not
  /// ``CatalogContext/environment``: `StdioServerProcess` of Multitool
  /// builds the environment of the child from `environ`, and it takes no
  /// other base.
  ///
  /// - Parameter env: The env mapping of one entry.
  /// - Returns: The ordered pairs.
  static func envVariables(_ env: [String: ConfiguredSecret]) -> [StdioServerProcess.EnvVariable] {
    env.resolvedValues.sorted { $0.key < $1.key }
      .map { StdioServerProcess.EnvVariable(name: $0.key, value: $0.value) }
  }

  /// The transport factory of one entry for a connect that the registry starts after an edit
  /// (``MCPEditTransports``): the same transport as the first connect of a session. A stdio entry
  /// gets its own `StdioServerProcess`: the disconnect of the server ends its program.
  ///
  /// - Parameters:
  ///   - entry: The entry, with each secret that it may use resolved.
  ///   - mode: The tool mode that a stdio process gets.
  ///   - httpConfiguration: Changes the session configuration of an http server. The default
  ///     changes nothing.
  /// - Returns: The factory.
  /// - Throws: What the process construction throws, and
  ///   ``MCPCompositionError/invalidServerURL(serverName:url:)``.
  static func transportFactory(
    of entry: MCPServerConfiguration, mode: ToolMode,
    httpConfiguration: @escaping HTTPConfiguration = { $0 }
  ) throws -> TransportFactory {
    switch entry.transport {
    case .stdio(let command, let args, let env):
      let process = try StdioServerProcess(
        command: command, args: args, env: envVariables(env), name: entry.name, mode: mode)
      return spawnInLine(process)
    case .http(let url, let headers):
      guard let endpoint = URL(string: url), endpoint.scheme != nil else {
        throw MCPCompositionError.invalidServerURL(serverName: entry.name, url: url)
      }
      return httpTransportFactory(
        endpoint: endpoint, headers: headers, httpConfiguration: httpConfiguration)
    }
  }

  /// A transport factory that builds a fresh `HTTPClientTransport` per
  /// connect attempt, with `headers` applied to every request.
  ///
  /// - Parameters:
  ///   - endpoint: The server URL.
  ///   - headers: The headers of the entry — the auth carrier of an http
  ///     server. Authorization stays the job of the host.
  ///   - httpConfiguration: Changes the session configuration after the headers are in it.
  /// - Returns: The factory a server connects and reconnects through.
  private static func httpTransportFactory(
    endpoint: URL, headers: [String: ConfiguredSecret], httpConfiguration: @escaping HTTPConfiguration
  ) -> TransportFactory {
    {
      HTTPClientTransport(
        endpoint: endpoint,
        configuration: httpConfiguration(sessionConfiguration(headers: headers)))
    }
  }

  /// The session configuration of one connect attempt to an http server:
  /// an ephemeral session with each header of the entry in
  /// `httpAdditionalHeaders`.
  ///
  /// Each header holds the value of its ``ConfiguredSecret``: the literal,
  /// or the value that the loader got for a `keychain:` reference. A
  /// reference with no value gives no header, and never an empty one.
  ///
  /// - Parameter headers: The headers of the entry.
  /// - Returns: The session configuration.
  static func sessionConfiguration(headers: [String: ConfiguredSecret]) -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    let values = headers.resolvedValues
    if !values.isEmpty {
      configuration.httpAdditionalHeaders = values
    }
    return configuration
  }

  /// Disconnects each server and shuts each subprocess down — the cleanup
  /// of a server whose connect failed.
  ///
  /// - Parameters:
  ///   - servers: The servers already connected.
  ///   - processes: The shutdown handles of the subprocesses already spawned.
  static func shutDown(
    servers: [FoundationModelsMultitool.MCPServer], processes: [StdioServerProcess.ShutdownHandle]
  ) async {
    for server in servers {
      await server.disconnect()
    }
    for process in processes {
      await process.shutdown()
    }
  }
}
