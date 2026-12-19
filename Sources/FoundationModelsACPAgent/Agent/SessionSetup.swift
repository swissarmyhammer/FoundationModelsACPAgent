import Foundation
import FoundationModels
import FoundationModelsACP
import FoundationModelsAgents
import FoundationModelsExtras
import FoundationModelsRouter
import FoundationModelsSkills
import Logging

/// Whether a session has a prompt in flight.
/// A session accepts a new prompt in both `idle` and `busy`.
/// Each prompt is mail, and it waits in the mail queue of the session (elicitation-plan task 3).
/// A `closed` session is resumable, not promptable.
enum SessionAvailability: Equatable, Sendable {
  /// No prompt is in flight.
  case idle

  /// At least one prompt is in flight.
  case busy

  /// `session/close` released the session. The transcript stays, so
  /// `session/resume` can bring it back.
  case closed
}

/// One live session in the agent's table.
/// It holds the Router session.
/// It also holds everything the session composed per cwd.
/// That is its config, its assembled instructions and its confinement root set.
/// It also holds its transcript directory.
/// The session lifecycle shuts down the pool of the mounted tool surface at close.
/// One ACP session is one Router session, with the same ULID.
///
/// A root session and a nested sub-agent session are the same type, built by
/// one function (``RoutedACPAgent/registerSession(_:sessionId:parent:build:events:)``).
/// A root session has no parent. A nested session has a parent and
/// **borrows** from it the parts that belong to the mounted surface:
/// ``configuration``, ``instructions``, ``workingDirectory``,
/// ``additionalRoots``, ``clientMCPServers``, ``transcriptRoot``, ``surface``, ``commands``,
/// ``agentOption``, ``userPresence`` and ``isReplayOnly``. It **owns** the parts that belong to the events of its
/// own Router session: ``session``, ``transcriptDirectory``, ``stateLedger``,
/// ``projector`` (with its relay and its join table), ``retainedHistory``,
/// ``announcement`` and ``openPrompts``.
/// Only the session that owns the surface (``ownsSurface``) stops the agent runs.
/// That session also finishes the shell stream and shuts the surface down.
struct ActiveSession: Sendable {
  /// The Router session that answers this ACP session's prompts.
  /// Retaining it keeps the resident profile alive for the lifetime of the session.
  /// It is born as the root session from the slot of its agent (`model:`), else the standard slot.
  /// A model-slot switch suspends it and restores it onto the handle of the selected slot.
  /// The restored session has the same id.
  var session: any RoutedSession

  /// The merged per-cwd configuration this session was composed from.
  /// The project layer resolves per session, from the session cwd,
  /// never from the process cwd.
  let configuration: AgentConfiguration

  /// The assembled instructions text the session was born with. A
  /// running session keeps this text through each
  /// compaction fold; only a new session re-assembles.
  let instructions: String

  /// The agent sections of ``instructions``: the preloaded skill bodies,
  /// the user `AGENTS.md` and the project documents
  /// (``AssembledInstructions/agentSections``). The usage update counts
  /// them as the agent instructions of the context (``ContextBreakdown``,
  /// Testudo D228). A nested session has none: the assembler did not make
  /// its instructions.
  let agentInstructionSections: [String]

  /// The session working directory — the base for relative paths and
  /// the root set's first member.
  let workingDirectory: URL

  /// The session's additional confinement roots, in wire order.
  /// They extend confinement only; they never change
  /// ``workingDirectory``.
  let additionalRoots: [URL]

  /// The MCP servers of the client of the session, in wire order: the
  /// servers of the `session/new` or `session/resume` request. A fork of
  /// the session gets them when its request names none (D205).
  let clientMCPServers: [FoundationModelsACP.MCPServer]

  /// The session's own transcript directory,
  /// `<recording root>/<sessionId>/`. A fork records in the folder of its
  /// source, `<recording root>/<sourceId>/<sessionId>/` (D205).
  let transcriptDirectory: URL

  /// The recording root of the session: the folder that holds the folder
  /// of each root session. A read of the recorded tree and a restore take
  /// it, never the parent of ``transcriptDirectory``: the parent of the
  /// folder of a fork is the folder of its source.
  let transcriptRoot: URL

  /// The mounted tool surface. The session-close task calls
  /// `surface.serverPool.shutdownAll()` after the session sweep, never
  /// before, so the settling runs still have their transports. After the
  /// close of a session that owns it, the entry keeps the surface with no
  /// tool: the table keeps the entry of a closed session, and a tool of the
  /// surface holds the graph of each group (card ^qytf60q).
  var surface: SessionSurface

  /// The session's slash-command registry, assembled
  /// at session creation. The `prompt()` handler dispatches a leading
  /// `/name` through it before anything touches the session.
  let commands: CommandRegistry

  /// The model slot ``session`` was vended from. Only
  /// `standard` and `flash` occur; embedding is not a chat slot.
  var selectedSlot: ModelSlot

  /// The config-option state the client last saw:
  /// what `session/new` or `session/set_config_option` answered, or a
  /// `config_option_update` pushed. The divergence check compares the
  /// truth against this baseline.
  var announcedConfigOptions: [SessionConfigOption]

  /// The agent select of the session (ACPA-1), or `nil` when the session
  /// has no agent catalog. Only `session/new` sets the agent, thus the
  /// select does not change.
  let agentOption: ConfigOptions.AgentOption?

  /// The user presence that the session got when the agent opened it
  /// (``RoutedACPAgent/userPresence``). A model slot switch gives it to
  /// the restored session, so the presence of the session does not
  /// change.
  let userPresence: UserPresence

  /// The state owner of each prompt in flight, in the order of
  /// acceptance. `session/cancel` and `session/close` reach the prompts
  /// through it.
  var openPrompts: [PromptStateOwner] = []

  /// The `state_update` of the session over all its open prompts.
  let stateLedger: SessionStateLedger

  /// The one reader of the events of the session, from its open to its
  /// close (``SessionProjector``). It holds the elicitation relay of the
  /// session: `session/cancel` and `session/close` answer every pending
  /// elicitation with `cancel` through it.
  let projector: SessionProjector

  /// The session's descendants — its forks.
  /// `session/close` closes each one.
  /// So no orphan keeps a run or a submission in the model queue after the parent goes.
  /// The runs of the `agents` tool are not here.
  /// `SessionSurface.stopAgentRuns()` stops them.
  var descendants: [any RoutedSession] = []

  /// The session that this session is nested in, or `nil` for a root
  /// session. A nested session is a sub-agent session: its id is the
  /// Router ULID, and the link never changes (``SessionTree``).
  let parentSessionId: SessionId?

  /// The sessions nested directly in this session, in the order that they
  /// started. The close of this session retires each of them.
  var children: [SessionId] = []

  /// The gate of the updates of this session. A root session sends from
  /// its start. A nested session sends nothing until its announcement
  /// opens the gate (``SessionAnnouncementGate``).
  let announcement: SessionAnnouncementGate

  /// The send of the name of this session. The echo of each prompt waits until the name went out
  /// (``SessionNameAnnouncement``).
  let nameAnnouncement = SessionNameAnnouncement()

  /// The methods that the client can use on this session. A root session
  /// permits all of them. A nested session permits what it advertises
  /// (``SessionCapabilitySet``).
  let capabilities: SessionCapabilitySet

  /// Whether this session owns its mounted surface: only a session with no
  /// parent does.
  /// The close of a nested session never stops the agent runs of the surface.
  /// It never finishes the shell stream and never shuts the surface down.
  /// The parent still uses the surface.
  var ownsSurface: Bool {
    parentSessionId == nil
  }

  /// Whether the session is replay-only: `session/resume` found its
  /// working directory or one of its additional roots missing.
  /// The agent never makes a session directory.
  /// So the session mounts no tool surface, writes nothing for the session, and refuses each prompt.
  let isReplayOnly: Bool

  /// What the cold resume of this session restored of its recorded nested sessions: the runs in
  /// tree order, not started, and the children that did not restore. It is `nil` for a session
  /// that no cold resume restored, and for a nested session. The child sync task announces the
  /// failed children. The re-drive task starts the runs.
  var nestedRestore: RestoreReport?

  /// The slot that a client selected while a prompt was open, or `nil`.
  /// The end of the last open prompt switches the session to it
  /// (``RoutedACPAgent/applyPendingModelSlot(of:)``).
  var pendingSlot: ModelSlot?

  /// The model and the window that the last notice of a too small window of this session was
  /// for (``ContextFit/noticeKey``), or `nil` when the window of the model of now holds the
  /// agent. A session tells the person one time for each model that is too small: not again while
  /// the model stays, and again after a move to another model that is too small
  /// (``RoutedACPAgent/contextFitNoticeToShow(of:)``).
  var contextFitNoticeKey: String?

  /// The model slot switch that runs now, or `nil`. A prompt, a close and a
  /// second switch wait for it (``RoutedACPAgent/awaitSlotSwitch(of:)``).
  var slotSwitch: Task<Void, any Error>?

  /// The context of the builtin commands of the session, or `nil` for a
  /// nested session. A model slot switch gives it the new Router session.
  var builtinContext: BuiltinCommandContext?

  /// Whether the teardown of the session marked it as closed. The mark comes early in the
  /// teardown, and a root session leaves the table at its end (card ^1xa46ze), so an entry of
  /// the table that is closed is one whose teardown still runs.
  var isClosed = false

  /// Whether a teardown of this session started (``RoutedACPAgent/tearDownSession(_:entry:isShutdown:)``).
  /// The teardown sets it before its first suspension, and a nested session cannot link to a
  /// parent that has it (``RoutedACPAgent/linkNested(_:under:)``): the teardown reads the children
  /// of the session one time and retires only them, so a child that links later would stay open.
  var isClosing = false

  /// The retained history of the session: each
  /// `session/update` that the agent sent for the session, merged, with
  /// its id. The `session/new` or `session/resume` response seeds it. A
  /// compaction changes only the model context, never this history.
  /// `session/resume` replays it, and ``SessionHistoryFile`` keeps it on
  /// disk for a new process. The `user_message` recorder of the connection
  /// shares it (``RetainedHistory``).
  let retainedHistory: RetainedHistory

  /// A copy of the retained history as it is now.
  var history: SessionMergeEngine {
    retainedHistory.snapshot
  }

  /// The `_mail_delivery_paused` update of the pause in force, or `nil` when the mail delivery
  /// of the session is not paused (tasks ^tq96bjy and ^c4hafqw). The record of a pause sets it
  /// (``record(_:)``), for a root session and for a nested session. The first mail that the
  /// session takes after the pause clears it (``RoutedACPAgent/liftMailDeliveryPause(of:)``): for
  /// a nested session, that mail is a message of its caller. The next model prompt of a root
  /// session mails Router the message that lifts the pause, so that prompt clears it too
  /// (``RoutedACPAgent/scheduleModelPrompt(overridePrompt:params:entry:connection:owner:)``).
  /// A hot resume sends the pause in force of the root after the replay, and the pause in force
  /// of each live child after the own `state_update` of the child (``MailDeliveryPauseReport``).
  var mailDeliveryPause: SessionUpdate?

  /// Merges one update into the retained history, and keeps the pause of a
  /// `_mail_delivery_paused` update as the pause in force (``mailDeliveryPause``).
  ///
  /// - Parameter update: The update that the agent sends.
  mutating func record(_ update: SessionUpdate) {
    retainedHistory.apply(update)
    guard update.isMailDeliveryPause else {
      return
    }
    mailDeliveryPause = update
  }

  /// Whether the session has a prompt in flight. Derived, so the
  /// stored prompt list stays the one source of the busy state.
  var availability: SessionAvailability {
    if isClosed {
      return .closed
    }
    return openPrompts.isEmpty ? .idle : .busy
  }

  /// Inserts the prompt of `request` as the user message of the session.
  /// The connection gives the `user_message` echo to the retained history after the success response to the current request.
  /// Then it sends the echo.
  /// Thus the history gets the message after the handler returns.
  /// The prompt defers its work after this call.
  /// So the history holds the message before the first update of the prompt.
  ///
  /// Call it in the handler of the `session/prompt` request.
  /// Call it after each check that can refuse the prompt.
  /// Call it before the prompt defers its work, so the echo goes out first.
  ///
  /// The connection runs the deferred work of one request in order. The first step waits until the
  /// name of the session went out (``nameAnnouncement``), so the echo of the first prompt never
  /// comes before the name of a new session (task ^6ragbvy).
  ///
  /// - Parameters:
  ///   - request: The prompt request.
  ///   - messageId: The id of the user message: the description of the
  ///     `MailID` of the prompt, or `nil` for a new id.
  ///   - connection: The connection that sends the echo.
  /// - Returns: The id of the user message, for the prompt response.
  func insertUserMessage(
    _ request: PromptRequest, messageId: MessageId? = nil, through connection: AgentSideConnection
  ) -> MessageId {
    let name = nameAnnouncement
    connection.afterRespondingInCurrentInstrumentationContext {
      await name.waitUntilSent()
    }
    let history = retainedHistory
    return connection.insertUserMessage(request, messageId: messageId) { update in
      history.apply(update)
    }
  }
}

/// The per-session composition helpers of `session/new`:
/// cwd validation and the config → instructions → tools pipeline that
/// feeds `profile.standard.makeSession(...)`.
enum SessionSetup {
  /// The prefix every absolute path starts with.
  private static let absolutePathPrefix = "/"

  /// The request field one wire path came from.
  /// A refusal names the field, so a person reads which part of the
  /// request failed rather than guessing.
  enum PathField: String {
    /// The session working directory: the `cwd` of `session/new` and
    /// `session/resume`, and the project filter of `session/list`.
    case cwd

    /// One entry of the ordered `additionalDirectories` list.
    case additionalDirectories
  }

  /// Whether `path` is absolute.
  ///
  /// The ACP schema types a path as a plain string.
  /// It states the absolute rule in prose only, so no decoder enforces it.
  /// This agent owns the file system, so this agent is the only judge.
  /// This is the one place the rule is written down.
  ///
  /// - Parameter path: The candidate path string.
  /// - Returns: `true` when `path` begins with `/`.
  static func isAbsolute(_ path: String) -> Bool {
    path.hasPrefix(absolutePathPrefix)
  }

  /// Validates that `path` is absolute and returns it as a directory
  /// URL.
  /// `cwd` MUST be absolute.
  /// It keys the config layer, the AGENTS.md walk, and the transcript directory.
  /// A relative path would key them off the process cwd instead.
  ///
  /// - Parameters:
  ///   - path: The path string of the request.
  ///   - field: The request field `path` came from, named in the
  ///     refusal so the client learns which one to fix.
  /// - Returns: The working directory URL.
  /// - Throws: ``RequestError/relativePath(field:)``
  ///   when `path` is relative.
  static func validatedWorkingDirectory(
    path: String, field: PathField
  ) throws(RequestError) -> URL {
    guard isAbsolute(path) else {
      throw .relativePath(field: field)
    }
    return URL(fileURLWithPath: path, isDirectory: true)
  }

  /// Why a request directory cannot hold a session. The raw value is the
  /// `reason` that the refusal reports in `data`.
  enum DirectoryDefect: String {
    /// The file system holds nothing at the path.
    case doesNotExist = "does not exist"

    /// The file system holds a file, not a directory, at the path.
    case notADirectory = "is not a directory"
  }

  /// One request directory that fails the existence check, with the
  /// request field it came from and the reason.
  struct DirectoryFailure {
    /// The request directory that fails the check.
    let directory: URL

    /// The request field the directory came from.
    let field: PathField

    /// Why the directory cannot hold a session.
    let defect: DirectoryDefect
  }

  /// The defect of `directory`, or `nil` when it is an existing
  /// directory. ``PathKind`` does the probe, so a symbolic link to a
  /// directory is a directory.
  ///
  /// - Parameter directory: The request directory.
  /// - Returns: The defect, or `nil`.
  static func defect(of directory: URL) -> DirectoryDefect? {
    switch PathKind.of(directory) {
    case .missing:
      return .doesNotExist
    case .notADirectory:
      return .notADirectory
    case .directory:
      return nil
    }
  }

  /// The first directory of a session that fails the existence check, in request order.
  /// The order is the cwd first, then each additional root in wire order.
  /// This walk is the one statement of which directories a session needs.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - additionalRoots: The additional confinement roots, in wire order.
  /// - Returns: The first failure, or `nil` when each directory exists.
  static func firstDirectoryFailure(
    workingDirectory: URL, additionalRoots: [URL]
  ) -> DirectoryFailure? {
    let requested =
      [(workingDirectory, PathField.cwd)]
      + additionalRoots.map { ($0, PathField.additionalDirectories) }
    return requested.lazy.compactMap { directory, field in
      defect(of: directory).map {
        DirectoryFailure(directory: directory, field: field, defect: $0)
      }
    }.first
  }

  /// Validates that the working directory and each additional root of a
  /// session are existing directories.
  ///
  /// The agent never makes a session directory.
  /// Each tool mount reads or writes the directory it is given.
  /// So a composition that runs over a missing directory can make it.
  /// It can also watch and index a folder that is not there.
  /// So `session/new` refuses a missing directory before it composes anything.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - additionalRoots: The additional confinement roots, in wire order.
  /// - Throws: ``RequestError/missingDirectory(_:field:defect:)`` for the
  ///   first directory that fails the check.
  static func requireExistingDirectories(
    workingDirectory: URL, additionalRoots: [URL]
  ) throws(RequestError) {
    guard
      let failure = firstDirectoryFailure(
        workingDirectory: workingDirectory, additionalRoots: additionalRoots)
    else {
      return
    }
    throw .missingDirectory(failure.directory, field: failure.field, defect: failure.defect)
  }

  /// Whether the working directory and each additional root of a session
  /// are existing directories. `session/resume` reads it: a resumed
  /// session with a missing directory is replay-only, not refused.
  ///
  /// - Parameters:
  ///   - workingDirectory: The session working directory.
  ///   - additionalRoots: The additional confinement roots.
  /// - Returns: `true` when no directory fails the check.
  static func allDirectoriesExist(workingDirectory: URL, additionalRoots: [URL]) -> Bool {
    firstDirectoryFailure(workingDirectory: workingDirectory, additionalRoots: additionalRoots)
      == nil
  }

  /// Converts the wire `additionalDirectories` path strings to
  /// confinement root URLs, in wire order. Each entry
  /// goes through the same ``validatedWorkingDirectory(path:field:)``
  /// check the `cwd` goes through, under its own field name.
  ///
  /// A relative entry refuses the whole request.
  /// The wire decode carries every entry as sent.
  /// So a skip here would drop a confinement root that the client asked for, and it would never say so.
  /// The session would then run with a boundary that neither side agreed on.
  ///
  /// - Parameter paths: The requested directory paths, in wire order.
  /// - Returns: The confinement root URLs, in the same order.
  /// - Throws: ``RequestError/relativePath(field:)``
  ///   for the first relative entry.
  static func additionalRoots(fromPaths paths: [String]) throws(RequestError) -> [URL] {
    try paths.map { path throws(RequestError) in
      try validatedWorkingDirectory(path: path, field: .additionalDirectories)
    }
  }

  /// The user layer's root in `stack`.
  /// For a custom home, it is the synced root.
  /// For the XDG home of the CLI, it is `$XDG_CONFIG_HOME/<name>/`.
  /// The `home` transcript location resolves against it.
  ///
  /// - Parameter stack: The session's dotfolder stack.
  /// - Returns: The user layer root.
  static func userLayerRoot(of stack: DotfolderStack) -> URL {
    guard let userLayer = stack.layers.first(where: { $0.source == .user }) else {
      preconditionFailure("DotfolderStack always builds a user layer")
    }
    return userLayer.root
  }
}

extension RequestError {
  /// The `reason` a relative-path refusal reports in `data`.
  private static let mustBeAbsoluteReason = "must be absolute"

  /// The relative-path refusal: JSON-RPC invalid
  /// params naming the field that failed and why. This is the `data`
  /// shape `FoundationModelsACP` pins in
  /// `RequestErrorTests.theWireFormRoundTrips`.
  ///
  /// - Parameter field: The request field the relative path came from.
  /// - Returns: The typed invalid-params error.
  static func relativePath(field: SessionSetup.PathField) -> RequestError {
    pathRefusal(field: field, reason: mustBeAbsoluteReason)
  }

  /// The missing-directory refusal: JSON-RPC invalid params naming the
  /// field, the path and the reason. The agent never makes a session
  /// directory, so a request directory must exist.
  ///
  /// - Parameters:
  ///   - directory: The refused request directory.
  ///   - field: The request field the directory came from.
  ///   - defect: Why the directory cannot hold a session.
  /// - Returns: The typed invalid-params error.
  static func missingDirectory(
    _ directory: URL, field: SessionSetup.PathField, defect: SessionSetup.DirectoryDefect
  ) -> RequestError {
    pathRefusal(field: field, reason: defect.rawValue, path: directory)
  }

  /// The one builder of a request-path refusal: JSON-RPC invalid params
  /// with `data` that names the field, the reason and, when given, the
  /// refused path.
  ///
  /// - Parameters:
  ///   - field: The request field that failed.
  ///   - reason: Why the request path is refused.
  ///   - path: The refused path, or `nil` when the refusal does not name
  ///     it.
  /// - Returns: The typed invalid-params error.
  private static func pathRefusal(
    field: SessionSetup.PathField, reason: String, path: URL? = nil
  ) -> RequestError {
    var data: [String: FoundationModelsACP.JSONValue] = [
      "field": .string(field.rawValue),
      "reason": .string(reason),
    ]
    data["path"] = path.map { .string($0.path) }
    return RequestError(
      code: .invalidParams, message: RequestError.invalidParams.message,
      data: .object(data))
  }
}

extension AbsolutePath {
  /// The wire path for `rawValue`, or `nil` when `rawValue` is not
  /// absolute.
  ///
  /// The wire type carries whatever string it was given.
  /// So this is the one door for every projection that must DROP a path it cannot put on the wire.
  /// Such a path is a damaged stored record, or a tool report that the agent only relays.
  /// A path that arrives in a request is refused instead,
  /// through ``SessionSetup/validatedWorkingDirectory(path:field:)``.
  ///
  /// - Parameter rawValue: The candidate path string.
  /// - Returns: The path, or `nil` when it is relative.
  init?(absolute rawValue: String) {
    guard SessionSetup.isAbsolute(rawValue) else {
      return nil
    }
    self.init(rawValue: rawValue)
  }
}

/// The per-cwd configuration resolution that one session request starts from.
/// It covers the session cwd.
/// It holds the loader whose stack the instructions assembly reads.
/// It also holds the merged configuration, the user layer root, and the resolved recording root.
///
/// `session/new` resolves and composes in one motion.
/// `session/resume` resolves first.
/// Then it runs the cwd pre-check against ``transcriptRoot``.
/// It composes only after the check passes.
struct LoadedSessionContext {
  /// The loader whose dotfolder stack the instructions assembly reads.
  let loader: ConfigurationLoader

  /// The merged and decoded configuration.
  let loaded: LoadedConfiguration

  /// The user layer root the stack resolved.
  let userLayerRoot: URL

  /// The resolved recording root: `<cwd>/.<name>/transcripts/` by
  /// default.
  let transcriptRoot: URL

  /// Resolves the context of one working directory from the settings in
  /// memory of `settingsStore` (``SettingsStore/merged(for:)``).
  ///
  /// The session requests of the agent call it.
  /// The walk of the project store of the home (``RegisteredRecordingRoots``) calls it too.
  /// Thus each of them finds the same recording root for a working directory.
  ///
  /// - Parameters:
  ///   - workingDirectory: The working directory to resolve.
  ///   - settingsStore: The store that gives the loader and the merged
  ///     configuration. Its dotfolder name names the project layer.
  /// - Returns: The resolved context.
  /// - Throws: Whatever ``SettingsStore/merged(for:)`` throws.
  static func load(workingDirectory: URL, from settingsStore: SettingsStore) async throws
    -> LoadedSessionContext
  {
    let loader = settingsStore.makeConfigurationLoader(workingDirectory: workingDirectory)
    let loaded = try await settingsStore.merged(for: workingDirectory)
    let userLayerRoot = SessionSetup.userLayerRoot(of: loader.stack)
    return LoadedSessionContext(
      loader: loader,
      loaded: loaded,
      userLayerRoot: userLayerRoot,
      transcriptRoot: TranscriptRoot.recordingRoot(
        workingDirectory: workingDirectory, name: settingsStore.settingsFolders.name))
  }
}

/// What one `session/new` composed before the session was made.
/// It holds the merged config, the assembled instructions, the mounted tool surface, and the resolved recording root.
struct SessionComposition {
  /// The merged per-cwd configuration.
  let configuration: AgentConfiguration

  /// The assembled instructions text.
  let instructions: String

  /// The agent sections of ``instructions``
  /// (``AssembledInstructions/agentSections``). The usage update counts
  /// them as the agent instructions of the context (Testudo D228).
  let agentInstructionSections: [String]

  /// The mounted tool surface.
  let surface: SessionSurface

  /// The later slash-command sources, in precedence order:
  /// the catalog's linked conformers, then the registered providers, then
  /// the skills source. The registry is assembled in `newSession`, once the
  /// live session the builtins capture exists.
  let commandProviders: [any SlashCommandProviding]

  /// The user layer root the stack resolved, for the builtin commands and
  /// the `home` transcript location.
  let userLayerRoot: URL

  /// The recording root `makeSession(recordingRoot:)` receives; Router
  /// records the session to `<transcriptRoot>/<sessionId>/`.
  let transcriptRoot: URL

  /// The tag that the session tool factories got. `session/new` records it
  /// with the session (``SessionTagStore``). Empty for a replay-only
  /// composition, which runs no factory.
  let sessionTag: String

  /// The agent of the session (ACPA-1), or `nil` when the session has no
  /// agent catalog, as a replay-only composition.
  let agent: ComposedSessionAgent?

  /// Whether the composition is the one of a replay-only resume: no
  /// instructions, no tool surface, and no command source. The mount
  /// then writes no project file and no directory list, and announces no
  /// command.
  let isReplayOnly: Bool

  /// The slot that the session starts on: the slot of its agent
  /// (``ComposedSessionAgent/slot``), else ``ConfigOptions/defaultSlot``.
  var startSlot: ModelSlot {
    agent?.slot ?? ConfigOptions.defaultSlot
  }
}

/// The agent of one composed session: the choice that the record of the
/// session keeps, and the agent select that the session announces.
struct ComposedSessionAgent {
  /// The choice that ``SessionAgentStore`` records.
  let choice: SessionAgentChoice

  /// The agent select of the session.
  let option: ConfigOptions.AgentOption

  /// The slot that the `model:` key of the agent names: the start slot of
  /// the session and the start value of the `model` option (ACPA-1b).
  let slot: ModelSlot

  /// The name of the agent, or `nil` for none. Router makes the default
  /// name of a new session from it (D199 (b)). It is the `name` key of the
  /// `AGENT.md` of the agent. The default agent with no `name` key has the
  /// name that the host gave (``RoutedACPAgent/agentName``).
  let name: String?
}

/// What one mount of a session announces in the `session/new` or `session/resume` response (ACP schema-v2.0.0-alpha.7).
/// It holds the session id, the first command list, and the first config-option list.
/// A later `available_commands_update` or `config_option_update` replaces a list.
struct SessionActivation {
  /// The ACP session id: the root Router session's ULID.
  let sessionId: SessionId

  /// The merged command set of the session registry, as the wire list.
  let availableCommands: [AvailableCommand]

  /// The config-option list.
  let configOptions: [SessionConfigOption]
}

/// Where one mounted session works, and whether a user can answer it.
/// These are the `session/new` or `session/resume` inputs of the mount that the composition does not hold.
struct SessionPlacement {
  /// The validated session working directory.
  let workingDirectory: URL

  /// The session's additional confinement roots, in wire order.
  let additionalRoots: [URL]

  /// The user presence of the session (``RoutedACPAgent/userPresence(of:)``
  /// of the connection of the request).
  let userPresence: UserPresence

  /// The MCP servers of the client of the session, in wire order. A fork
  /// of the session gets them when its request names none.
  let clientMCPServers: [FoundationModelsACP.MCPServer]
}

extension RoutedACPAgent {
  /// Creates one root Router session for `params.cwd`.
  ///
  /// The ACP `sessionId` IS the root Router session's ULID, serialized.
  /// There is no mapping table, because a mapping table can drift.
  /// A resume would then restore the wrong conversation.
  /// Router writes the `index.md` of the session folder when it makes the session.
  /// The cwd is registered in the project store of the home now.
  /// Router gives the session its default name when it registers it. A
  /// `session_info_update` sends that name after the response.
  /// A session with zero prompts is not listed (``RoutedACPAgent/listSessions(_:)``).
  ///
  /// The request runs in one server span.
  /// It writes one "enter" record when it starts.
  /// The reason is that the tool and MCP server composition can take a long time (``RequestTracing``).
  /// The span carries the id of the new session.
  ///
  /// - Parameter params: The request: the absolute `cwd`, the ordered
  ///   `additionalDirectories`, and the client's session-scoped
  ///   `mcpServers`.
  /// - Returns: The response carrying the new sessionId, the
  ///   `availableCommands` list and the `configOptions` list.
  /// - Throws: The order rule's invalid-request error.
  ///   `RequestError.invalidConfigOptionValue` for an `agent` option
  ///   (`_meta.sah.configOptions.agent`) that names no agent that a user
  ///   can start.
  ///   `RequestError.invalidParams` for a relative cwd.
  ///   The same error for a cwd or an additional directory that is not an existing directory.
  ///   `RequestError.unreadableSessionAgent(file:in:reason:)` (`AGENT_FILE_UNREADABLE`) when the
  ///   `AGENT.md` of the cwd cannot be read.
  ///   `CancellationError` (the wire `requestCancelled`) at once when the request is cancelled
  ///   while a file read of the open waits (card ^bzk6xe7).
  ///   Whatever the composition pipeline throws.
  public func newSession(_ params: NewSessionRequest) async throws -> NewSessionResponse {
    try await newSession(params, from: .direct)
  }

  /// Creates one root Router session for one connection: the work of
  /// ``newSession(_:)``. The updates of the new session go out on
  /// `caller`.
  ///
  /// - Parameters:
  ///   - params: The `session/new` request.
  ///   - caller: The connection of the request.
  /// - Returns: The response carrying the new sessionId, the
  ///   `availableCommands` list and the `configOptions` list.
  /// - Throws: The errors that ``newSession(_:)`` names.
  func newSession(_ params: NewSessionRequest, from caller: ConnectionId) async throws
    -> NewSessionResponse
  {
    try await RequestTracing.withEnteredRequestSpan(
      ACPAgentTelemetry.SpanName.sessionNew, method: ACPMethod.sessionNew, sessionId: nil,
      meta: params.meta, logger: ACPAgentTelemetry.logger(.session)
    ) { span in
      let response = try await createSession(params, from: caller)
      span.attributes[ACPAgentTelemetry.AttributeKey.sessionId] = response.sessionId.rawValue
      await recordUse(of: response.sessionId)
      return response
    }
  }

  /// Creates the root Router session of one `session/new`: the work of
  /// ``newSession(_:from:)`` in its span.
  ///
  /// - Parameters:
  ///   - params: The `session/new` request.
  ///   - caller: The connection of the request.
  /// - Returns: The response carrying the new sessionId, the
  ///   `availableCommands` list and the `configOptions` list.
  /// - Throws: The errors that ``newSession(_:)`` names.
  private func createSession(
    _ params: NewSessionRequest, from caller: ConnectionId
  ) async throws -> NewSessionResponse {
    try requireInitialized(before: ACPMethod.sessionNew, from: caller)
    try requireRunning(for: ACPMethod.sessionNew)
    let workingDirectory = try SessionSetup.validatedWorkingDirectory(
      path: params.cwd.rawValue, field: .cwd)
    let additionalRoots = try SessionSetup.additionalRoots(
      fromPaths: (params.additionalDirectories ?? []).map(\.rawValue))
    // The agent never makes a session directory: the check runs before
    // the composition, which would make a missing one.
    try SessionSetup.requireExistingDirectories(
      workingDirectory: workingDirectory, additionalRoots: additionalRoots)

    let requestedAgent = try ConfigOptions.requestedAgent(in: params.meta)

    let userPresence = userPresence(of: caller)
    let composition = try await composeSession(
      from: loadSessionContext(workingDirectory: workingDirectory),
      workingDirectory: workingDirectory,
      additionalRoots: additionalRoots,
      clientMCPServers: params.mcpServers ?? [],
      userPresence: userPresence,
      requestedAgent: requestedAgent)
    let session = makeRootSession(
      composition: composition, workingDirectory: workingDirectory, userPresence: userPresence)
    let sessionId = SessionId(rawValue: session.id.description)

    // The connection of the request owns the new session and is its starter (D120 c).
    // This happens before the mount sends anything for the session.
    connections.recordStart(of: sessionId, by: caller)

    // Router gave the session its default name when it registered it. The
    // first prompt does not change the name. Only a rename changes it.
    let activation = try await activateSession(
      session,
      composition: composition,
      placement: SessionPlacement(
        workingDirectory: workingDirectory, additionalRoots: additionalRoots,
        userPresence: userPresence, clientMCPServers: params.mcpServers ?? []),
      history: TerminalOutputFiles.engine())

    let response = NewSessionResponse(
      sessionId: activation.sessionId,
      availableCommands: activation.availableCommands,
      configOptions: activation.configOptions)
    sessions[activation.sessionId]?.retainedHistory.seed(from: response)
    announceName(of: session, sessionId: activation.sessionId)
    announceContextFit(of: activation.sessionId)
    return response
  }

  /// Makes one new root Router session over a composition, and records its
  /// snapshot key, its tag and its agent. `session/new` and the launcher of
  /// the session directory (``launchRootSession(for:)``) make each new root
  /// session through it, so the two cannot differ.
  ///
  /// The session comes from the slot of its agent (`model:`), else from the
  /// standard slot of the profile, never from the router. `grammar` stays
  /// absent: a plain session, not a guided one. `agentSpawn` stays nil: an
  /// agent run starts from the standalone `agents` tool of the surface. The
  /// budget starts automatic compaction: the fractions come from the
  /// `compaction:` section, and the limit comes from the resolved context of
  /// the model, never from configuration. The repetition detector takes the
  /// `repetition:` section. The settle period is the one that the surface
  /// gave the agent runs. The hooks see the key of the working directory:
  /// each session of that folder shares the key, so they share one snapshot
  /// timeline.
  ///
  /// - Parameters:
  ///   - composition: What the composition pipeline built for the session.
  ///   - workingDirectory: The validated working directory of the session.
  ///   - userPresence: The user presence of the session.
  ///   - start: The start request of the session directory, whose facts the
  ///     session starts with, or `nil` (the default) for `session/new`.
  /// - Returns: The new session. The directory registered it when the model
  ///   vended it.
  func makeRootSession(
    composition: SessionComposition, workingDirectory: URL, userPresence: UserPresence,
    start: SessionStartRequest? = nil
  ) -> any RoutedSession {
    let hookLineage = HookLineage(workingDirectory: workingDirectory, origin: .new)
    let handle = ConfigOptions.handle(for: composition.startSlot, of: residentProfile)
    let session = handle.makeBudgetedSession(
      instructions: composition.instructions,
      workingDirectory: workingDirectory,
      recordingRoot: composition.transcriptRoot,
      tools: composition.surface.tools,
      compaction: composition.configuration.compaction,
      repetition: composition.configuration.repetition,
      inlineSettleGrace: composition.surface.inlineSettleGrace,
      userPresence: userPresence,
      mailOnlyAnswerLimit: mailOnlyAnswerLimit,
      hookLineage: hookLineage,
      agentID: composition.agent?.choice.id,
      agentName: composition.agent?.name,
      reasoningEffort: startEffort(of: composition, on: handle),
      start: start,
      transcriptReader: transcriptReader,
      personNoticeSink: personNoticeSink)
    let sessionId = SessionId(rawValue: session.id.description)
    SnapshotSessionKeys.shared.record(hookLineage.sessionKey, for: sessionId)
    recordSessionTag(of: composition, for: sessionId)
    recordSessionAgent(of: composition, for: sessionId)
    return session
  }

  /// The start level of the reasoning effort of a new root session (D218):
  /// the `profiles.<name>.effort` setting of the folder of the session for
  /// the resident profile. A value that is not a level of the model of the
  /// session gives a configuration warning in the log, and the session
  /// takes the default level of the model. `session/new` does not fail.
  ///
  /// - Parameters:
  ///   - composition: The composition of the session, with the merged
  ///     configuration of its folder.
  ///   - handle: The model handle that the session is made on.
  /// - Returns: The level, or `nil` for the default level of the model.
  private func startEffort(of composition: SessionComposition, on handle: RoutedLLM) -> String? {
    let profileName = residentProfile.definitionName
    let start = ConfigOptions.startEffort(
      setting: composition.configuration.profiles.effort(of: profileName),
      levels: handle.reasoningEffortLevels, profileName: profileName)
    start.warning?.log()
    return start.level
  }

  /// Sends the name of a new root session in one `session_info_update`
  /// after the response of the current `session/new` or `session/fork`
  /// request, so the client shows the name at once (D199 (b)). A fork has
  /// the name of its source with `-fork` (D205). Router gives the name when it
  /// registers the session: the default name from the agent of the session
  /// (`SessionName.default`). After this, only a rename changes the name.
  ///
  /// The update goes through `post(_:in:)` directly, never through the
  /// history sink. The record of the session holds the name, and the sync
  /// of a `session/resume` reads it there
  /// (``SessionMergeEngine/sessionInfoSyncUpdate(recordedTitle:)``). A name
  /// in the retained history would hide a later rename from that sync.
  ///
  /// A session with no name sends nothing. A session whose connection has
  /// no outbound path sends nothing. The deferred work keeps the connection
  /// weakly, as the agent keeps the connection (task `^173qn8n`).
  ///
  /// The echo of a prompt waits until the name went out, or until its deferred work will never run
  /// (``ActiveSession/nameAnnouncement``). The deferred work of this request and of a prompt run
  /// in tasks of their own, so with no wait the echo of the first prompt can come first.
  ///
  /// - Parameters:
  ///   - session: The new root Router session.
  ///   - sessionId: The session the update belongs to.
  func announceName(of session: any RoutedSession, sessionId: SessionId) {
    guard let name = session.facts.title, !name.isEmpty,
      let connection = connections.path(forSession: sessionId)?.connection
    else {
      return
    }
    let update = SessionUpdate.sessionInfoUpdate(SessionInfoUpdate(title: .value(name)))
    let announcement = sessions[sessionId]?.nameAnnouncement
    announcement?.begin()
    connection.afterRespondingInCurrentInstrumentationContext(
      { [weak connection] in
        await connection?.post(update, in: sessionId)
        announcement?.finish()
      },
      onDiscard: { announcement?.finish() })
  }

  /// Mounts one made or restored root Router session into the agent: it records the placement of
  /// the session (``recordPlacement(of:placement:)``), and then it mounts the session
  /// (``mountSession(_:composition:placement:history:)``). A replay-only session has no cwd on
  /// disk, so it records no placement.
  ///
  /// - Parameters:
  ///   - session: The root Router session to mount.
  ///   - composition: What the composition pipeline built for it.
  ///   - placement: Where the session works, and its user presence.
  ///   - history: The retained history of the session: empty for a new
  ///     session, the kept history for a resumed one.
  /// - Returns: The session id, and the command list and the
  ///   config-option list that the response announces.
  /// - Throws: Whatever ``recordPlacement(of:placement:)`` or the mount throws. The session and
  ///   the surface of the composition are closed first: a failed mount leaves the agent no owner
  ///   of them.
  func activateSession(
    _ session: any RoutedSession,
    composition: SessionComposition,
    placement: SessionPlacement,
    history: SessionMergeEngine
  ) async throws -> SessionActivation {
    do {
      if !composition.isReplayOnly {
        try await recordPlacement(of: session, placement: placement)
      }
      return try await mountSession(
        session, composition: composition, placement: placement, history: history)
    } catch {
      // The agent is no owner of a session that it did not mount, for example one that the
      // shutdown refused (``RequestError/agentShutDown(operation:)``): the Router session and the
      // surface of the composition end here, or their watches and servers would stay.
      await session.close()
      composition.surface.shellOutput?.finish()
      await composition.surface.shutdown()
      throw error
    }
  }

  /// Mounts one root Router session into the agent, with no record of its placement.
  /// The launcher of a fork mounts the fork before the session directory registers it. The build
  /// of the fork records its additional directories, and a `session/fork` registers its project
  /// later (D205).
  /// The mount makes the command registry with its bound builtin context.
  /// It makes the table entry with its retained history (the one build of a session,
  /// ``registerSession(_:sessionId:parent:build:events:)``).
  /// It publishes the command set.
  /// It starts the terminal projection.
  /// It sends the status report of the MCP servers.
  ///
  /// The caller sets the owner of the session before the mount
  /// (``ConnectionTable/recordStart(of:by:)`` or ``ConnectionTable/take(_:by:holding:)``).
  /// So each update of the mount goes to the owner.
  ///
  /// - Parameters:
  ///   - session: The root Router session to mount.
  ///   - composition: What the composition pipeline built for it.
  ///   - placement: Where the session works, and its user presence.
  ///   - history: The retained history of the session: empty for a new
  ///     session, the kept history for a resumed one.
  /// - Returns: The session id, and the command list and the
  ///   config-option list that the response announces.
  /// - Throws: Whatever the registration of the session throws
  ///   (``registerSession(_:sessionId:parent:build:events:)``).
  func mountSession(
    _ session: any RoutedSession,
    composition: SessionComposition,
    placement: SessionPlacement,
    history: SessionMergeEngine
  ) async throws -> SessionActivation {
    let workingDirectory = placement.workingDirectory
    let sessionId = SessionId(rawValue: session.id.description)

    // Assemble the command registry now the session exists.
    // The six builtins capture a context bound to the live session.
    // Through it, they also capture the registry that carries them, so `/help` can list every registered command.
    // The registry merge enforces the reserved-name rule.
    let commandContext = BuiltinCommandContext(
      workingDirectory: workingDirectory,
      configuration: composition.configuration,
      instructions: composition.instructions,
      modelName: residentProfile.standard.chosen.stringValue,
      profileName: residentProfile.definitionName,
      dotfolderName: name,
      userLayerRoot: composition.userLayerRoot)
    // A replay-only session refuses each prompt, so it announces no
    // command, the builtins included.
    let commands = CommandRegistry(
      builtins: composition.isReplayOnly ? [] : BuiltinCommands.make(context: commandContext),
      providers: composition.commandProviders,
      workingDirectory: workingDirectory)
    await commands.load()

    // The first announcement of the config-option list is one select over the profile's chat slots,
    // then the reasoning effort select when the model of the session has levels (D218),
    // then the agent select when the session has an agent catalog.
    // The model select starts on the slot the session was just made on: the slot of its agent.
    // The effort select starts on the level of the Router session.
    // The announced state is recorded, so the divergence check compares against what the client actually saw.
    let configOptions = ConfigOptions.options(
      profile: residentProfile, selectedSlot: composition.startSlot,
      effort: ConfigOptions.EffortOption(session: session),
      agent: composition.agent?.option)

    // The one reader of the events of the session starts before anything can mail the session.
    // So it keeps each event (elicitation-plan task 1).
    // The build is the one that a nested session takes too.
    try await registerSession(
      session,
      sessionId: sessionId,
      parent: nil,
      build: SessionBuild(
        composition: composition, placement: placement, commands: commands,
        builtinContext: commandContext,
        selectedSlot: composition.startSlot, announcedConfigOptions: configOptions,
        history: history))

    // The announcer of the agent runs of the surface sends through this agent from now on. So
    // each run is announced on this root session.
    if let agents = composition.surface.agents {
      agents.announcer.bind(
        makeSubagentOutlet(root: sessionId, runner: agents.runner, holds: agents.announcer.holds))
      // The runner starts each sub-agent of this root with this tool, by any route
      // (`AgentRunner.startSubagent`, ``launchSubagent(for:)``). The runner of a surface
      // stops with the surface, so the mount ends with it.
      await agents.runner.mountAgentsTool(agents.tool, onSession: session.id)
    }

    // The response announces the first command list, and each registry
    // change after it publishes the new list.
    publishAvailableCommands(from: commands, sessionId: sessionId)

    startTerminalProjection(over: composition.surface, sessionId: sessionId)

    reportMCPServerStatus(of: composition.surface, sessionId: sessionId)

    return SessionActivation(
      sessionId: sessionId,
      availableCommands: CommandRegistry.availableCommands(for: await commands.commands),
      configOptions: configOptions)
  }

  /// Records where one mounted session works, for the listings.
  /// The cwd goes into the project store of the home.
  /// That store is Router `ProjectStore`, with one file for each project in ``AgentHome/projectsDirectory``.
  /// So a cross-project browser finds the project.
  /// The additional directories go to Router (`setAdditionalDirectories(to:for:)`).
  /// Router writes them to the `index.md` of the session.
  /// A resume gives the complete new list.
  /// The reason is that the list of the client is authoritative on each reconnect.
  ///
  /// - Parameters:
  ///   - session: The root Router session.
  ///   - placement: Where the session works.
  /// - Throws: The error of the project file save.
  ///   `SessionDirectoryError.unknownSession` when the session directory of the router does not hold the session.
  func recordPlacement(of session: any RoutedSession, placement: SessionPlacement)
    async throws
  {
    try registerProject(of: placement)
    try await sessionDirectory.setAdditionalDirectories(
      to: placement.additionalRoots, for: session.id)
  }

  /// Records the cwd of one mounted session in the project store of the home
  /// (``AgentHome/projectsDirectory``), so a cross-project browser finds the project.
  ///
  /// - Parameter placement: Where the session works.
  /// - Throws: The error of the project file save.
  func registerProject(of placement: SessionPlacement) throws {
    try ProjectStore(directory: home.projectsDirectory).register(
      workingDirectory: placement.workingDirectory)
  }

  /// Starts the session's terminal projection.
  /// It is the one consumer loop over the host-owned shell output stream.
  /// It posts each terminal update through the connection of the session.
  /// It also keeps each update in the retained history (``historySink(for:)``).
  /// The join table of the surface (``SessionSurface/runCallJoins``) gives
  /// the wire id of each `Terminal` announce.
  /// A session with no shell mount starts nothing.
  /// The loop ends when ``markSessionClosed(_:)`` finishes the stream.
  ///
  /// - Parameters:
  ///   - surface: The session's mounted surface.
  ///   - sessionId: The session the updates belong to.
  private func startTerminalProjection(over surface: SessionSurface, sessionId: SessionId) {
    guard let shellOutput = surface.shellOutput else {
      return
    }
    TerminalStream.start(
      over: shellOutput, runCallJoins: surface.runCallJoins,
      background: sessions[sessionId]?.stateLedger.backgroundReport,
      send: historySink(for: sessionId))
  }

  /// Sends the status report of the MCP servers of a session.
  /// It sends the report after the response of the current `session/new` or `session/resume` request.
  /// It sends one `_mcp_server_status` update for each outcome now, in mount order
  /// (``MCPServerStatusReport``): a server that connects in the background has the status
  /// `connecting`. Then it sends one update for each later change of an outcome, until no server
  /// connects any more or the session closes. A session does not wait for its servers, so this
  /// report is how the client learns what the first prompt waits for.
  /// The client knows the session id only from the response, so no update goes out before it.
  /// A resume sends a full new report, and the client replaces its list.
  ///
  /// The updates go through `post(_:in:)` directly, never through the history sink.
  /// The status is live, so the retained history and a replay never hold it.
  /// A session with no MCP server sends nothing.
  /// A session whose connection has no outbound path sends nothing.
  /// The deferred work keeps the connection weakly, as the agent keeps the connection
  /// (task `^173qn8n`). It ends the loop in a task of its own, so the response of the request
  /// and the other work of the connection do not wait for the connects.
  ///
  /// - Parameters:
  ///   - surface: The surface of the session.
  ///   - sessionId: The session the updates belong to.
  private func reportMCPServerStatus(of surface: SessionSurface, sessionId: SessionId) {
    guard let connect = surface.mcpConnect, !connect.outcomes.isEmpty,
      let connection = connections.path(forSession: sessionId)?.connection
    else {
      return
    }
    let outcomes = connect.updates()
    connection.afterRespondingInCurrentInstrumentationContext { [weak connection] in
      Task {
        for await outcome in outcomes {
          await connection?.post(MCPServerStatusReport.update(for: outcome), in: sessionId)
        }
      }
    }
  }

  /// Makes the configuration loader of one working directory: the one
  /// place where this agent makes a `ConfigurationLoader`.
  ///
  /// Each request path that reads the configuration of a `cwd` calls it.
  /// So each read gets the same ``settingsFolders``.
  /// A new path that calls it cannot miss the home of the host.
  /// The loader comes from ``settingsStore``, so the store and the loader read the same folders.
  ///
  /// - Parameter workingDirectory: The working directory whose project
  ///   layer the loader reads.
  /// - Returns: The loader.
  nonisolated func makeConfigurationLoader(workingDirectory: URL) -> ConfigurationLoader {
    settingsStore.makeConfigurationLoader(workingDirectory: workingDirectory)
  }

  /// Resolves the per-cwd configuration one session request starts from:
  /// the config layer, the user layer root, and
  /// the recording root.
  ///
  /// The configuration comes from the settings in memory
  /// (``SettingsStore/merged(for:)``), and not from a fresh load of the files.
  /// The store reads a level file the first time that a request needs it.
  /// It reads the file again when it changes from outside.
  ///
  /// - Parameter workingDirectory: The validated session working
  ///   directory.
  /// - Returns: The resolved context.
  /// - Throws: Whatever ``SettingsStore/merged(for:)`` throws.
  func loadSessionContext(workingDirectory: URL) async throws -> LoadedSessionContext {
    try await LoadedSessionContext.load(workingDirectory: workingDirectory, from: settingsStore)
  }

  /// Makes the catalog context of one session composition.
  /// The context holds the session root set and MCP servers.
  /// It holds the per-cwd configuration.
  /// It also holds what the agent shares with each session.
  /// That includes the snapshot store.
  /// It also includes the one `settings` endpoint of the agent (``settingsEndpoint``).
  /// So the `settings` tool of each session runs on that same instance.
  /// It also holds the tool mode (``toolMode``) and the sandbox probe of the agent.
  /// So each session composes its tools in the mode of the host.
  ///
  /// - Parameters:
  ///   - context: The resolved per-cwd configuration.
  ///   - workingDirectory: The validated session working directory.
  ///   - additionalRoots: The session's additional confinement roots, in
  ///     wire order.
  ///   - clientMCPServers: The client's session-scoped MCP servers, in wire
  ///     order.
  ///   - userPresence: The user presence of the session
  ///     (``userPresence(of:)`` of the connection that opens it).
  ///   - sessionOperationTools: The tools of the session factories, which
  ///     the registry mounts by noun. Empty by default.
  /// - Returns: The catalog context.
  func catalogContext(
    from context: LoadedSessionContext,
    workingDirectory: URL,
    additionalRoots: [URL],
    clientMCPServers: [FoundationModelsACP.MCPServer],
    userPresence: UserPresence,
    sessionOperationTools: [SessionOperationMount] = []
  ) -> CatalogContext {
    var catalog = CatalogContext(
      workingDirectory: workingDirectory,
      additionalRoots: additionalRoots,
      configuration: context.loaded.configuration,
      profile: residentProfile,
      clientMCPServers: clientMCPServers,
      settingsFolders: settingsFolders,
      mode: toolMode,
      sandboxProbe: sandboxProbe,
      environment: environment,
      inlineSettleGrace: inlineSettleGrace,
      userPresence: userPresence,
      snapshotStore: hooks.snapshotStore,
      settingsEndpoint: settingsEndpoint,
      agentRunHost: makeAgentRunHost(recordingRoot: context.transcriptRoot),
      sessionOperationTools: sessionOperationTools,
      sessionDirectory: sessionDirectory,
      transcriptExporter: AgentTranscriptExporter(agent: self),
      transcriptMessageSource: AgentTranscriptMessageSource(agent: self),
      reasoningEffortHost: AgentReasoningEffortHost(agent: self),
      transcriptSearcher: AgentTranscriptSearcher(agent: self),
      sessionSharer: sessionSharer(),
      externalSessionHost: sessionImporter,
      folderWatcher: hostFolderWatcher,
      modelsEndpoint: modelsEndpoint,
      mcpServerRegistry: mcpServerRegistry,
      marketplaceStores: marketplaceStores,
      agentConflictVersions: agentConflictVersions,
      personNoticeSink: personNoticeSink)
    catalog.mcpHTTPConfiguration = mcpHTTPConfiguration
    catalog.schedulesGraph = processSchedules?.graph
    return catalog
  }

  /// Composes one session over an already-resolved configuration.
  /// It assembles the instructions.
  /// Then it connects the MCP servers and builds the tool roster through the catalog.
  ///
  /// The catalog context gets ``environment``, the environment of the host.
  /// So each session tool that reads an environment value reads the value the host gave (task ^b2kb6j1).
  /// It also gets ``settingsFolders``.
  /// Its ``home`` gives the marketplace cache folder and the machine state folder of the session.
  /// `session/new` and `session/resume` compose through this function.
  /// A model-slot switch composes nothing.
  /// The restored session gets the tools of this composition.
  /// The assembler gets the tool mode (``toolMode``) and the OpenTestudo
  /// download URL (``openTestudoDownloadURL``) and the name
  /// (``agentName``) of the agent, so a new session and a resumed session
  /// get the same OpenTestudo section and the same name section.
  ///
  /// - Parameters:
  ///   - context: The resolved per-cwd configuration.
  ///   - workingDirectory: The validated session working directory.
  ///   - additionalRoots: The session's additional confinement roots,
  ///     in wire order.
  ///   - clientMCPServers: The client's session-scoped MCP servers, in
  ///     wire order.
  ///   - userPresence: The user presence of the session
  ///     (``userPresence(of:)`` of the connection that opens it).
  ///   - requestedAgent: The value of the `agent` option of `session/new`,
  ///     or `nil` for none.
  ///   - resumedSessionId: The id of the resumed session, or `nil` for a
  ///     new session. A resumed session gets its recorded tag and agent.
  /// - Returns: The composed inputs of `makeSession`.
  /// - Throws: Whatever the agent resolution, the instructions assembly or
  ///   the tool composition throws. Before the error goes to the caller, the
  ///   composition stops the parts that it started (``StartedSessionParts``):
  ///   the mounts of the session tool factories, the marketplace layers, the
  ///   agent registry and the skills registry. After the surface owns them, it
  ///   shuts down the surface.
  func composeSession(
    from context: LoadedSessionContext,
    workingDirectory: URL,
    additionalRoots: [URL],
    clientMCPServers: [FoundationModelsACP.MCPServer],
    userPresence: UserPresence,
    requestedAgent: String? = nil,
    resuming resumedSessionId: SessionId? = nil
  ) async throws -> SessionComposition {
    knownRecordingRoots.add(context.transcriptRoot)
    let sessionTag =
      resumedSessionId.map { SessionTagStore.tag(of: $0, in: context.transcriptRoot) }
      ?? SessionToolContext.makeSessionTag()
    let factoryContext = SessionToolContext(
      workingDirectory: workingDirectory, agentName: name.rawValue, sessionTag: sessionTag,
      tools: context.loaded.configuration.tools)
    let factoryMounts = try await makeFactoryMounts(context: factoryContext)
    let catalogContext = catalogContext(
      from: context, workingDirectory: workingDirectory, additionalRoots: additionalRoots,
      clientMCPServers: clientMCPServers, userPresence: userPresence,
      sessionOperationTools: factoryMounts)

    // The session agent comes first: the skills registry fixes its
    // template values when it is made, and the values follow the `tools:`
    // and `disallowedTools:` keys of the agent. The agent registry reads
    // the marketplace layers, thus the store starts before it. The surface
    // then reuses the loaded agent registry, so the `agents` tool and the
    // session agent read one catalog.
    let marketplaces = await ToolCatalog.startSkillsMarketplaces(context: catalogContext.groups)

    // Until the surface owns them, an error stops the parts that this
    // function started: the mounts of the factories, the marketplace layers,
    // the agent registry and the skills registry. The error then goes to the
    // caller unchanged.
    var started = StartedSessionParts(
      marketplaces: marketplaces, mountCloses: factoryMounts.compactMap(\.close))
    let agentRegistry: AgentRegistry
    let catalog: AgentCatalog
    let resolvedAgent: ResolvedSessionAgent
    let skills: SkillsSource
    let rules: SessionRules
    let fullSurface: SessionSurface
    do {
      agentRegistry = try await AgentsComposition.loadedAgentRegistry(
        context: catalogContext.groups, marketplaces: marketplaces)
      started.agentRegistry = agentRegistry
      catalog = agentRegistry.catalog()
      resolvedAgent = try await resolveSessionAgent(
        in: catalog, requested: requestedAgent, resuming: resumedSessionId,
        workingDirectory: workingDirectory, transcriptRoot: context.transcriptRoot)

      // One watched registry serves the preload assembly here.
      // It also serves the slash-command source below.
      // It also serves the `skills` tool and the agent runs.
      // These are a standalone tool, not a Multitool capability.
      // With the dotfolder watch service of the session it rebuilds on a
      // skill file change, and its `commandUpdates` gives each rebuild to
      // the slash-command source.
      skills = ToolCatalog.makeSkillsSource(
        context: catalogContext.groups, marketplaces: marketplaces,
        sessionAgent: resolvedAgent.definition)
      started.add(skills)
      // The rules of the session come before the surface: the registry
      // checks each call inside a snippet with the gate (card ^bvb4ck3).
      rules = try await makeSessionRules(
        workingDirectory: workingDirectory, sessionTag: sessionTag,
        agent: resolvedAgent.definition)
      var surfaceContext = catalogContext
      surfaceContext.ruleGate = rules.gate
      surfaceContext.rulesTool = rules.tool
      fullSurface = try await ToolCatalog.sessionSurface(
        context: surfaceContext, skills: skills, agentRegistry: agentRegistry
      ).appending(hostTools: hostTools)
    } catch {
      await started.stop()
      throw error
    }

    // The session agent is the base prompt of the root session: its body
    // and its `skills:` preload, rendered with the tool groups of the
    // session. Without one, the assembler uses the builtin. Its `tools:`
    // and `disallowedTools:` keys then filter the surface (ACPA-1b).
    let instructions: AssembledInstructions
    let agent: SessionAgentPrompt
    let surface: SessionSurface
    do {
      agent = try await composeSessionAgent(
        resolvedAgent, catalog: catalog, runner: fullSurface.agents?.runner,
        templateContext: ToolCatalog.skillsTemplateContext(
          catalogContext.configuration.tools, mode: catalogContext.toolMode,
          userPresence: catalogContext.userPresence, sessionAgent: resolvedAgent.definition))
      // The `rules` operations of the session are no model tool (step 5,
      // card ^4gj3a0j): the registry mounts their group `rules`
      // (``CatalogContext/rulesTool``), and the tunnel reaches that group.
      surface = try await fullSurface.applying(agent: agent.definition)
      instructions = try await InstructionsAssembler(
        stack: context.loader.stack, workingDirectory: workingDirectory, toolMode: toolMode,
        openTestudoDownloadURL: openTestudoDownloadURL, agentName: agentName
      ).assemble(
        skills: skills.registry, agent: agent.text,
        workingDirectoryAgent: agent.workingDirectoryAgent)
    } catch {
      await fullSurface.shutdown()
      throw error
    }

    return SessionComposition(
      configuration: context.loaded.configuration,
      instructions: instructions.text,
      agentInstructionSections: instructions.agentSections,
      surface: surface,
      commandProviders: makeCommandProviders(surface: surface, skills: skills.registry),
      userLayerRoot: context.userLayerRoot,
      transcriptRoot: context.transcriptRoot,
      sessionTag: sessionTag,
      agent: agent.agent,
      isReplayOnly: false)
  }

  /// Runs each registered session tool factory (``sessionToolFactories``) one time, in order.
  /// When a factory throws, the mounts of the factories before it close (each
  /// ``SessionOperationMount/close``), and the error goes to the caller unchanged.
  ///
  /// - Parameter context: What the factories know of the session.
  /// - Returns: The mounts of all factories, in order.
  /// - Throws: The error of the first factory that throws.
  private func makeFactoryMounts(context: SessionToolContext) async throws
    -> [SessionOperationMount]
  {
    var mounts: [SessionOperationMount] = []
    do {
      for factory in sessionToolFactories {
        mounts.append(contentsOf: try await factory.make(context))
      }
    } catch {
      await StartedSessionParts(mountCloses: mounts.compactMap(\.close)).stop()
      throw error
    }
    return mounts
  }

  /// Records the tag of a new session with its recording, so a resume gets
  /// the same tag. A failure is logged and does not fail the session.
  ///
  /// - Parameters:
  ///   - composition: The composition of the new session.
  ///   - sessionId: The id of the new session.
  private func recordSessionTag(of composition: SessionComposition, for sessionId: SessionId) {
    do {
      try SessionTagStore.record(
        composition.sessionTag, for: sessionId, in: composition.transcriptRoot)
    } catch {
      ACPAgentTelemetry.logger(.session).warning(
        "The tag of the new session was not recorded. A resume uses the tag from its id.",
        metadata: ACPAgentTelemetry.sessionMetadata(sessionId))
    }
  }

  /// Assembles the registry's later sources in precedence order.
  /// First come the catalog's linked `SlashCommandProviding` conformers.
  /// Then come the registered providers.
  /// The skills source comes last, so skills win a non-builtin collision.
  ///
  /// - Parameters:
  ///   - surface: The mounted tool surface whose conformers join.
  ///   - skills: The session's skills registry.
  /// - Returns: The providers, in precedence order.
  private func makeCommandProviders(
    surface: SessionSurface, skills: SkillsRegistry
  ) -> [any SlashCommandProviding] {
    surface.tools.compactMap { $0 as? any SlashCommandProviding } + commandProviders
      + [SkillCommandSource(registry: skills)]
  }

  /// Publishes each change of the session's command set.
  /// The `session/new` or `session/resume` response announces the first list (ACP schema-v2.0.0-alpha.7).
  /// The registry starts to publish after that response.
  /// A publication sends an `available_commands_update` only in one case.
  /// That case is a list that differs from the list that the client has (``publishCommandList(_:of:)``).
  /// So no update repeats the list of the response.
  /// Each update goes to the connection of the session as it is when the update goes out.
  ///
  /// The closures keep the agent and the registry weakly.
  /// No closure keeps a connection, as the agent keeps the connection (task
  /// `^173qn8n`):
  ///
  /// - The registry keeps the sink for the life of the session entry.
  ///   A strong reference to the agent would keep the agent and its models for as long as the publisher lives.
  /// - Upstream, the connection releases the deferred work after it ran.
  ///   The skills watcher that `session/new` starts lives on.
  ///   So a strong reference to the registry would still keep the registry and its builtins.
  ///   It would also keep the session they read and the models of the profile.
  ///   It would keep them for as long as the publisher lives.
  ///
  /// The session entry keeps the registry for as long as it publishes.
  /// A session whose connection has no outbound path (the
  /// ``ConnectionId/direct`` caller) has no response to follow.
  /// So it starts no publisher.
  ///
  /// - Parameters:
  ///   - commands: The session's loaded registry.
  ///   - sessionId: The session the updates belong to.
  func publishAvailableCommands(from commands: CommandRegistry, sessionId: SessionId) {
    guard let connection = connections.path(forSession: sessionId)?.connection else { return }
    connection.afterRespondingToCurrentRequest { [weak self, weak commands] in
      await commands?.beginPublishing { [weak self] commandSet in
        await self?.publishCommandList(
          CommandRegistry.availableCommands(for: commandSet), of: sessionId)
      }
    }
  }

  /// Sends one `available_commands_update` with `list` when `list` differs from the list that the client has.
  /// It sends the update through the connection of the session.
  /// It also keeps the update in the retained history.
  /// The history holds that list.
  /// The response seeded it, and each update after the response changed it.
  ///
  /// - Parameters:
  ///   - list: The new command list.
  ///   - sessionId: The session the list belongs to.
  private func publishCommandList(_ list: [AvailableCommand], of sessionId: SessionId) async {
    guard let entry = sessions[sessionId], entry.history.availableCommands != list else {
      return
    }
    let update = SessionUpdate.availableCommandsUpdate(
      AvailableCommandsUpdate(availableCommands: list))
    recordInHistory(update, of: sessionId)
    await connections.path(forSession: sessionId)?.connection.post(update, in: sessionId)
  }
}

extension RoutedLLM {
  /// Vends one session with the derived auto-compaction budget
  /// (``budgetedConfiguration(instructions:workingDirectory:recordingRoot:tools:compaction:repetition:inlineSettleGrace:userPresence:mailOnlyAnswerLimit:hookLineage:agentID:agentName:reasoningEffort:transcriptReader:personNoticeSink:)``).
  /// `session/new` vends through this one door.
  ///
  /// - Parameters:
  ///   - instructions: The session's assembled instructions text.
  ///   - workingDirectory: The session working directory.
  ///   - recordingRoot: The per-session recording root.
  ///   - tools: The tools the model can call.
  ///   - compaction: The `compaction:` section the budget derives from.
  ///   - repetition: The `repetition:` section the repetition detector of
  ///     the session takes.
  ///   - inlineSettleGrace: The settle period of the session, in seconds.
  ///   - userPresence: Whether a user can answer the questions of the
  ///     session. The default is Router's default.
  ///   - mailOnlyAnswerLimit: The most answers in a row that run mail
  ///     alone starts. The default is Router's default.
  ///   - hookLineage: The hook lineage that the host gives the session, or
  ///     `nil` (the default) to let Router give it.
  ///   - agentID: The resolved id of the agent of the session, or `nil`
  ///     (the default) for none.
  ///   - agentName: The name of the agent of the session, or `nil` (the
  ///     default) for none.
  ///   - reasoningEffort: The reasoning effort level of the session, or
  ///     `nil` (the default) for the default level of the model.
  ///   - start: The start request of the session directory, or `nil` (the
  ///     default) for none. The session starts with its facts: the tags,
  ///     the title, `startedBy`, the origin and `requestedByClient`. The
  ///     launcher contract of Router asks for them before the session
  ///     registers, so its one `started` event holds them.
  ///   - transcriptReader: The reader that a tool of the session uses to
  ///     read the transcript of a session.
  ///   - personNoticeSink: The receiver of the person notices of the session
  ///     (``SessionPersonNoticeSink``). A session with no person states
  ///     `DroppingPersonNoticeSink()`.
  /// - Returns: A new session over this model, with automatic compaction on.
  func makeBudgetedSession(
    instructions: String,
    workingDirectory: URL,
    recordingRoot: URL,
    tools: [any FoundationModels.Tool],
    compaction: CompactionConfiguration,
    repetition: RepetitionConfiguration,
    inlineSettleGrace: TimeInterval,
    userPresence: UserPresence = .interactive,
    mailOnlyAnswerLimit: Int = SessionConfiguration.defaultMailOnlyAnswerLimit,
    hookLineage: HookLineage? = nil,
    agentID: String? = nil,
    agentName: String? = nil,
    reasoningEffort: String? = nil,
    start: SessionStartRequest? = nil,
    transcriptReader: (any SessionTranscriptReader)?,
    personNoticeSink: any PersonNoticeSink
  ) -> any RoutedSession {
    var configuration = budgetedConfiguration(
      instructions: instructions, workingDirectory: workingDirectory,
      recordingRoot: recordingRoot, tools: tools, compaction: compaction,
      repetition: repetition, inlineSettleGrace: inlineSettleGrace,
      userPresence: userPresence, mailOnlyAnswerLimit: mailOnlyAnswerLimit,
      hookLineage: hookLineage, agentID: agentID, agentName: agentName,
      reasoningEffort: reasoningEffort, transcriptReader: transcriptReader,
      personNoticeSink: personNoticeSink)
    if let start {
      configuration.tags = start.tags
      // The Router configuration keeps the title and the client as optional texts: a default
      // name lets the directory name the session, and no client is no text.
      configuration.title =
        switch start.title {
        case .defaultName: nil
        case .titled(let title): title
        }
      configuration.parent = start.parent
      configuration.origin = start.origin
      configuration.requestedByClient =
        switch start.requestedByClient {
        case .noClient: nil
        case .client(let id): id
        }
    }
    return makeSession(configuration: configuration)
  }

  /// The configuration of one session with the derived auto-compaction budget.
  /// The context size comes from the model, never from configuration.
  /// `compaction` carries the fractions and the tool-output cap.
  /// This model carries the resolved working context that the fractions measure against.
  /// A new session (``makeBudgetedSession(instructions:workingDirectory:recordingRoot:tools:compaction:repetition:inlineSettleGrace:userPresence:mailOnlyAnswerLimit:hookLineage:agentID:agentName:reasoningEffort:start:transcriptReader:personNoticeSink:)``)
  /// and an imported session (``RoutedACPAgent/importTarget(for:)``) take it, so the two
  /// cannot differ.
  ///
  /// - Parameters:
  ///   - instructions: The session's assembled instructions text.
  ///   - workingDirectory: The session working directory.
  ///   - recordingRoot: The per-session recording root.
  ///   - tools: The tools the model can call.
  ///   - compaction: The `compaction:` section the budget derives from.
  ///   - repetition: The `repetition:` section the repetition detector of
  ///     the session takes (task ^k51h6bb).
  ///   - inlineSettleGrace: The settle period of the session, in seconds.
  ///     It is the ``SessionSurface/inlineSettleGrace`` of the mounted surface.
  ///     So it is the same period that each agent run of the surface gets.
  ///   - userPresence: Whether a user can answer the questions of the
  ///     session (``RoutedACPAgent/userPresence``). `session/new` gives it;
  ///     the default is Router's default.
  ///   - mailOnlyAnswerLimit: The most answers in a row that run mail
  ///     alone starts (``RoutedACPAgent/mailOnlyAnswerLimit``). The default
  ///     is Router's default.
  ///   - hookLineage: The hook lineage that the host gives the session.
  ///     Or `nil` (the default) to let Router give it.
  ///     Then the key is the id of the session.
  ///     `session/new` gives the lineage of its working directory
  ///     (``HookLineage/init(workingDirectory:origin:)``).
  ///     So each session of one folder shares one snapshot timeline.
  ///   - agentID: The resolved id of the agent of the session (D71), or
  ///     `nil` (the default) for none. `session/new` gives the catalog id of
  ///     its agent: `default` for the root agent.
  ///   - agentName: The name of the agent of the session, or `nil` (the
  ///     default) for none (``ComposedSessionAgent/name``). Router makes the
  ///     default name of the session from it, else from `agentID` (D199 (b)).
  ///   - reasoningEffort: The reasoning effort level that the session asks
  ///     for at its start (D218), or `nil` (the default) for the default
  ///     level of the model. `session/new` gives the
  ///     `profiles.<name>.effort` setting. Router fits it to the levels of
  ///     the model.
  ///   - transcriptReader: The reader that a tool of the session uses to read the
  ///     transcript of a session (``RoutedACPAgent/transcriptReader``).
  ///     Every session that the agent makes gets it.
  ///     It is `nil` only in a test that checks the missing source.
  ///   - personNoticeSink: The receiver of the person notices of the session
  ///     (``SessionPersonNoticeSink``). A session with no person states
  ///     `DroppingPersonNoticeSink()`.
  /// - Returns: The configuration of a session over this model, with
  ///   automatic compaction on. The compaction keeps each skill that the
  ///   model loads with `use skill` (``SkillOutputProtection``). While an
  ///   operation is pending, the session does not run a no-op tool call
  ///   (``NoOpToolCall``).
  func budgetedConfiguration(
    instructions: String,
    workingDirectory: URL,
    recordingRoot: URL,
    tools: [any FoundationModels.Tool],
    compaction: CompactionConfiguration,
    repetition: RepetitionConfiguration,
    inlineSettleGrace: TimeInterval,
    userPresence: UserPresence = .interactive,
    mailOnlyAnswerLimit: Int = SessionConfiguration.defaultMailOnlyAnswerLimit,
    hookLineage: HookLineage? = nil,
    agentID: String? = nil,
    agentName: String? = nil,
    reasoningEffort: String? = nil,
    transcriptReader: (any SessionTranscriptReader)?,
    personNoticeSink: any PersonNoticeSink
  ) -> SessionConfiguration {
    // The resolved context decides two things that a reader cannot see otherwise.
    // They are the fold point of the compaction, and the token ceiling
    // of each generation call.
    // Router derives the ceiling from the same number.
    // A prompt that ends `_truncated` is read against this record.
    // The level is `notice`, not `info`.
    // A reader of a long run looks for this record after the run.
    // A backend often keeps only `notice` and more.
    ACPAgentTelemetry.logger(.session).notice(
      "The session has its token budget.",
      metadata: [
        ACPAgentTelemetry.LogMetadataKey.contextTokens: "\(contextTokens)",
        ACPAgentTelemetry.LogMetadataKey.compactionTriggerFraction: "\(compaction.trigger)",
        ACPAgentTelemetry.LogMetadataKey.compactionTargetFraction: "\(compaction.target)",
      ])
    let budget = TokenBudget(
      limit: contextTokens,
      trigger: compaction.trigger,
      target: compaction.target,
      hardCeiling: compaction.hardCeiling,
      toolOutputLimit: compaction.toolOutputLimit)
    return SessionConfiguration(
      instructions: instructions,
      workingDirectory: workingDirectory,
      recordingRoot: recordingRoot,
      tools: tools,
      compaction: CompactionSettings(
        budget: budget, prompt: .default,
        toolOutputProtection: HostRules.toolOutputProtection(among: tools)),
      repetitionDetection: repetition.detection,
      mailOnlyAnswerLimit: mailOnlyAnswerLimit,
      inlineSettleGrace: inlineSettleGrace,
      correctiveRetryCap: CatalogContext.correctiveRetryCap,
      personNoticeSink: personNoticeSink,
      isNoOpToolCall: HostRules.isNoOpToolCall,
      userPresence: userPresence,
      hookSessionKey: hookLineage?.sessionKey,
      hookOrigin: hookLineage?.origin,
      agentID: agentID,
      agentName: agentName,
      reasoningEffort: reasoningEffort,
      transcriptReader: transcriptReader)
  }

  /// Restores one recorded session with the host rules that
  /// ``makeBudgetedSession(instructions:workingDirectory:recordingRoot:tools:compaction:repetition:inlineSettleGrace:userPresence:mailOnlyAnswerLimit:hookLineage:agentID:agentName:reasoningEffort:start:transcriptReader:personNoticeSink:)``
  /// gives a new session. `session/resume` restores through this one door,
  /// so a restored session and a new session cannot differ.
  ///
  /// - Parameters:
  ///   - id: The id of the recorded root session.
  ///   - recordingRoot: The recording root that holds the session.
  ///   - instructions: The freshly assembled instructions, or `nil` to keep
  ///     the recorded instructions.
  ///   - tools: The tools the model can call.
  ///   - userPresence: The user presence of the client that resumes the session now (``RoutedACPAgent/userPresence``).
  ///     It is required, never `nil`.
  ///     A restore writes no new configuration.
  ///     So with `nil` Router would apply the presence recorded when the session was created.
  ///     That presence belongs to the client of that time.
  ///     The value covers the restored root and each restored child.
  ///   - hookSessionKey: The key that the hooks of the restored root see.
  ///     Or `nil` (the default) to let Router give it.
  ///     Then the key is the id of the session.
  ///     `session/resume` gives the key of the working directory
  ///     (``HookLineage/init(workingDirectory:origin:)``).
  ///     So the resumed session shares the one snapshot timeline of its folder.
  ///     The `SessionStart` of the root has the origin `resumed`.
  ///     Router gives the key to each fork in the same folder and to each restored sub-agent.
  ///   - claimingRuns: The orphan `start agent` calls of the root that the restored sub-agent
  ///     sessions complete (``RoutedACPAgent/claimedRuns(of:in:)``). The restore posts no `lost`
  ///     end for them. The default claims none.
  ///   - transcriptReader: The reader that a tool of the restored session uses to read the
  ///     transcript of a session. A recording holds no live reader, so the caller gives it again.
  ///     It covers the restored root and each restored child.
  ///   - switchingModel: `false` (the default) to restore the session onto the model that it
  ///     was recorded on. `true` to restore it onto this model, with the same id (the model
  ///     slot switch). The caller suspends and closes the old session first.
  ///   - acceptingResidentModel: `true` to restore each session onto the resident model of its
  ///     recorded slot, also when the session was recorded on another model of that slot (a
  ///     resume after a change of the profile). `false` (the default) refuses that restore with
  ///     `SessionTreeRestorationError.modelMismatch`.
  ///   - inlineSettleGrace: The settle period of the restored sessions, in seconds
  ///     (``CatalogContext/defaultInlineSettleGrace``).
  ///   - personNoticeSink: The receiver of the person notices of the session
  ///     (``SessionPersonNoticeSink``). A session with no person states
  ///     `DroppingPersonNoticeSink()`.
  /// - Returns: The restored session and its reports, with the host rules of
  ///   ``makeBudgetedSession(instructions:workingDirectory:recordingRoot:tools:compaction:repetition:inlineSettleGrace:userPresence:mailOnlyAnswerLimit:hookLineage:agentID:agentName:reasoningEffort:start:transcriptReader:personNoticeSink:)``.
  /// - Throws: Whatever Router's restore throws.
  func restoreSessionWithHostChecks(
    id: ULID,
    recordingRoot: URL,
    instructions: String?,
    tools: [any FoundationModels.Tool],
    userPresence: UserPresence,
    hookSessionKey: String? = nil,
    claimingRuns: Set<RunKey> = [],
    transcriptReader: (any SessionTranscriptReader)?,
    switchingModel: Bool = false,
    acceptingResidentModel: Bool = false,
    inlineSettleGrace: TimeInterval,
    personNoticeSink: any PersonNoticeSink
  ) async throws -> RestoredSession {
    try await restoreSession(
      id: id,
      recordingRoot: recordingRoot,
      instructions: instructions,
      tools: tools,
      toolOutputProtection: HostRules.toolOutputProtection(among: tools),
      isNoOpToolCall: HostRules.isNoOpToolCall,
      inlineSettleGrace: inlineSettleGrace,
      correctiveRetryCap: CatalogContext.correctiveRetryCap,
      personNoticeSink: personNoticeSink,
      userPresence: userPresence,
      hookSessionKey: hookSessionKey,
      claimingRuns: claimingRuns,
      transcriptReader: transcriptReader,
      switchingModel: switchingModel,
      acceptingResidentModel: acceptingResidentModel)
  }
}

/// The host rules that every Router session of the agent carries. A new
/// session (``RoutedACPAgent/makeBudgetedSession(instructions:workingDirectory:recordingRoot:tools:compaction:repetition:inlineSettleGrace:userPresence:mailOnlyAnswerLimit:hookLineage:agentID:agentName:reasoningEffort:start:transcriptReader:personNoticeSink:)``)
/// and a restored session (``RoutedACPAgent/restoreSessionWithHostChecks(id:recordingRoot:instructions:tools:userPresence:hookSessionKey:claimingRuns:transcriptReader:switchingModel:acceptingResidentModel:inlineSettleGrace:personNoticeSink:)``)
/// both read the rules here, so the two cannot differ.
private enum HostRules {
  /// The rule that keeps the output of a skill tool call out of the fold:
  /// the `skills` tool of the session resolves each call.
  ///
  /// - Parameter tools: The tools of the session.
  /// - Returns: The rule.
  static func toolOutputProtection(among tools: [any FoundationModels.Tool])
    -> ToolOutputProtection
  {
    SkillOutputProtection.rule(among: tools)
  }

  /// The check that finds a tool call that changes nothing.
  static let isNoOpToolCall: NoOpToolCallCheck = NoOpToolCall.check
}
