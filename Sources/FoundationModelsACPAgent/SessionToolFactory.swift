import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsExtras

/// What a ``SessionToolFactory`` knows of the session that it makes tools for.
public struct SessionToolContext: Sendable {
  /// The working directory of the session.
  public let workingDirectory: URL

  /// The name of the agent: the dotfolder name that the host chose.
  public let agentName: String

  /// A short text (``sessionTagLength`` characters) that differs for each composition of a session. A
  /// factory that needs an actor for each session builds its name from the
  /// agent name and this tag, so that two sessions of one folder do not
  /// share an actor.
  public let sessionTag: String

  /// The `tools:` section of the configuration of the session. A factory
  /// makes no tool for a section that is off (for example
  /// ``ToolsConfiguration/kanban``).
  public let tools: ToolsConfiguration

  /// Makes a context.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - agentName: The name of the agent.
  ///   - sessionTag: The tag of the session.
  ///   - tools: The `tools:` section of the configuration. Defaults to the
  ///     default roster.
  public init(
    workingDirectory: URL, agentName: String, sessionTag: String,
    tools: ToolsConfiguration = ToolsConfiguration()
  ) {
    self.tools = tools
    self.workingDirectory = workingDirectory
    self.agentName = agentName
    self.sessionTag = sessionTag
  }

  /// A name for the actor of the session: the agent name and the tag.
  public var actorName: String {
    "\(agentName) \(sessionTag)"
  }

  /// The length of a tag, in characters.
  static let sessionTagLength = 8

  /// Makes a tag: the first ``sessionTagLength`` characters of a new UUID.
  ///
  /// - Returns: The tag.
  static func makeSessionTag() -> String {
    String(UUID().uuidString.prefix(sessionTagLength))
  }
}

/// The tag of a session, kept with its recording so that a resume gets the same
/// tag, and so the same actor, as the session had before.
///
/// The session id does not exist when the tools are composed: Router makes it
/// with the session, and the tools go into that call. A new session therefore
/// gets a random tag, and `session/new` records it after the session exists.
/// A resume reads it back. A session recorded before this store existed gets
/// the first characters of its id, which are stable too.
enum SessionTagStore {
  /// The name of the file in the recording folder of the session.
  static let fileName = "session-tag"

  /// The tag of a resumed session.
  ///
  /// - Parameters:
  ///   - sessionId: The id of the session.
  ///   - transcriptRoot: The recording root.
  /// - Returns: The recorded tag, or the first characters of the id when
  ///   nothing is recorded.
  static func tag(of sessionId: SessionId, in transcriptRoot: URL) -> String {
    let fromId = String(sessionId.rawValue.prefix(SessionToolContext.sessionTagLength))
    let file = file(of: sessionId, in: transcriptRoot)
    // A missing file is expected: the session was recorded before this store existed.
    guard FileManager.default.fileExists(atPath: file.path) else { return fromId }
    do {
      let recorded = try String(contentsOf: file, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return recorded.isEmpty ? fromId : recorded
    } catch {
      // An unreadable file is an I/O fault, not a programmer error. It gives the session another actor, so it is logged.
      ACPAgentTelemetry.logger(.session).warning(
        "The tag of the session could not be read. The tag from its id is used.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId))
      return fromId
    }
  }

  /// Records the tag of a new session.
  ///
  /// - Parameters:
  ///   - tag: The tag.
  ///   - sessionId: The id of the session.
  ///   - transcriptRoot: The recording root.
  /// - Throws: The file system error. The caller logs it: a session with no
  ///   recorded tag still works, and a resume then uses the tag from its id.
  static func record(_ tag: String, for sessionId: SessionId, in transcriptRoot: URL) throws {
    let file = file(of: sessionId, in: transcriptRoot)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try tag.write(to: file, atomically: true, encoding: .utf8)
  }

  /// The file of one session.
  private static func file(of sessionId: SessionId, in transcriptRoot: URL) -> URL {
    transcriptRoot.appendingPathComponent(sessionId.rawValue, isDirectory: true)
      .appendingPathComponent(fileName)
  }
}

/// One tool of the host that the Multitool registry of a session mounts under
/// a noun, with its GraphQL endpoint.
///
/// The model reaches the tool through `searchTools` and `runCode`, as
/// `tools.<noun>.<verb>`, and not as a top-level tool. The endpoint of the tool is
/// still open to the GraphQL tunnel of the session.
public struct SessionOperationMount: Sendable {
  /// The noun the verbs of the tool render under. It must be a legal
  /// TypeScript identifier.
  public let noun: String

  /// The tool: it describes its operations and has GraphQL endpoints.
  public let tool: any GraphQLEndpointTool & OperationDescribing

  /// The end of what the mount holds outside the session, or `nil` when it holds nothing. For
  /// example, the `kanban` mount closes its board view here: a view that is never closed keeps
  /// its board watched. The session that owns the surface awaits it one time, at its close or at
  /// a failed composition (``SessionSurface/shutdown()``).
  public let close: (@Sendable () async -> Void)?

  /// Makes a mount.
  ///
  /// - Parameters:
  ///   - noun: The noun of the verbs.
  ///   - tool: The tool.
  ///   - close: The end of what the mount holds outside the session, or `nil` for none. The
  ///     default is `nil`.
  public init(
    noun: String, tool: any GraphQLEndpointTool & OperationDescribing,
    close: (@Sendable () async -> Void)? = nil
  ) {
    self.noun = noun
    self.tool = tool
    self.close = close
  }
}

/// Makes the tools of one session from its context, and gives the schema-only form of their
/// GraphQL group for the one endpoint `sah` (step 5, card ^4gj3a0j).
///
/// The composition of each session runs ``make`` of each registered factory, and the Multitool
/// registry of the session mounts each returned tool under its noun. The agent composes the start
/// schema of `sah` one time, before a session exists, from the groups of its packages and the
/// ``schemaOnlyGroup`` of each factory. The two parts are one value, so a factory that gives a
/// session group always gives its start group too: a call with no session then gets
/// `SESSION_REQUIRED` for a field of that group, and never "unknown field".
///
/// A factory must not keep the tools, the agent or the session: the tool value holds what it
/// needs, and the release of the session releases it. What the tool holds outside the session
/// ends in the close of its mount (``SessionOperationMount/close``). When one factory of a
/// composition throws, the composition closes each mount that it got before.
public struct SessionToolFactory: Sendable {
  /// The schema-only form of the group that the tools of ``make`` give, or `nil` for tools with
  /// no GraphQL group. It has the same name, schema, field marks and name hints as the live
  /// group, and its endpoint refuses each call (`SchemaOnlyGraphQLEndpoint`): the agent binds the
  /// live group of the session at the call.
  public let schemaOnlyGroup: GraphQLCatalogGroup?

  /// Makes the tools of one session from its context.
  public let make: @Sendable (SessionToolContext) async throws -> [SessionOperationMount]

  /// Makes a factory.
  ///
  /// - Parameters:
  ///   - schemaOnlyGroup: The schema-only form of the group of the tools, or `nil` for tools
  ///     with no GraphQL group. It has no default: the host states it.
  ///   - make: Makes the tools of one session from its context.
  public init(
    schemaOnlyGroup: GraphQLCatalogGroup?,
    make: @escaping @Sendable (SessionToolContext) async throws -> [SessionOperationMount]
  ) {
    self.schemaOnlyGroup = schemaOnlyGroup
    self.make = make
  }
}
