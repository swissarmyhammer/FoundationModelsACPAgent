import ArgumentParser
import Darwin
import Foundation
import FoundationModelsACPAgent
import FoundationModelsACPAgentKanban
import FoundationModelsExtras

extension AcpAgentCommand {
  /// `acp-agent doctor`: check that this configuration will actually
  /// work (cli-plan.md §5.12).
  ///
  /// The command runs the ``Doctorable`` components of this package
  /// through the Extras ``DoctorRunner``, renders the ``DoctorReport``,
  /// and exits 0, 1 or 5 (§5.8). The protocol, the runner and the plain
  /// renderer are Extras'; the components are this package's, and each
  /// one is a card of its own.
  ///
  /// **Two rendering paths, and this resolves a contradiction in the
  /// plans.** ``TerminalRenderer`` draws nothing when its destination is
  /// not a terminal, but the doctor plan asks for plain text in a pipe,
  /// in a stable and testable form. A silent renderer cannot give a
  /// piped table. So a terminal stderr gets the drawn table, with color
  /// and box drawing, and a stderr that is not a terminal gets the
  /// Extras plain-text rendering — plain text, no ANSI escape, still on
  /// stderr. The doctor table is the one carve-out of the
  /// silent-on-pipe rule, and the carve-out is deliberate: a diagnostic
  /// that vanishes in a pipe is useless in CI.
  ///
  /// `--json` writes the report to stdout as one JSON array, for a
  /// script. The human table never reaches stdout, and the JSON
  /// document never reaches stderr.
  struct Doctor: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "doctor",
      abstract: "Check that this configuration will actually work.",
      discussion: """
        The table goes to stderr: it is drawn when stderr is a \
        terminal, and it is plain text with no escape sequence \
        when stderr is a pipe or a file. With --json the report \
        goes to stdout instead, as one JSON array.

        The command exits 0 when every check passed, 1 when any \
        check failed, and 5 when checks warned and none failed.
        """)

    // MARK: - Constants

    /// The header of the status column of the drawn table.
    private static let statusHeader = "Status"

    /// The headers of the columns after the status column.
    private static let columnHeaders = ["Check", "Message", "Fix"]

    /// The fix cell of a check that passed, which states no fix.
    private static let noFixText = ""

    /// The byte that ends the JSON document, so a shell prompt starts
    /// on its own line.
    private static let documentTerminator = "\n"

    // MARK: - Options

    /// The `--cwd` option (§5.10).
    @OptionGroup var workingDirectoryOptions: WorkingDirectoryOptions

    /// The `--home` option, which roots the user layer.
    @OptionGroup var homeOptions: HomeOptions

    /// Whether the report goes to stdout as JSON in place of the
    /// table on stderr.
    @Flag(
      name: .customLong("json"),
      help: "Write the report to stdout as one JSON array, and draw no table.")
    var asJSON = false

    // MARK: - The registry

    /// The ``Doctorable`` components this package checks.
    ///
    /// **This is the one place a later card touches.** Each card that
    /// writes checks — the profile, the skills — appends its own
    /// conformance here, and the command around it never changes again.
    ///
    /// The configuration, the home, the profile, the transcripts and the
    /// runtime are registered, in the order cli-plan.md §5.12 lists them,
    /// with the home after the configuration. There is no tools component:
    /// the shell has no sandbox to probe (ACPA-19). All five
    /// read one load of `config.yaml` and one home, which this function
    /// makes once and hands to each of them, so a `doctor` run reads the
    /// stack a single time. The cluster component comes next (task
    /// ^j1vfmkf): it reads the `cluster:` section of the user level, as the
    /// agent does before it builds its Router, and when the section is
    /// enabled it shows the cluster report of a live Router built with it.
    /// The folder watch component of the rules comes next (card ^ae15rp3):
    /// it opens the rule book of `--cwd` one time, with the folder watcher
    /// of the host, and shows each watch that could not start. The
    /// component of the GraphQL groups comes next (card ^ae15rp3): it builds
    /// the groups of `--cwd` with no model, no network and no MCP connect,
    /// and shows each group, a composition that fails, and each group that
    /// it left out. The component of the kanban files that Empty Trash
    /// removed comes next (card ^wa32pg8): it asks the Kanban host of the
    /// process for the log files of the board of `--cwd` that are on disk
    /// again. The component of the machine id comes last (card ^pqkrxrw): it
    /// reads the machine id of this Mac with the seams of the scheduler.
    ///
    /// The home is the home of the loader
    /// (``AgentComposition/home(environment:)``), the same home as the
    /// agent of `run` and `acp`. The profile check prices the download
    /// against the model cache of that home, and reads the free disk of
    /// that folder.
    ///
    /// A component reports a failure as a ``HealthCheck`` with the
    /// `error` status, and never by throwing: `doctor` runs every
    /// check, so one broken component must not hide the rest. That is
    /// why this function does not throw. The one refusal it reports
    /// before any component can run is a dotfolder name the stack
    /// rejects. ``AgentComposition/dotfolderName`` is a compiled-in bare
    /// word, so that branch stands for a name a future edit could break
    /// and is unreachable today. It gives ``LoaderFailureDoctor``, which
    /// reports the error, so `doctor` exits 1 and not 0.
    ///
    /// - Parameters:
    ///   - workingDirectory: The directory `--cwd` names, which roots
    ///     the dotfolder stack the checks read.
    ///   - environment: The environment the checks read, and the home of
    ///     the stack is read from (``AgentComposition/home(environment:)``).
    ///   - resolver: How ``ProfileDoctor`` reaches Hugging Face and the
    ///     model cache, or `nil` (the default) for the resolver of the
    ///     model choice of the CLI
    ///     (``AgentComposition/modelResolver(home:environment:)``): the
    ///     live choice of the shipped binary asks the real Hub, and the
    ///     stub choice reads the stub tree. A test injects a stub, or
    ///     binds the stub choice, so no unit test asks the network.
    ///   - fitSource: The fit source of the memory row of the profile, or
    ///     `nil` (the default) for the router of the model choice of the CLI
    ///     (``AgentComposition/profileFitSource(of:)``). A test injects a
    ///     stub, so no finding depends on the host.
    ///   - freeDiskBytes: The free disk of the model cache. A test
    ///     injects a figure, for the same reason.
    ///   - fallbackProfileName: The profile of the load where no layer
    ///     sets `profile`. ``agentComponents(workingDirectory:environment:fitSource:)`` gives
    ///     ``AgentComposition/fallbackProfileName(workingDirectory:environment:secretStore:fitSource:)``,
    ///     the choice of the agent. The default is `nil`, no fallback
    ///     profile, so a test reads no fit for the choice.
    ///   - scheduleSeams: The seams of the scheduler that ``MachineIDDoctor``
    ///     reads. The default is ``ScheduleSeams/live``; a test gives a fixed
    ///     hardware id and a fixed name, so no test reads the hardware id of
    ///     the computer that runs it.
    /// - Returns: The components, in the order the report lists them.
    static func components(
      workingDirectory: URL, environment: [String: String],
      resolver: (any ModelResolver)? = nil,
      fitSource: (any ProfileFitEstimating)? = nil,
      freeDiskBytes: Int64? = nil,
      fallbackProfileName: String? = nil,
      scheduleSeams: ScheduleSeams = .live
    ) -> [any Doctorable] {
      let loader: ConfigurationLoader
      do {
        loader = try AgentComposition.makeConfigurationLoader(
          workingDirectory: workingDirectory, environment: environment,
          fallbackProfileName: fallbackProfileName)
      } catch {
        return [LoaderFailureDoctor(error: error)]
      }
      let home = loader.settingsFolders.home
      let outcome = ConfigurationLoadOutcome(of: loader)
      return [
        ConfigurationDoctor(stack: loader.stack, outcome: outcome),
        HomeDoctor(home: home),
        MarketplacesDoctor(home: home),
        ProfileDoctor(
          configuration: outcome.configuration,
          resolver: resolver
            ?? AgentComposition.modelResolver(home: home, environment: environment),
          fitSource: fitSource ?? AgentComposition.profileFitSource(of: loader),
          freeDiskBytes: freeDiskBytes ?? MachineFigures.freeDiskBytes(at: home.modelCacheDirectory),
          fileErrors: loader.profileLayers.list(cwd: workingDirectory).compactMap(\.error),
          fallbackProfileName: fallbackProfileName
        ),
        TranscriptsDoctor(name: loader.name, workingDirectory: workingDirectory),
        RuntimeDoctor(workingDirectory: workingDirectory, settingsFolders: loader.settingsFolders),
        ClusterRouterDoctor(loader: loader, home: home),
        RuleFolderWatchDoctor(
          settingsFolders: loader.settingsFolders, workingDirectory: workingDirectory,
          folderWatcher: HostFolderWatcher.shared),
        GraphQLGroupsDoctor(
          context: CatalogGroupContext(
            workingDirectory: workingDirectory, configuration: outcome.configuration,
            settingsFolders: loader.settingsFolders, mode: .open, environment: environment)),
        KanbanPurgedFilesDoctor(workingDirectory: workingDirectory),
        MachineIDDoctor(seams: scheduleSeams),
      ]
    }

    /// The components of ``components(workingDirectory:environment:resolver:fitSource:freeDiskBytes:fallbackProfileName:)``
    /// over the profile choice of the agent:
    /// ``AgentComposition/fallbackProfileName(workingDirectory:environment:secretStore:fitSource:)``.
    ///
    /// When that choice throws, the loader of the stack cannot be made.
    /// The function then gives ``LoaderFailureDoctor`` with the error, the
    /// same component that ``components(workingDirectory:environment:resolver:fitSource:freeDiskBytes:fallbackProfileName:)``
    /// gives for a loader that cannot be made. Thus the report names the
    /// reason, and `doctor` exits 1.
    ///
    /// - Parameters:
    ///   - workingDirectory: The directory `--cwd` names.
    ///   - environment: The environment the checks read.
    ///   - fitSource: The fit source of the profile choice and of the memory
    ///     row, or `nil` (the default) for the router of the model choice of
    ///     the CLI. A test gives a stub.
    /// - Returns: The components, in the order the report lists them.
    static func agentComponents(
      workingDirectory: URL, environment: [String: String],
      fitSource: (any ProfileFitEstimating)? = nil
    ) async -> [any Doctorable] {
      do {
        let source =
          try fitSource
          ?? AgentComposition.profileFitSource(
            of: AgentComposition.makeConfigurationLoader(
              workingDirectory: workingDirectory, environment: environment))
        return components(
          workingDirectory: workingDirectory, environment: environment, fitSource: source,
          fallbackProfileName: try await AgentComposition.fallbackProfileName(
            workingDirectory: workingDirectory, environment: environment, fitSource: source))
      } catch {
        return [LoaderFailureDoctor(error: error)]
      }
    }

    // MARK: - Running

    mutating func run() async throws {
      let environment = homeOptions.environment(over: ProcessInfo.processInfo.environment)
      let report = await DoctorRunner(
        components: await Self.agentComponents(
          workingDirectory: workingDirectoryOptions.directoryURL, environment: environment)
      ).run()
      try Self.write(
        report, asJSON: asJSON,
        renderer: TerminalRenderer(
          destination: .standardError, isTerminal: isatty(STDERR_FILENO) == 1),
        standardOutput: .standardOutput)
      let code = AgentExitCode(doctor: report)
      guard code == .success else { throw code.parserError }
    }

    // MARK: - Rendering

    /// Writes `report` on the one path the flags and the destination
    /// select.
    ///
    /// **Both destinations are arguments, so a test injects a pipe for
    /// each and reads back what landed where.** The three paths are
    /// exclusive: the JSON document goes to `standardOutput` alone,
    /// and each of the two table renderings goes to the renderer's
    /// destination alone.
    ///
    /// - Parameters:
    ///   - report: The report the runner built.
    ///   - asJSON: Whether the report goes to `standardOutput` as
    ///     JSON in place of the table.
    ///   - renderer: The renderer of the human table. It carries the
    ///     destination of the table and the terminal test that picks
    ///     the drawn path or the plain path.
    ///   - standardOutput: The handle the JSON document goes to.
    /// - Throws: The encoding error of the JSON document, or the
    ///   write error of either handle.
    static func write(
      _ report: DoctorReport, asJSON: Bool, renderer: TerminalRenderer,
      standardOutput: FileHandle
    ) throws {
      guard !asJSON else {
        try standardOutput.write(contentsOf: try jsonDocument(of: report))
        return
      }
      guard renderer.isTerminal else {
        try PlainTextDoctorRenderer().write(report, to: renderer.destination)
        return
      }
      renderer.table(
        statusHeader: statusHeader, columnHeaders: columnHeaders,
        rows: report.checks.map(row(for:)))
    }

    /// The `--json` document: the report as one JSON array, pretty, and
    /// newline-terminated.
    ///
    /// - Parameter report: The report to encode.
    /// - Returns: The bytes to write to stdout.
    /// - Throws: The encoding error.
    private static func jsonDocument(of report: DoctorReport) throws -> Data {
      try report.jsonData(prettyPrinted: true) + Data(documentTerminator.utf8)
    }

    /// The drawn row of one check: its status, its name, its message,
    /// and the fix of a check that did not pass.
    ///
    /// - Parameter check: The check to draw.
    /// - Returns: The row, with one cell for each of ``columnHeaders``.
    private static func row(for check: HealthCheck) -> TerminalRenderer.Row {
      TerminalRenderer.Row(
        status: status(of: check.status),
        cells: [check.name, check.message, check.fix ?? noFixText])
    }

    /// The drawing status of one health status.
    ///
    /// **The switch is total, and it declares no `default`.** A status
    /// Extras gains later must be drawn on purpose, and the compiler
    /// is what asks for that.
    ///
    /// - Parameter health: The status the check reported.
    /// - Returns: The status the renderer draws.
    private static func status(of health: HealthStatus) -> TerminalRenderer.Status {
      switch health {
      case .ok: .ok
      case .warning: .warning
      case .error: .failure
      }
    }
  }
}
