import ACPImport
import Foundation
import FoundationModelsACPAgent
import FoundationModelsACPAgentKanban
import protocol FoundationModelsDecision.DecisionModel
import FoundationModelsKanban
import FoundationModelsRouter
import Logging
import Marketplace

/// The CLI choices every subcommand shares (cli-plan.md §5.10): the
/// dotfolder name, and the model choice of the executable.
/// `run` and `acp` both build their agent through ``compose(workingDirectory:environment:reporting:)``,
/// so the two modes cannot drift apart.
///
/// The composition itself is the public `ComposedAgent` of the library, so
/// a host that runs the agent in its own process composes the same agent
/// with no copy of this code. There is no configuration wizardry: the
/// dotfolder name is the one choice a frontend makes, and everything else
/// derives.
enum AgentComposition {
  /// The dotfolder name — the frontend's one choice.
  ///
  /// The name roots the configuration stack — `$XDG_CONFIG_HOME/acp-agent/`
  /// of the XDG home for the user layer (``home(environment:)``),
  /// `<cwd>/.acp-agent/` for the project layer — and
  /// the transcript directory, and it is the fallback for the profile's
  /// name. It never goes on the wire: `initialize` reports the package
  /// identity instead, because the dotfolder name is the private choice
  /// of the user.
  static let dotfolderName = "acp-agent"

  /// The model path of the current task: ``AgentModelChoice/live`` unless
  /// the executable that started the CLI chose the stub.
  ///
  /// The executable binds it with `withValue` around the whole run
  /// (``AcpAgentCommand/launch(modelChoice:stubRuleJudge:defaultProfileListing:)``), and a task
  /// that the run starts inherits it. A unit test binds it with a test
  /// trait. The environment never selects the model.
  @TaskLocal static var modelChoice: AgentModelChoice = .live

  /// The judge of the rules that the test-only stub binary gives, or `nil`
  /// (the default) for the decision slot of the profile.
  ///
  /// The executable binds it with ``modelChoice``. This target holds no
  /// judge of its own, and only a stub choice uses the value
  /// (``compositionRuleJudge()``).
  @TaskLocal static var stubRuleJudge: (any DecisionModel)?

  /// The read of the default profiles of the current task
  /// (``SettingsFolders/defaultProfileListing``): `nil` for the listing of
  /// the production host, unless the executable that started the CLI chose
  /// an other one.
  ///
  /// The executable binds it with `withValue` around the whole run
  /// (``AcpAgentCommand/launch(modelChoice:stubRuleJudge:defaultProfileListing:)``), and a
  /// task that the run starts inherits it. A unit test binds it with a test
  /// trait. The environment never selects it.
  @TaskLocal static var defaultProfileListing: (any DefaultProfileListing)? = nil

  /// The environment variable that names the folder of the home of the
  /// CLI (task ^98a44n7). `--home` sets it too (``HomeOptions``). With no
  /// value, the home is the XDG home. See ``home(environment:)``.
  static let homeVariable = "ACP_AGENT_HOME"

  /// The folder of the synced root in the folder of ``homeVariable``.
  static let syncedFolderName = "synced"

  /// The folder of the local root in the folder of ``homeVariable``.
  static let localFolderName = "local"

  /// The environment variable that names the folder of the configuration
  /// of Claude Code, in place of `~/.claude`. The CLI gives that folder as
  /// the Claude Code import root (``importRoots(environment:homeDirectory:)``).
  static let claudeConfigVariable = "CLAUDE_CONFIG_DIR"

  /// The log metadata key of the environment variable that a warning of
  /// the composition names.
  static let variableMetadataKey = "variable"

  /// The log metadata key of the folder that the composition uses in
  /// place of the folder that a variable names.
  static let fallbackMetadataKey = "fallback"

  /// The label of the logger of the composition. Each warning makes a new
  /// logger with this label, so the warning uses the logging system as it
  /// is at the time of the warning.
  private static let logLabel = "\(dotfolderName).composition"

  /// The folder of each source agent in the home folder, when no variable
  /// names it (D209).
  static let importRootFolderNames: [ImportSourceAgent: String] = [
    .claudeCode: ".claude",
    .codex: ".codex",
  ]

  /// The version the CLI reports. One binary and one version: `--version`
  /// prints this, and `initialize` reports the same value as the build
  /// version of its `info`.
  ///
  /// It stands here because the agent type is named in this file alone
  /// (cli-plan.md §4).
  static let version = RoutedACPAgent.buildVersion

  /// What one composition gives: the public `ComposedAgent` of the library.
  ///
  /// The name stands here so that the `run` and `acp` files do not import
  /// the library: they reach the agent through an ACP connection only
  /// (cli-plan.md §4).
  typealias Composed = ComposedAgent

  /// The process working directory, as a directory URL. It roots the
  /// stack of the `acp` mode, and it is the `run` default (§5.4).
  static var processWorkingDirectory: URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
  }

  /// Maps the model choice of the current task to the model path of the
  /// library composition.
  ///
  /// - Returns: `ComposedAgent.ModelSource.stub` for a stub choice, and
  ///   `ComposedAgent.ModelSource.live` otherwise.
  static func modelSource() -> ComposedAgent.ModelSource {
    switch modelChoice {
    case .live: .live
    case .stub: .stub
    }
  }

  /// The path of the chunk gate of the stub model of the current task.
  ///
  /// - Returns: The path of the named pipe, or `nil` for the live path and
  ///   for a stub with no gate.
  static func stubChunkGate() -> String? {
    guard case .stub(let chunkGate, _) = modelChoice else {
      return nil
    }
    return chunkGate
  }

  /// The path of the script file of the stub model of the current task.
  ///
  /// - Returns: The path of the script file, or `nil` for the live path and
  ///   for a stub with no script.
  static func stubScript() -> String? {
    guard case .stub(_, let script) = modelChoice else {
      return nil
    }
    return script
  }

  /// The judge of the rules of the composition of the current model choice.
  ///
  /// - Returns: ``stubRuleJudge`` for a stub choice. `nil` for the live
  ///   choice, which thus always judges with the decision slot of the profile.
  static func compositionRuleJudge() -> (any DecisionModel)? {
    switch modelChoice {
    case .live: nil
    case .stub: stubRuleJudge
    }
  }

  /// Reads the home of the CLI out of `environment` (task ^98a44n7).
  ///
  /// `--home <dir>` reaches this function as ``homeVariable`` too
  /// (``HomeOptions/environment(over:)``), so the option and the variable
  /// resolve the one way:
  ///
  /// - ``homeVariable`` names a folder: the custom home with the synced
  ///   root ``syncedFolderName`` and the local root ``localFolderName`` in
  ///   that folder, and the projects folder ``AgentHome/projectsFolderName``
  ///   in the synced root. A relative path resolves against the process
  ///   working directory.
  /// - With no ``homeVariable``, or an empty one: the XDG home of
  ///   ``dotfolderName``, which keeps the folders that the CLI always used.
  ///
  /// - Parameter environment: The environment to read. The XDG home also
  ///   reads its XDG and cache variables from it.
  /// - Returns: The home.
  /// - Throws: `DotfolderNameError` when ``dotfolderName`` is refused.
  static func home(environment: [String: String]) throws -> AgentHome {
    guard let path = environment[homeVariable], !path.isEmpty else {
      return .makeXDG(name: try DotfolderName(dotfolderName), environment: environment)
    }
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    let synced = folder.appendingPathComponent(syncedFolderName, isDirectory: true)
    return .makeCustom(
      synced: synced,
      local: folder.appendingPathComponent(localFolderName, isDirectory: true),
      projects: synced.appendingPathComponent(AgentHome.projectsFolderName, isDirectory: true))
  }

  /// The import roots of the CLI (D209): the folder of each source agent
  /// in the real home folder, `~/.claude` and `~/.codex`. When
  /// ``claudeConfigVariable`` names an absolute folder, that folder is the
  /// Claude Code root. When it names a path that is not absolute, the
  /// root stays `~/.claude`, and the CLI logs a warning that names the
  /// variable and that folder. The CLI runs outside the App Sandbox, so it
  /// can read each root.
  ///
  /// - Parameters:
  ///   - environment: The environment to read.
  ///   - homeDirectory: The home folder of the user.
  /// - Returns: The root of each source agent.
  static func importRoots(environment: [String: String], homeDirectory: URL) -> [ImportSourceAgent: URL] {
    var roots = importRootFolderNames.mapValues {
      homeDirectory.appendingPathComponent($0, isDirectory: true)
    }
    guard let folder = environment[claudeConfigVariable], !folder.isEmpty else { return roots }
    guard folder.hasPrefix("/") else {
      var metadata: Logger.Metadata = [variableMetadataKey: .string(claudeConfigVariable)]
      metadata[fallbackMetadataKey] = roots[.claudeCode].map { .string($0.path) }
      Logger(label: logLabel).warning(
        "The Claude Code configuration folder is not an absolute path. The import root is the folder in the home folder.",
        metadata: metadata)
      return roots
    }
    roots[.claudeCode] = URL(fileURLWithPath: folder, isDirectory: true)
    return roots
  }

  /// The import roots of the composition of the current model choice (``modelChoice``).
  ///
  /// The live path imports the sessions of the agents of the person: the roots of
  /// ``importRoots(environment:homeDirectory:)``. A stub process is a test child, and the
  /// sessions of the person are not test data: it gets no import roots. Thus its start does not
  /// find and read the session files of the real home folder. That scan used about 0.7 s of
  /// processor time and 75 MB at each start of a stub on a Mac with 7.7 GB of Claude Code
  /// sessions (card ^q28vtzz).
  ///
  /// - Parameters:
  ///   - environment: The environment to read.
  ///   - homeDirectory: The home folder of the user.
  /// - Returns: The roots of ``importRoots(environment:homeDirectory:)`` for the live choice,
  ///   and no root for a stub choice.
  static func compositionImportRoots(environment: [String: String], homeDirectory: URL)
    -> [ImportSourceAgent: URL]
  {
    switch modelChoice {
    case .live: importRoots(environment: environment, homeDirectory: homeDirectory)
    case .stub: [:]
    }
  }

  /// Composes the agent of the CLI through the public library helper
  /// `ComposedAgent.compose(name:workingDirectory:home:mode:sandboxProbe:environment:modelSource:stubChunkGate:stubScript:secretStore:huggingFaceTokenProvider:sessionToolFactories:reporting:)`.
  ///
  /// The CLI adds its own choices only: ``dotfolderName``, the home that
  /// ``home(environment:)`` reads, and the model path and the stub gate
  /// that ``modelChoice`` selects. The library does the composition, so the
  /// CLI holds no copy of it.
  ///
  /// The CLI gives no secret store. The default store of the library is
  /// the login Keychain under the service ``dotfolderName``, and that is
  /// the store of the CLI (ACPA-18, D101).
  ///
  /// The CLI gives no Hugging Face token provider. The default provider of
  /// the library, `.environment`, reads `HF_TOKEN`, then
  /// `~/.cache/huggingface/token`, and that is the token of the CLI
  /// (task ^4avf24e).
  ///
  /// The CLI gives the import roots of ``compositionImportRoots(environment:homeDirectory:)``
  /// over the real home folder, so the `externalSessions` query lists the Claude Code and
  /// Codex sessions of the user (D209). A stub process gets no import roots.
  ///
  /// The CLI always composes in the `open` tool mode (ACPA-19b): it runs
  /// outside the App Sandbox, so each session gets every tool that the
  /// configuration turns on, the shell, the stdio MCP servers and the code
  /// context too.
  ///
  /// With the XDG home, the hooks keep their data and the snapshot
  /// timeline in the XDG data home (ACPA-15, D96), the skills marketplace
  /// store reads its cache folder from `SKILLS_MARKETPLACE_CACHE`, and the
  /// live loader uses the Hugging Face cache that `HF_HUB_CACHE` or
  /// `HF_HOME` names, or `~/.cache/huggingface/hub`.
  ///
  /// - Parameters:
  ///   - workingDirectory: The directory whose dotfolder stack the
  ///     start-up configuration loads from.
  ///   - environment: The environment that ``home(environment:)`` reads
  ///     the home from.
  ///   - homeDirectory: The home folder of the user, which holds the
  ///     folders of the import roots (``importRoots(environment:homeDirectory:)``).
  ///     The real home folder by default. A test gives a temporary folder,
  ///     so the agent does not index the real sessions of other agents.
  ///   - progress: The progress object the resolution reports into, or
  ///     `nil` for a fresh unobserved one. A caller that draws the
  ///     download bar of cli-plan.md §5.7 makes the object first, hands
  ///     it here, and observes the same object while this call runs.
  /// - Returns: The composed agent, the model path it was built over, and
  ///   the configuration the load resolved.
  /// - Throws: `DotfolderNameError` when ``dotfolderName`` is refused,
  ///   and whatever the library composition throws. Each is fatal before
  ///   the wire opens.
  static func compose(
    workingDirectory: URL,
    environment: [String: String],
    homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
    reporting progress: ResolutionProgress? = nil
  ) async throws -> ComposedAgent {
    let composed = try await ComposedAgent.compose(
      name: DotfolderName(dotfolderName),
      workingDirectory: workingDirectory,
      home: try home(environment: environment),
      mode: .open,
      environment: environment,
      modelSource: modelSource(),
      stubChunkGate: stubChunkGate(),
      stubScript: stubScript(),
      sessionToolFactories: [try KanbanOperationTool.sessionToolFactory],
      reporting: progress,
      defaultProfileListing: defaultProfileListing,
      marketplaceLaunch: MarketplaceLaunchSync(reporting: reportMarketplaceProgress),
      importRoots: compositionImportRoots(environment: environment, homeDirectory: homeDirectory),
      ruleJudgeModel: compositionRuleJudge())
    // The boards of the content catalog (D214) read the folders through the one host of the
    // process (`HostKanban.shared`), the host of the `kanban` tool of each session.
    composed.useBoardContentSource(KanbanBoardContentSource())
    return composed
  }

  /// Makes the loader of `workingDirectory`'s stack under
  /// ``dotfolderName`` — the one construction the `config` reports and
  /// `doctor` share (cli-plan.md §5.10, §5.11).
  ///
  /// The stacks of its ``SettingsFolders`` take their user layers from the
  /// home that ``home(environment:)`` reads, the same home as the agent of
  /// ``compose(workingDirectory:environment:reporting:)``. The loader keeps
  /// the settings folders (``ConfigurationLoader/settingsFolders``), so
  /// `doctor` reads the home and the skills and agents stacks of the same
  /// folders.
  ///
  /// - Parameters:
  ///   - workingDirectory: The directory the project layer roots under.
  ///   - environment: The environment that ``home(environment:)`` reads
  ///     the home from.
  ///   - secretStore: The store that gives the value of each secret
  ///     reference `keychain:<name>`, or `nil` (the default) for the login
  ///     Keychain under the service ``dotfolderName``: the store of the CLI
  ///     (ACPA-18, D101). A test gives an in-memory store.
  ///   - defaultProfile: The choice of the default profile, which a load
  ///     uses where no layer sets `profile`, or where the name is unknown. A
  ///     command that loads gives
  ///     ``defaultProfileChoice(workingDirectory:environment:secretStore:fitSource:)``.
  ///     The default is ``DefaultProfileChoice/noDefaultProfile``, for a
  ///     command that only reads the stack.
  /// - Returns: The loader. Construction touches no file.
  /// - Throws: `DotfolderNameError` when ``dotfolderName`` is refused.
  static func makeConfigurationLoader(
    workingDirectory: URL, environment: [String: String],
    secretStore: (any SecretStore)? = nil,
    defaultProfile: DefaultProfileChoice = .noDefaultProfile
  ) throws -> ConfigurationLoader {
    ConfigurationLoader(
      settingsFolders: try settingsFolders(environment: environment),
      workingDirectory: workingDirectory,
      secretStore: secretStore,
      defaultProfile: defaultProfile)
  }

  /// The settings folders of the CLI: the folders of ``dotfolderName`` over
  /// the home of ``home(environment:)``. Each command that reads or writes
  /// the settings of the CLI builds its store over these folders.
  ///
  /// - Parameter environment: The environment that the home and the
  ///   defaults layer are read from.
  /// - Returns: The settings folders. The call reads no file.
  /// - Throws: `DotfolderNameError` when ``dotfolderName`` is refused.
  static func settingsFolders(environment: [String: String]) throws -> SettingsFolders {
    SettingsFolders(
      name: try DotfolderName(dotfolderName), home: try home(environment: environment),
      environment: environment, defaultProfileListing: defaultProfileListing)
  }

  /// The default profile of a load of the CLI, where no layer sets `profile`: the
  /// choice of ``SettingsProfileMarketplaces/defaultProfileChoice(cwd:using:)``, the choice
  /// that the agent of ``compose(workingDirectory:environment:homeDirectory:reporting:)``
  /// makes after its first clone, over a router with the same cluster mode
  /// as the router of the agent: the mode of the `cluster:` section of the
  /// user level. A command that only reads the settings makes no clone and
  /// no network request: before the first clone of the marketplace of the
  /// default profiles (D226), there is no choice, and the load reports that
  /// the marketplaces state no default profile.
  ///
  /// - Parameters:
  ///   - workingDirectory: The directory the loader of the section roots
  ///     under (``makeConfigurationLoader(workingDirectory:environment:secretStore:defaultProfile:)``).
  ///     The section is read from the user level only.
  ///   - environment: The environment that ``home(environment:)`` reads
  ///     the home from.
  ///   - secretStore: The store that gives the value of each login secret
  ///     of the section, or `nil` (the default) for the login Keychain of
  ///     the CLI. The first fit reads it, not this call's setup.
  ///   - fitSource: The fit source, or `nil` (the default) for the router
  ///     of ``modelChoice`` (``profileFitSource(of:)``). A test gives a stub.
  /// - Returns: The choice: the largest default profile that fits this Mac,
  ///   none when the marketplaces state no default profile, or none because
  ///   no default profile fits this Mac. The last default profile when no
  ///   fit can be read, for example when the section does not load.
  /// - Throws: `DotfolderNameError` when ``dotfolderName`` is refused. The
  ///   loader of the section cannot be made then, and the caller reports
  ///   that reason.
  static func defaultProfileChoice(
    workingDirectory: URL, environment: [String: String],
    secretStore: (any SecretStore)? = nil, fitSource: (any ProfileFitEstimating)? = nil
  ) async throws -> DefaultProfileChoice {
    let loader = try makeConfigurationLoader(
      workingDirectory: workingDirectory, environment: environment, secretStore: secretStore)
    return await SettingsProfileMarketplaces(settingsFolders: loader.settingsFolders).defaultProfileChoice(
      cwd: workingDirectory, using: fitSource ?? profileFitSource(of: loader))
  }

  /// The fit source of the CLI: the router of ``modelChoice``
  /// (`ComposedAgent.makeProfileFitSource`), with the same cluster mode as
  /// the router of the agent: the mode of the `cluster:` section of the user
  /// level of `loader`. The profile choice and the memory row of `doctor`
  /// read it.
  ///
  /// - Parameter loader: The configuration loader of the CLI.
  /// - Returns: The fit source. Making it reads no file: the first fit reads
  ///   the section.
  static func profileFitSource(of loader: ConfigurationLoader) -> any ProfileFitEstimating {
    ComposedAgent.makeProfileFitSource(
      for: modelSource(), home: loader.settingsFolders.home, userLevelOf: loader)
  }

  /// The resolver of the profile check of `doctor`: the resolver of
  /// ``modelChoice`` (`ComposedAgent.makeModelResolver`). It is the pair of
  /// ``profileFitSource(of:)``: both read the metadata source of one model
  /// path.
  ///
  /// The shipped binary always chooses the live path, so `acp-agent doctor`
  /// always asks the Hugging Face Hub, and warns when the Hub does not
  /// answer. A stub process, and a unit test with the `.stubModel` trait,
  /// reads the stub tree and sends no network request.
  ///
  /// - Parameters:
  ///   - home: The home of the CLI, whose model cache prices each download.
  ///   - environment: The environment the live path reads.
  /// - Returns: The resolver.
  static func modelResolver(home: AgentHome, environment: [String: String]) -> any ModelResolver {
    ComposedAgent.makeModelResolver(for: modelSource(), home: home, environment: environment)
  }

  /// Writes one step of the sync of the marketplaces at launch to stderr, as one line. The
  /// launch of the agent (``compose(workingDirectory:environment:homeDirectory:reporting:)``)
  /// waits for the sync before its first model choice, and this line tells the user why.
  /// The CLI has no skip: a headless launch waits until each server answers or its
  /// connection fails. stdout is not used: in `acp` mode it is the wire.
  ///
  /// - Parameter step: The step.
  @Sendable static func reportMarketplaceProgress(_ step: MarketplaceLaunchStep) {
    FileHandle.standardError.write(Data((marketplaceProgressLine(step) + "\n").utf8))
  }

  /// The line of one step of the sync of the marketplaces at launch.
  ///
  /// - Parameter step: The step.
  /// - Returns: The line, with no line end.
  static func marketplaceProgressLine(_ step: MarketplaceLaunchStep) -> String {
    switch step {
    case .syncing(let ids):
      return "Syncing marketplaces: \(ids.joined(separator: ", "))"
    case .sync(let progress):
      return marketplaceProgressLine(progress)
    }
  }

  /// The line of one step of the store in the sync of the marketplaces at launch. The line of
  /// a failed sync is the line of its typed cause
  /// (``MarketplaceSyncPersonText/line(of:cause:keepsInstalledVersion:)``), never the git error
  /// text, which can hold a token in a URL. A cancel after a skip of a person gives no step
  /// (``MarketplaceLaunchSync``), so it gives no line.
  ///
  /// - Parameter step: The step.
  /// - Returns: The line, with no line end.
  static func marketplaceProgressLine(_ step: ProfileMarketplaceProgress) -> String {
    switch step {
    case .cloning(let ids):
      return "Cloning the marketplaces \(ids.joined(separator: ", "))"
    case .finished(.updated(let id, _, let sha)):
      return "Installed the marketplace \(id) at \(sha.prefix(shortShaLength))"
    case .finished(.failed(let id, _, let keptVersion, let cause)):
      return MarketplaceSyncPersonText.line(
        of: id, cause: cause, keepsInstalledVersion: keptVersion != nil)
    case .finished(.checked(let id, _, _)), .finished(.updateAvailable(let id, _, _)):
      return "Checked the marketplace \(id)"
    case .automaticUpdateOff(let id, _, _):
      return "The automatic update of the marketplace \(id) is off: the launch uses its snapshot"
    case .skipped(let ids):
      return "Skipped the sync of the marketplaces \(ids.joined(separator: ", ")): the launch uses the installed snapshots"
    }
  }

  /// How many first characters of a commit a progress line shows.
  private static let shortShaLength = 7
}
