import Foundation
import FoundationModelsACP
import FoundationModelsAgents

/// Where the agent of a session comes from (D71).
enum SessionAgentSource: String, Codable, Sendable {
  /// The `agent` option of `session/new`: an agent of the catalog, or
  /// `default`.
  case option

  /// The root `AGENT.md` of the working directory.
  case workingDirectory

  /// The default agent of the catalog, else the builtin floor: the client
  /// gave no option, and the working directory has no valid `AGENT.md`.
  case defaultAgent
}

/// The agent of one session, as the record of the session keeps it, so a
/// resume composes the same agent.
struct SessionAgentChoice: Codable, Equatable, Sendable {
  /// The id of the agent. The id `default` with no default agent is the
  /// builtin floor.
  let id: String

  /// Where the agent comes from.
  let source: SessionAgentSource
}

/// The resolved agent of one session.
struct ResolvedSessionAgent: Sendable {
  /// The choice that the record of the session keeps.
  let choice: SessionAgentChoice

  /// The definition of the agent, or `nil` for the builtin floor.
  let definition: AgentDefinition?

  /// The role of the `AGENT.md` of the working directory in the
  /// instructions of the session.
  var workingDirectoryAgent: InstructionsAssembler.WorkingDirectoryAgent {
    switch choice.source {
    case .option:
      return .projectInstructions
    case .workingDirectory:
      return .sessionAgent
    case .defaultAgent:
      return .alias
    }
  }
}

/// The resolution of the agent of a session (ACPA-1, D71), in this order:
///
/// 1. The `agent` option of `session/new`, through
///    `AgentCatalog.definition(named:)`. The value `default` is the default
///    agent, else the builtin floor.
/// 2. Else the root `AGENT.md` of the working directory, through
///    `AgentRegistry.loadRootAgent(in:id:)`.
/// 3. Else the default agent of the catalog, else the builtin floor.
///
/// The id of the `AGENT.md` of the working directory:
///
/// - `<name>` when the working directory is the agent folder `<root>/<name>/`
///   or `<root>/agents/<name>/` of a catalog layer (`Agents/<name>/` in the
///   app), and `<name>` is a valid agent id.
/// - `default` when the working directory is the root of a catalog layer:
///   the root settings folder.
/// - Else the id that ``agentID(forFolderNamed:)`` gives for the name of the
///   folder. That id is always valid, also for a name with spaces or other
///   characters that an id does not allow.
enum SessionAgentResolution {
  /// Reads the root `AGENT.md` of a folder as the agent with an id: the
  /// folder, then the id of the agent.
  typealias RootAgentReader =
    @Sendable (_ folder: URL, _ id: String) async throws -> RootAgentLoad

  /// The reader of a session: `AgentRegistry.loadRootAgent(in:id:)`, a
  /// coordinated read of the file that a cancel of the task ends.
  static let coordinatedRootAgentReader: RootAgentReader = { folder, id in
    try await AgentRegistry.loadRootAgent(in: folder, id: id)
  }

  /// The maximum count of characters in an agent id.
  static let maximumIDLength = 64

  /// The id of a folder whose name has no letter and no digit of the id
  /// alphabet.
  static let fallbackFolderAgentID = "folder"

  /// The character that joins the words of an id.
  private static let separator: Character = "-"

  /// The folder of a catalog layer that holds the agent folders of the
  /// `agents/<name>/` form.
  private static let agentsFolderName = "agents"

  /// The diagnostic codes of Agents for an `AGENT.md` that is there but
  /// cannot be read: `FAILED_READ`, the coordinated read failed; and
  /// `NOT_LOCAL`, the file is a placeholder of a sync engine, or it does not
  /// read as text (no permission, or bytes that are not UTF-8).
  private static let unreadableCodes: [AgentDiagnostic.Code] = [.failedRead, .notLocal]

  /// The characters of an id other than the separator.
  private static let idCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789")

  // MARK: - The resolution

  /// Resolves the agent of a new session.
  ///
  /// - Parameters:
  ///   - requested: The value of the `agent` option, or `nil` when the
  ///     client gives none.
  ///   - catalog: The agent catalog of the session.
  ///   - workingDirectory: The working directory of the session.
  ///   - layerRoots: The root of each local layer of the agent catalog.
  ///   - readRootAgent: The reader of the `AGENT.md` of the working
  ///     directory. The default is ``coordinatedRootAgentReader``.
  /// - Returns: The agent of the session.
  /// - Throws: `RequestError.invalidConfigOptionValue(id:)` when no agent
  ///   that a user can start has the id `requested`. The errors of
  ///   ``workingDirectoryAgent(in:id:readRootAgent:)``.
  static func resolve(
    requested: String?, catalog: AgentCatalog, workingDirectory: URL, layerRoots: [URL],
    readRootAgent: @escaping RootAgentReader = coordinatedRootAgentReader
  ) async throws -> ResolvedSessionAgent {
    guard let requested else {
      return try await resolveUnselected(
        catalog: catalog, workingDirectory: workingDirectory, layerRoots: layerRoots,
        readRootAgent: readRootAgent)
    }
    guard let agent = catalogAgent(id: requested, source: .option, in: catalog) else {
      throw RequestError.invalidConfigOptionValue(id: ConfigOptions.agentOptionId)
    }
    return agent
  }

  /// Resolves the agent of a resumed session from its record. When the
  /// recorded agent is gone, the session gets the agent that a new session
  /// with no option gets, and a warning goes to the log.
  ///
  /// A recorded catalog agent that is there but cannot be read is not gone (card ^ex3dcwd). Its
  /// file is a placeholder of a sync engine, or it has no permission, or its coordinated read
  /// failed. The catalog then holds no such agent and one diagnostic of the file
  /// (``unreadableCodes``). The resume gives the coded error
  /// (``RequestError/unreadableSessionAgent(file:in:reason:)``), as for the `AGENT.md` of the
  /// working directory, and the session never runs with another agent that the client did not
  /// choose. A default agent of the catalog that cannot be read gives the same error, and not the
  /// builtin floor.
  ///
  /// - Parameters:
  ///   - choice: The recorded choice.
  ///   - catalog: The agent catalog of the session.
  ///   - workingDirectory: The working directory of the session.
  ///   - layerRoots: The root of each local layer of the agent catalog.
  ///   - readRootAgent: The reader of the `AGENT.md` of the working
  ///     directory. The default is ``coordinatedRootAgentReader``.
  /// - Returns: The agent of the session.
  /// - Throws: The errors of ``workingDirectoryAgent(in:id:readRootAgent:)``.
  ///   ``RequestError/unreadableSessionAgent(file:in:reason:)`` when the file of the recorded
  ///   catalog agent cannot be read.
  static func restore(
    _ choice: SessionAgentChoice, catalog: AgentCatalog, workingDirectory: URL,
    layerRoots: [URL], readRootAgent: @escaping RootAgentReader = coordinatedRootAgentReader
  ) async throws -> ResolvedSessionAgent {
    let restored: ResolvedSessionAgent?
    switch choice.source {
    case .option, .defaultAgent:
      restored = catalogAgent(id: choice.id, source: choice.source, in: catalog)
      try requireReadable(choice, found: restored, in: catalog, workingDirectory: workingDirectory)
    case .workingDirectory:
      restored = try await workingDirectoryAgent(
        in: workingDirectory, id: choice.id, readRootAgent: readRootAgent)
    }
    if let restored {
      return restored
    }
    ACPAgentTelemetry.logger(.sessionResume).warning(
      "The recorded agent of the session is gone. The session gets the agent of a new session.",
      metadata: [ACPAgentTelemetry.LogMetadataKey.agentID: "\(choice.id)"])
    return try await resolveUnselected(
      catalog: catalog, workingDirectory: workingDirectory, layerRoots: layerRoots,
      readRootAgent: readRootAgent)
  }

  /// Refuses a recorded catalog agent whose file is there but cannot be read.
  ///
  /// - Parameters:
  ///   - choice: The recorded choice.
  ///   - found: What the catalog gave for the choice. A definition means a readable agent.
  ///   - catalog: The agent catalog of the session.
  ///   - workingDirectory: The working directory of the session, for the name of the file in
  ///     the error.
  /// - Throws: ``RequestError/unreadableSessionAgent(file:in:reason:)`` when the catalog gave no
  ///   definition and holds a diagnostic of an unreadable file of the agent (``unreadableCodes``).
  private static func requireReadable(
    _ choice: SessionAgentChoice, found: ResolvedSessionAgent?, in catalog: AgentCatalog,
    workingDirectory: URL
  ) throws {
    guard found?.definition == nil,
      let unreadable = catalog.diagnostics.first(where: {
        $0.agent == choice.id && unreadableCodes.contains($0.code)
      })
    else {
      return
    }
    throw RequestError.unreadableSessionAgent(
      file: unreadable.provenance.url, in: workingDirectory, reason: unreadable.message)
  }

  /// The agent of a session when the client gives no `agent` option: the
  /// `AGENT.md` of the working directory, else the default agent, else the
  /// builtin floor.
  ///
  /// - Throws: The errors of ``workingDirectoryAgent(in:id:readRootAgent:)``.
  private static func resolveUnselected(
    catalog: AgentCatalog, workingDirectory: URL, layerRoots: [URL],
    readRootAgent: @escaping RootAgentReader
  ) async throws -> ResolvedSessionAgent {
    let id = workingDirectoryAgentID(of: workingDirectory, layerRoots: layerRoots)
    if let agent = try await workingDirectoryAgent(
      in: workingDirectory, id: id, readRootAgent: readRootAgent)
    {
      return agent
    }
    return ResolvedSessionAgent(
      choice: SessionAgentChoice(id: AgentCatalog.defaultAgentID, source: .defaultAgent),
      definition: catalog.defaultAgent)
  }

  /// The catalog agent with the id `id`, by the one rule of Agents for the
  /// agent of a root session (`AgentCatalog.sessionAgent(named:)`):
  /// `default` gives the default agent, else the builtin floor; another id
  /// gives an agent that is on and that a user can start.
  ///
  /// - Parameters:
  ///   - id: The id of the agent.
  ///   - source: The source of the choice.
  ///   - catalog: The agent catalog.
  /// - Returns: The agent, or `nil` when the rule refuses the id: no agent
  ///   has it, or its agent is off or a user cannot start it.
  private static func catalogAgent(
    id: String, source: SessionAgentSource, in catalog: AgentCatalog
  ) -> ResolvedSessionAgent? {
    let choice = SessionAgentChoice(id: id, source: source)
    do {
      return ResolvedSessionAgent(choice: choice, definition: try catalog.sessionAgent(named: id))
    } catch {
      return nil
    }
  }

  /// The root `AGENT.md` of the working directory as the agent `id`. Each
  /// diagnostic of the read goes to the log as a warning.
  ///
  /// The read is a coordinated read, which can wait for a file presenter or
  /// a sync engine. Thus it runs off the cooperative pool
  /// (``BlockingFileReads/withReadExecutor(_:afterLateResult:)``). A cancel
  /// of the session open ends the wait at once, and it ends the read too
  /// (card ^bzk6xe7).
  ///
  /// A file that is there but cannot be read (``unreadableCodes``) is an
  /// error, and not a folder with no agent: the session would else get the
  /// default agent with no word to the client. The rule holds for a new
  /// session and for a resumed one.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - id: The id of the agent.
  ///   - readRootAgent: The reader of the `AGENT.md`.
  /// - Returns: The agent, or `nil` when the folder has no valid `AGENT.md`.
  /// - Throws: `CancellationError` when the task is cancelled during the
  ///   read. ``RequestError/unreadableSessionAgent(file:in:reason:)``
  ///   when the file cannot be read.
  private static func workingDirectoryAgent(
    in workingDirectory: URL, id: String, readRootAgent: @escaping RootAgentReader
  ) async throws -> ResolvedSessionAgent? {
    let load = try await BlockingFileReads.withReadExecutor {
      try await readRootAgent(workingDirectory, id)
    }
    if let unreadable = load.diagnostics.first(where: { unreadableCodes.contains($0.code) }) {
      throw RequestError.unreadableSessionAgent(
        file: unreadable.provenance.url, in: workingDirectory, reason: unreadable.message)
    }
    for diagnostic in load.diagnostics {
      ACPAgentTelemetry.logger(.session).warning(
        "The AGENT.md of the working directory has a problem: \(diagnostic)")
    }
    return load.definition.map { definition in
      ResolvedSessionAgent(
        choice: SessionAgentChoice(id: id, source: .workingDirectory), definition: definition)
    }
  }

  // MARK: - The id of the working directory

  /// The id of the `AGENT.md` of the working directory: see the rules of
  /// ``SessionAgentResolution``.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory of the session.
  ///   - layerRoots: The root of each local layer of the agent catalog.
  /// - Returns: A valid agent id.
  static func workingDirectoryAgentID(of workingDirectory: URL, layerRoots: [URL]) -> String {
    let folder = workingDirectory.canonicalPath
    let roots = Set(layerRoots.map(\.canonicalPath))
    if roots.contains(folder) {
      return AgentCatalog.defaultAgentID
    }
    let name = workingDirectory.lastPathComponent
    let id = agentID(forFolderNamed: name)
    let parent = workingDirectory.deletingLastPathComponent()
    let isCatalogFolder =
      roots.contains(parent.canonicalPath)
      || (parent.lastPathComponent == agentsFolderName
        && roots.contains(parent.deletingLastPathComponent().canonicalPath))
    // A catalog folder keeps its catalog id; a name that is not a valid id
    // is not a catalog agent, and it gets the mapped id as any other folder.
    return isCatalogFolder && id == name ? name : id
  }

  /// Maps a folder name to a valid agent id: lower case, each character
  /// outside `[a-z0-9]` becomes `-`, a run of `-` becomes one, no `-` at the
  /// start or at the end, and at most ``maximumIDLength`` characters. A
  /// valid id maps to itself.
  ///
  /// - Parameter name: The name of the folder.
  /// - Returns: The id, or ``fallbackFolderAgentID`` when the name has no
  ///   character of the id alphabet.
  static func agentID(forFolderNamed name: String) -> String {
    let words = name.lowercased()
      .split { !idCharacters.contains($0) }
      .map(String.init)
    let id = trimmedSeparators(
      String(words.joined(separator: String(separator)).prefix(maximumIDLength)))
    return id.isEmpty ? fallbackFolderAgentID : id
  }

  /// Removes each separator at the start and at the end of `id`.
  ///
  /// - Parameter id: The id to trim.
  /// - Returns: The id with no separator at its ends.
  private static func trimmedSeparators(_ id: String) -> String {
    String(id.drop { $0 == separator }.reversed().drop { $0 == separator }.reversed())
  }

}

/// The record of the agent of each session: one JSON file in the recording
/// folder of the session. `session/new` writes it after the session exists,
/// and a resume reads it, so the resumed session gets the same agent.
enum SessionAgentStore {
  /// The name of the file in the recording folder of the session.
  static let fileName = "session-agent.json"

  /// The recorded agent of a session.
  ///
  /// - Parameters:
  ///   - sessionId: The id of the session.
  ///   - transcriptRoot: The recording root.
  /// - Returns: The recorded choice, or `nil` when the session has no record
  ///   or the record does not read. A record that does not read goes to the
  ///   log.
  static func choice(of sessionId: SessionId, in transcriptRoot: URL) -> SessionAgentChoice? {
    let file = file(of: sessionId, in: transcriptRoot)
    // A missing file is expected: the session was recorded before this store existed.
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    do {
      return try JSONDecoder().decode(SessionAgentChoice.self, from: Data(contentsOf: file))
    } catch {
      ACPAgentTelemetry.logger(.sessionResume).warning(
        "The agent record of the session does not read. The session gets the agent of a new session.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId))
      return nil
    }
  }

  /// Records the agent of a new session.
  ///
  /// - Parameters:
  ///   - choice: The agent of the session.
  ///   - sessionId: The id of the session.
  ///   - transcriptRoot: The recording root.
  /// - Throws: The encode or file system error. The caller logs it: a
  ///   session with no record still works.
  static func record(
    _ choice: SessionAgentChoice, for sessionId: SessionId, in transcriptRoot: URL
  ) throws {
    let file = file(of: sessionId, in: transcriptRoot)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(choice).write(to: file, options: .atomic)
  }

  /// The file of one session.
  private static func file(of sessionId: SessionId, in transcriptRoot: URL) -> URL {
    transcriptRoot.appendingPathComponent(sessionId.rawValue, isDirectory: true)
      .appendingPathComponent(fileName)
  }
}

extension URL {
  /// The path of the URL with the symbolic links resolved and the path
  /// standardized, so two spellings of one file compare equal.
  public var canonicalPath: String {
    resolvingSymlinksInPath().standardizedFileURL.path
  }
}

extension RequestError {
  /// The `data.code` of ``unreadableSessionAgent(file:in:reason:)``, for a
  /// client that tells the errors apart by code.
  static let unreadableSessionAgentCode = "AGENT_FILE_UNREADABLE"

  /// The `data` member that holds the text of a coded error for the person.
  static let messageMember = "message"

  /// The error of a session whose `AGENT.md` cannot be read (card
  /// ^bzk6xe7): a coded internal error (``codedInternalError(_:message:data:)``)
  /// with ``unreadableSessionAgentCode``. The request is valid; the agent
  /// cannot read the file now, for example because a file presenter or a
  /// sync engine refused the read.
  ///
  /// The message, also in `data.message`, names the file relative to the
  /// working directory, with no full path and no content of the file. The
  /// full path is in `data.path` and the cause of the read in `data.reason`,
  /// for the app.
  ///
  /// - Parameters:
  ///   - file: The `AGENT.md` that cannot be read.
  ///   - workingDirectory: The working directory of the session.
  ///   - reason: Why the read failed.
  /// - Returns: The coded internal error.
  static func unreadableSessionAgent(
    file: URL, in workingDirectory: URL, reason: String
  ) -> RequestError {
    let message = unreadableSessionAgentMessage(
      name: relativePath(of: file, in: workingDirectory))
    return codedInternalError(
      unreadableSessionAgentCode, message: message,
      data: [
        messageMember: .string(message),
        "path": .string(file.path),
        "reason": .string(reason),
      ])
  }

  /// The text for the person of ``unreadableSessionAgent(file:in:reason:)``.
  ///
  /// - Parameter name: The path of the file relative to the project.
  /// - Returns: The text.
  private static func unreadableSessionAgentMessage(name: String) -> String {
    "Can\u{2019}t read \u{201C}\(name)\u{201D} in the project folder. "
      + "Another app or iCloud may be using it. Try again later."
  }

  /// The path of `file` relative to `folder`, or the name of `file` when it
  /// is not inside `folder`. It never gives a full path.
  ///
  /// - Parameters:
  ///   - file: The file.
  ///   - folder: The folder.
  /// - Returns: The relative path.
  private static func relativePath(of file: URL, in folder: URL) -> String {
    let folderPath = folder.canonicalPath + "/"
    let filePath = file.canonicalPath
    guard filePath.hasPrefix(folderPath) else { return file.lastPathComponent }
    return String(filePath.dropFirst(folderPath.count))
  }
}
