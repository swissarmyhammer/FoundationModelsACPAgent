import FoundationModelsACP
import Logging
import Tracing

/// The telemetry vocabulary of the agent: the name of each span it opens, the
/// key of each attribute those spans carry, the name and the dimensions of each
/// metric it records, the key of each log metadata value it writes, and the
/// rule that selects the tracer a call opens its span through.
///
/// This is the one location of the vocabulary, so each name is written one
/// time and each call site reads it from here. A name here is part of the
/// observable surface of the agent: a dashboard, a query or an alert can use
/// it. Change a name only as a deliberate break.
///
/// The package uses only the telemetry APIs: `swift-distributed-tracing`,
/// `swift-log` and `swift-metrics`. These are abstractions and not exporters.
/// Until an executable bootstraps a backend, each API is a no-op, so an
/// application that does not collect telemetry pays nothing.
///
/// ## No content
///
/// A span attribute, a log message, a log metadata value and a metric
/// dimension must never carry prompt text, response text, tool arguments, tool
/// output or file content. The telemetry leaves the process through the
/// backend that the executable bootstrapped, and the agent cannot know where
/// that backend sends the data. Identifiers, names, counts and sizes are safe.
/// Content is not safe.
///
/// `TelemetryContentSafetyTests` proves this rule. It puts a unique marker in
/// the prompt text, the model response, the tool arguments, the tool output,
/// the slash-command arguments, the elicitation answer, an MCP `env` value, an
/// MCP `headers` value, a `config.yaml` value and the content of two
/// instructions files. It then drives the agent over the wire in a
/// `TelemetryCapture` of FoundationModelsExtras, and fails when a span name,
/// a span attribute, a span event, a recorded error, a log message, a log
/// metadata value, a metric name or a metric dimension holds a marker.
enum ACPAgentTelemetry {
  /// The module name. Each span name and each logger label starts with it
  /// and a dot.
  private static let moduleName = "FoundationModelsACPAgent"

  /// The operation name of each span the agent opens.
  ///
  /// Each name starts with the module prefix, so a reader can find the spans
  /// of the agent in a trace that also holds the spans of Router and of the
  /// client.
  enum SpanName {
    /// The text at the start of each name below.
    private static let prefix = moduleName + "."

    /// One ACP `initialize` request.
    static let initialize = prefix + "initialize"

    /// One ACP `session/new` request.
    static let sessionNew = prefix + "sessionNew"

    /// One ACP `session/resume` request.
    static let sessionResume = prefix + "sessionResume"

    /// One ACP `session/prompt` request, from the prompt in to the stop
    /// reason out.
    static let prompt = prefix + "prompt"

    /// One ACP `session/cancel` notification.
    static let cancel = prefix + "cancel"

    /// One slash command that the agent runs.
    static let command = prefix + "command"

    /// One elicitation that the relay sends to the client.
    static let elicitation = prefix + "elicitation"

    /// One connection to an MCP server.
    static let mcpConnect = prefix + "mcpConnect"

    /// One stage of the start of the agent (``StartStage``), with the stage in the attribute
    /// ``AttributeKey/startStage``.
    static let startStage = prefix + "startStage"
  }

  /// The key of each attribute that a span of the agent carries.
  ///
  /// Obey the "No content" rule of ``ACPAgentTelemetry`` before you add a
  /// key: a key names an identifier, a name, a count or a size, and never
  /// the content of the client.
  ///
  /// The log metadata keys read some of these keys.
  enum AttributeKey {
    /// The ACP method of the request, for example `session/prompt`.
    static let acpMethod = "acp.method"

    /// The ACP session id that the work runs on.
    static let sessionId = "session.id"

    /// The ACP session id of the parent of the session that the work runs
    /// on. Only a sub-agent session has a parent. Router uses the same key.
    static let parentSessionId = "session.parent_id"

    /// The ACP stop reason that ended a prompt.
    static let promptStopReason = "prompt.stop_reason"

    /// The name of the slash command, without the leading `/`.
    static let commandName = "command.name"

    /// The kind of the slash command: a ``CommandKind`` raw value.
    static let commandKind = "command.kind"

    /// The mode of the elicitation: `form` or `url`.
    static let elicitationMode = "elicitation.mode"

    /// How the elicitation ended: accept, decline or cancel.
    static let elicitationOutcome = "elicitation.outcome"

    /// Why Router ended an elicitation with no answer of the client: the
    /// reason of the response, for example "run cancelled".
    static let elicitationEndReason = "elicitation.end_reason"

    /// The configured name of the MCP server.
    static let mcpServerName = "mcp.server.name"

    /// The transport of the MCP server: `stdio` or `http`.
    static let mcpServerTransport = "mcp.server.transport"

    /// The type name of the error that ended the work. Never the error
    /// message, because a message can hold content.
    static let errorType = "error.type"

    /// The stage of the start that the span covers: a ``StartStage`` raw value.
    static let startStage = "start.stage"
  }

  /// The name of each metric that the agent records.
  ///
  /// Each name starts with the module prefix, in the snake case form that
  /// metric backends expect.
  enum MetricName {
    /// The text at the start of each name below.
    private static let prefix = "foundation_models_acp_agent."

    /// A counter: one for each prompt that ended or that the agent
    /// refused.
    static let prompts = prefix + "prompts"

    /// A timer: the duration of each prompt.
    static let promptDuration = prefix + "prompt_duration"

    /// A gauge: the number of sessions that are open now.
    static let activeSessions = prefix + "active_sessions"

    /// A counter: one for each slash command that the agent ran or
    /// refused.
    static let commands = prefix + "commands"

    /// A counter: one for each MCP server connection that failed.
    static let mcpConnectFailures = prefix + "mcp_connect_failures"
  }

  /// The key of each dimension that a metric of the agent carries.
  ///
  /// The "No content" rule of ``ACPAgentTelemetry`` applies. Each dimension
  /// also has a small, known set of values, because each different value
  /// makes a different time series.
  enum MetricDimension {
    /// The ACP stop reason of a prompt.
    static let stopReason = "stop_reason"

    /// The kind of a slash command. The same key as the span attribute.
    static let commandKind = AttributeKey.commandKind

    /// How the work ended.
    static let outcome = "outcome"

    /// The transport of an MCP server.
    static let transport = "transport"
  }

  /// The key of each identifier that a log record of the agent carries as
  /// metadata.
  ///
  /// Each key is the same key as the span attribute for the same value, so
  /// a query can join a log record to its span. The "No content" rule of
  /// ``ACPAgentTelemetry`` applies to the metadata values and to the log
  /// message.
  ///
  /// A key for a value that no span carries uses the key that Router or
  /// Extras uses for the same value, where one exists.
  enum LogMetadataKey {
    /// The ACP session id.
    static let sessionId = AttributeKey.sessionId

    /// The ACP session id of the parent of the session. Only a record about
    /// a sub-agent session holds it.
    static let parentSessionId = AttributeKey.parentSessionId

    /// The ACP method of the request.
    static let acpMethod = AttributeKey.acpMethod

    /// The ACP stop reason of a prompt.
    static let stopReason = AttributeKey.promptStopReason

    /// The type name of an error. Never the error message, because a
    /// message can hold content.
    static let errorType = AttributeKey.errorType

    /// The enum case of an error, without its payload, because a payload
    /// can hold content.
    static let errorCase = "error.case"

    /// The session key of a snapshot timeline: the name of its shadow
    /// folder, which is the ACP session id of the lineage.
    static let snapshotSessionKey = "snapshot.session_key"

    /// The model reference that a session generates with. Router uses
    /// the same key.
    static let modelRef = "model.ref"

    /// The id of a tool call on the wire. A run of a tool has the same
    /// id: its completion token is the tool call id.
    static let toolCallId = "tool_call.id"

    /// The name of a tool. Extras uses the same key.
    static let toolName = "tool.name"

    /// The id of an agent of the agent catalog, or of the `AGENT.md` of a
    /// working directory.
    static let agentID = "agent.id"

    /// The id of a recorded transcript entry.
    static let entryId = "transcript.entry_id"

    /// The id of a schedule: the name of its folder. The value is an id,
    /// not content.
    static let scheduleId = "schedule.id"

    /// The display id of each marketplace that a marketplace sync step names. The value is
    /// a list of ids, never an error text or a URL.
    static let marketplaceIds = "marketplace.ids"

    /// The code of the typed cause of a failed marketplace sync step
    /// (`MarketplaceSyncFailureCause`, for example `unreachable`). The value is a code, never an
    /// error text or a URL.
    static let marketplaceSyncCause = "marketplace.sync.cause"

    /// The number of entries of a retained history, for example of a history that a resume
    /// rebuilt from the transcript.
    static let entryCount = "transcript.entry_count"

    /// The case of a Router session event, without its payload, because
    /// a payload can hold content.
    static let eventKind = "event.kind"

    /// The text of a Router report: a stall, a repetition stop or a
    /// reasoning stop. It holds times, counts and settings only.
    static let routerReport = "router.report"

    /// The prompt tokens of a prompt, summed over all its generation
    /// calls. A tool loop feeds the whole render again at each call, so
    /// this sum is not the size of the context. Router uses the same key.
    static let tokensIn = "tokens.in"

    /// The completion tokens of a prompt, summed over all its generation
    /// calls. Router uses the same key.
    static let tokensOut = "tokens.out"

    /// The fill of the last generation call of a prompt: the fed and
    /// generated tokens of that call over the context window, or
    /// `unknown` when no call report gave it.
    static let lastCallContextFill = "context.last_call_fill"

    /// The largest fill of all generation calls of a prompt, or
    /// `unknown` when no call report gave it.
    static let peakContextFill = "context.peak_fill"

    /// The reasoning tokens of the last pass that Router stopped for its
    /// reasoning, in the record of a cut prompt (task ^dcmsxpw).
    static let reasoningTokens = "reasoning.tokens"

    /// The limit that the last pass stopped for its reasoning reached, or
    /// `none` when the pass ended inside its reasoning before a limit.
    static let reasoningLimit = "reasoning.limit"

    /// The number of generate calls of a prompt that Router stopped: the
    /// repetition stops and the reasoning stops.
    static let routerStops = "router.stops"

    /// The number of Router stops of a prompt that a recovery followed.
    static let routerRecoveries = "router.recoveries"

    /// The number of files that the files verbs of a prompt changed.
    static let filesChanged = "files.changed"

    /// The working context of a session, in tokens.
    static let contextTokens = "context.tokens"

    /// The working context, in tokens, that a restored session was
    /// recorded at.
    static let recordedContextTokens = "context.recorded_tokens"

    /// The working context, in tokens, that the restoring profile
    /// resolved.
    static let resolvedContextTokens = "context.resolved_tokens"

    /// The fraction of the context at which the compaction starts.
    static let compactionTriggerFraction = "compaction.trigger_fraction"

    /// The fraction of the context that the compaction goes down to.
    static let compactionTargetFraction = "compaction.target_fraction"

    /// The `SignalID` of the `cancelAll()` signal that a `session/cancel`
    /// sent.
    static let cancelSignalId = "cancel.signal_id"

    /// Why the connection closed: `endOfInput`, `transportFailed` or
    /// `closedLocally`. It is the case name of `ConnectionCloseReason`,
    /// without the error of a failed transport.
    static let connectionCloseReason = "connection.close_reason"

    /// The name of the ACP client, from its `initialize` request.
    static let clientName = "client.name"

    /// The version of the ACP client, from its `initialize` request.
    static let clientVersion = "client.version"

    /// The protocol version that the client sent.
    static let requestedProtocolVersion = "acp.protocol_version.requested"

    /// The protocol version that the agent answered with.
    static let answeredProtocolVersion = "acp.protocol_version.answered"

    /// The name of a slash command, without the leading `/`.
    static let commandName = AttributeKey.commandName

    /// The configured name of an MCP server. A refusal of `mcp: false`
    /// that covers more than one server gives an array of names.
    static let mcpServerName = AttributeKey.mcpServerName

    /// Why the composition refused a client-supplied MCP server: the
    /// name of the refusal case.
    static let mcpRefusalReason = "mcp.server.refusal_reason"

    /// The transport of an MCP server: `stdio` or `http`.
    static let mcpServerTransport = AttributeKey.mcpServerTransport

    /// The source of the entry of an MCP server: `config` or `client`.
    static let mcpServerOrigin = "mcp.server.origin"

    /// The result of the composition of an MCP server: `connected` or
    /// `failed`.
    static let mcpServerResult = "mcp.server.result"

    /// Why the composition did not connect an MCP server: the name of
    /// the failure reason case. Never the description of an error,
    /// because a description can hold a URL or a secret.
    static let mcpFailureReason = "mcp.server.failure_reason"

    /// The id of an elicitation.
    static let elicitationId = "elicitation.id"

    /// The mode of an elicitation: `form` or `url`.
    static let elicitationMode = AttributeKey.elicitationMode

    /// Why the relay declined an elicitation: the name of the decline
    /// reason.
    static let elicitationDeclineReason = "elicitation.decline_reason"

    /// How an elicitation ended: accept, decline or cancel.
    static let elicitationOutcome = AttributeKey.elicitationOutcome

    /// Why Router ended an elicitation with no answer of the client.
    static let elicitationEndReason = AttributeKey.elicitationEndReason

    /// The name of a `config.yaml` section, as a dotted key path. Never
    /// a value of the section, because a value can be a secret.
    static let configSection = "config.section"

    /// The name of a model profile. A name is a file name, never the
    /// content of the profile file.
    static let profileName = "profile.name"

    /// The path of a file that the agent reads or writes. Never the
    /// content of the file.
    static let filePath = "file.path"

    /// The W3C trace id of the span that an "enter" record starts.
    /// `TracedCall` of Extras uses the same key.
    static let traceId = "trace.id"

    /// The W3C span id of the span that an "enter" record starts.
    /// `TracedCall` of Extras uses the same key.
    static let spanId = "span.id"
  }

  /// The default text that ``caseName(of:fallback:)`` gives for a value
  /// that shows no case label.
  private static let unknownCaseName = "unknown"

  /// The name of the enum case of `value`, without its payload.
  ///
  /// A log record uses it in place of the description of an event or an
  /// error, because a payload can hold content: a Router `answered` event
  /// holds the answer text, for example.
  ///
  /// - Parameters:
  ///   - value: The value. Only an enum value can give a case label.
  ///   - fallback: The text for a value that shows no case label. The
  ///     default is `unknown`.
  /// - Returns: The case label, or `fallback` for a case with no payload
  ///   and for a value that is not an enum. A case with no payload shows no
  ///   label, and its description can be a text of the type.
  static func caseName(of value: Any, fallback: @autoclosure () -> String = unknownCaseName)
    -> String
  {
    guard isEnum(value) else {
      return fallback()
    }
    return Mirror(reflecting: value).children.first?.label ?? fallback()
  }

  /// Tells if `value` is an enum value.
  ///
  /// The first mirror child of a struct or a class is a stored property,
  /// not a case. Thus only an enum value can give a case label.
  ///
  /// - Parameter value: The value to examine.
  /// - Returns: `true` when the mirror of `value` shows the enum style.
  private static func isEnum(_ value: Any) -> Bool {
    Mirror(reflecting: value).displayStyle == .enum
  }

  /// The name of the case of `error`, without its payload.
  ///
  /// An enum case with a payload gives its label. An enum case with no
  /// payload gives its description: that case holds no value, thus its
  /// description is a fixed text and not content. An error that is not an
  /// enum gives its type name.
  ///
  /// - Parameter error: The error.
  /// - Returns: The case name, or the type name of a non-enum error.
  static func errorCaseName(of error: any Error) -> String {
    guard isEnum(error) else {
      return errorTypeName(of: error)
    }
    return caseName(of: error, fallback: String(describing: error))
  }

  /// The metadata of a record about the snapshot timeline of one session
  /// key: the key and, for a failure, the case of the error. A record has
  /// no path, because a path can hold content.
  ///
  /// - Parameters:
  ///   - sessionKey: The session key of the timeline.
  ///   - error: The error of the operation, or `nil` for a record with no
  ///     error.
  /// - Returns: The ``LogMetadataKey/snapshotSessionKey`` value, and the
  ///   ``LogMetadataKey/errorCase`` value when `error` is not `nil`.
  static func snapshotKeyMetadata(_ sessionKey: String, error: (any Error)? = nil)
    -> Logger.Metadata
  {
    var metadata: Logger.Metadata = [LogMetadataKey.snapshotSessionKey: "\(sessionKey)"]
    if let error {
      metadata[LogMetadataKey.errorCase] = "\(errorCaseName(of: error))"
    }
    return metadata
  }

  /// The metadata of a record about one session: its session id and, for a
  /// sub-agent session, the session id of its parent.
  ///
  /// - Parameters:
  ///   - sessionId: The ACP session id.
  ///   - parent: The ACP session id of the parent, or `nil` for a root
  ///     session.
  /// - Returns: The ``LogMetadataKey/sessionId`` value, and the
  ///   ``LogMetadataKey/parentSessionId`` value when `parent` is not `nil`.
  static func sessionMetadata(_ sessionId: SessionId, parent: SessionId? = nil)
    -> Logger.Metadata
  {
    var metadata: Logger.Metadata = [LogMetadataKey.sessionId: "\(sessionId.rawValue)"]
    if let parent {
      metadata[LogMetadataKey.parentSessionId] = "\(parent.rawValue)"
    }
    return metadata
  }

  /// The metadata of a record about the model work of one session: the
  /// session id, the parent session id of a sub-agent session, and the model
  /// reference.
  ///
  /// - Parameters:
  ///   - sessionId: The ACP session id.
  ///   - parent: The ACP session id of the parent, or `nil` for a root
  ///     session.
  ///   - modelRef: The model reference that the session generates with.
  /// - Returns: The ``sessionMetadata(_:parent:)`` values and the
  ///   ``LogMetadataKey/modelRef`` value.
  static func modelMetadata(sessionId: SessionId, parent: SessionId? = nil, modelRef: String)
    -> Logger.Metadata
  {
    var metadata = sessionMetadata(sessionId, parent: parent)
    metadata[LogMetadataKey.modelRef] = "\(modelRef)"
    return metadata
  }

  /// The metadata of an error in one session: the session id, the parent
  /// session id of a sub-agent session, and the type name of the error,
  /// never its message.
  ///
  /// - Parameters:
  ///   - error: The error.
  ///   - sessionId: The ACP session id.
  ///   - parent: The ACP session id of the parent, or `nil` for a root
  ///     session.
  /// - Returns: The ``sessionMetadata(_:parent:)`` values and the
  ///   ``LogMetadataKey/errorType`` value.
  static func errorMetadata(_ error: any Error, sessionId: SessionId, parent: SessionId? = nil)
    -> Logger.Metadata
  {
    sessionMetadata(sessionId, parent: parent).merging(errorMetadata(error)) { current, _ in
      current
    }
  }

  /// The metadata of an error that no session owns: the type name of the
  /// error, never its message.
  ///
  /// - Parameter error: The error.
  /// - Returns: The ``LogMetadataKey/errorType`` value.
  static func errorMetadata(_ error: any Error) -> Logger.Metadata {
    [LogMetadataKey.errorType: "\(errorTypeName(of: error))"]
  }

  /// The type name of `error`, for the ``AttributeKey/errorType`` attribute
  /// and the ``LogMetadataKey/errorType`` metadata value.
  ///
  /// - Parameter error: The error.
  /// - Returns: The full type name, with its module, for example
  ///   `FoundationModelsACP.RequestError`. Never the error message, because a
  ///   message can hold content.
  static func errorTypeName(of error: any Error) -> String {
    String(reflecting: type(of: error))
  }

  /// The text before the span name in the message of an "enter" record.
  /// It is the text that `TracedCall` of FoundationModelsExtras writes.
  private static let enterMessagePrefix = "enter "

  /// The message of the "enter" record of the span with the name
  /// `spanName`: the record that a call writes when it starts, so that a
  /// call that hangs shows as a record with no span that ends.
  ///
  /// - Parameter spanName: The name of the span of the call.
  /// - Returns: `enter <spanName>`, the message that `TracedCall` writes.
  static func enterMessage(forSpanNamed spanName: String) -> String {
    enterMessagePrefix + spanName
  }

  /// The metadata of a record about one file: its path, never its content.
  ///
  /// - Parameter path: The path of the file.
  /// - Returns: The ``LogMetadataKey/filePath`` value.
  static func fileMetadata(path: String) -> Logger.Metadata {
    [LogMetadataKey.filePath: "\(path)"]
  }

  /// The category of each logger that the agent makes. The label of the
  /// logger is the module name, a dot and the raw value.
  enum LoggerCategory: String {
    /// The session surface: the order rule and the session budget.
    case session = "Session"

    /// The prompt execution: the prompt state, the update sends, the
    /// event projection, the terminal stream and the ignored events.
    case promptExecution = "PromptExecution"

    /// The handshake: the version negotiation and the client identity.
    case initialization = "Initialization"

    /// The resume surface: the cwd pre-check, the restore reports and the
    /// root-set update.
    case sessionResume = "SessionResume"

    /// The session lifecycle: the disk removals of a delete, and the
    /// close of the open sessions after the connection closed.
    case sessionLifecycle = "SessionLifecycle"

    /// The elicitation relay: the round trips, the declines and the
    /// dropped late answers.
    case elicitationRelay = "ElicitationRelay"

    /// The command registry: the merge wins and the reserved-name drops.
    case commands = "Commands"

    /// The MCP composition: the refusals of client-supplied servers, and
    /// the outcome of each server.
    case mcpComposition = "MCPComposition"

    /// The agents composition: a session tool of an agent run that did
    /// not build.
    case agentsComposition = "AgentsComposition"

    /// The announcement of agent runs. This category covers a link to the tool call of a run
    /// that could not be read or written.
    case subagentAnnouncement = "SubagentAnnouncement"

    /// The GraphQL tunnel: a notification of a subscription that could
    /// not reach its client, and a coded error that did not encode.
    case graphQLTunnel = "GraphQLTunnel"

    /// The transcripts module: the read of the session folders and of
    /// the project store of the home.
    case transcripts = "Transcripts"

    /// The configuration loader: the unknown sections of `config.yaml`.
    case configuration = "Configuration"

    /// The instructions assembler: the files that do not read as text.
    case instructions = "Instructions"

    /// The code context leases: a release for a manager that the table does
    /// not hold.
    case codeContext = "CodeContext"

    /// The updates of the transcript search index: a session whose facts or
    /// history did not read, and a folder that the reconcile did not read.
    case transcriptSearch = "TranscriptSearch"

    /// The shell stores: an item whose file mode could not change.
    case shellStore = "ShellStore"

    /// The scheduler of the process: a Mac with no machine id, a scheduler
    /// that did not start, and a schedule record file that did not read.
    case schedules = "Schedules"

    /// The open file limit of the process (``ProcessDescriptorLimit``): the
    /// soft limit before and after the start of the process, and a failed
    /// read or write of the limit.
    case descriptorLimit = "DescriptorLimit"
  }

  /// Makes a new logger for `category`.
  ///
  /// Call it at the log call, and do not keep the result in a global or a
  /// `static let`. A logger keeps the handler that the logging system gave
  /// it when it was made. Thus a logger made before the logging bootstrap of
  /// the executable, or before a `TelemetryCapture` of a test, does not
  /// write to the backend of that bootstrap or capture.
  ///
  /// - Parameter category: The part of the agent that writes the records.
  /// - Returns: A logger with the label `FoundationModelsACPAgent.<Category>`.
  static func logger(_ category: LoggerCategory) -> Logger {
    Logger(label: moduleName + "." + category.rawValue)
  }

  /// The tracer that a call opens its span through.
  ///
  /// `nil` is the resolve-late shape, and it is the default of the whole
  /// package: an executable that bootstraps a tracing backend *after* it
  /// makes the agent still traces, because the tracer is read only when the
  /// call starts.
  ///
  /// - Parameter explicit: The tracer the agent was made with, or `nil` to
  ///   read the bootstrapped tracer now.
  /// - Returns: `explicit` when it is set, else `InstrumentationSystem.tracer`.
  static func tracer(explicit: (any Tracer)?) -> any Tracer {
    explicit ?? InstrumentationSystem.tracer
  }
}
