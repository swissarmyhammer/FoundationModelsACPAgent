import ArgumentParser
import Darwin
import Foundation
import FoundationModelsACP
import FoundationModelsRouter

extension AcpAgentCommand {
  /// `acp-agent run <prompt>`: run one prompt, and print the answer
  /// (cli-plan.md §5.3). The default subcommand, so a bare prompt
  /// selects it; `run` written out is the script form, which no prompt
  /// word can surprise.
  ///
  /// The CLI reaches the agent through an ACP connection, and only the
  /// transport changes between the modes (§4). By default the prompt runs
  /// in this process over `InMemoryTransport.pair()`, which ``RunPrompt``
  /// holds; with `--out-of-process` it runs over the stdio of a second
  /// copy of this binary, which ``OutOfProcessPrompt`` holds.
  ///
  /// The options are the whole §5.4 surface, so the parse is final.
  /// `--verbose` and `--quiet` select the verbosity of stderr (§5.7),
  /// which ``EventLineWriter`` and the download bar each read.
  /// `--out-of-process` selects ``OutOfProcessPrompt`` in place of
  /// ``RunPrompt``, which is the only difference the flag makes.
  struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "run",
      abstract: "Run one prompt, and print the answer. This is the default.")

    /// The text of the prompt (§5.5): the argument when one is given,
    /// stdin when the argument is `-` or absent on a pipe.
    @Argument(
      help: "The text of the one prompt. `-` reads stdin, and so does no prompt on a piped stdin.")
    var prompt: String?

    /// The `--cwd` option (§5.4, §5.10). It roots the dotfolder stack
    /// and the session, so the CLI applies it before it loads
    /// `config.yaml`.
    @OptionGroup var workingDirectoryOptions: WorkingDirectoryOptions

    /// The `--home` option, which roots the user layer.
    @OptionGroup var homeOptions: HomeOptions

    /// The `--cwd` value, or `nil` for the process working directory.
    var workingDirectory: String? {
      workingDirectoryOptions.workingDirectory
    }

    /// The session to continue with `session/load` (§5.4).
    @Option(
      name: .customLong("resume"),
      help: "Continue an existing session with session/load. Default: a new session.")
    var resumeSessionId: String?

    /// Whether a second copy of this binary serves the prompt in `acp`
    /// mode over stdio (§5.4), which tests the wire path.
    @Flag(
      name: .customLong("out-of-process"),
      help: "Start a second copy of this binary in acp mode, and speak to it over stdio.")
    var outOfProcess = false

    /// Whether the session events go to stderr, one line each (§5.7).
    @Flag(help: "Write the session events to stderr.")
    var verbose = false

    /// Whether stderr carries nothing but errors, in a terminal too
    /// (§5.7).
    @Flag(help: "Draw no progress and no decoration, in a terminal too.")
    var quiet = false

    /// `--cwd` with `--resume` is a usage error (§5.4): the stored
    /// session already has a working directory, and it wins.
    mutating func validate() throws {
      guard workingDirectory == nil || resumeSessionId == nil else {
        throw ValidationError(
          "--cwd cannot be combined with --resume: the stored session already has a working directory, and it wins."
        )
      }
    }

    /// The verbosity of this run's stderr (cli-plan.md §5.7), read off
    /// the two flags of §5.4.
    var eventVerbosity: EventVerbosity {
      EventVerbosity(verbose: verbose, quiet: quiet)
    }

    /// The writer the session event lines go to: the process standard
    /// error, at the verbosity the flags select.
    ///
    /// stderr, and never stdout: the answer of the prompt owns file
    /// descriptor 1 (§5.6), and an event line is decoration beside it.
    var eventLineWriter: EventLineWriter {
      EventLineWriter(destination: .standardError, verbosity: eventVerbosity)
    }

    /// The reporter the model resolution draws through: the process
    /// standard error, at the verbosity the flags select (§5.7).
    ///
    /// The bar is drawn only when stderr is a terminal AND the
    /// verbosity asks for it, which is the whole §5.7 table for the
    /// bar: a pipe gets nothing, and `--quiet` gets nothing in a
    /// terminal too.
    var progressReporter: ProgressReporter {
      ProgressReporter(
        renderer: TerminalRenderer(
          destination: .standardError,
          isTerminal: isatty(STDERR_FILENO) == 1 && eventVerbosity.drawsProgress))
    }

    /// Runs the one prompt, and ends the process on the row of the
    /// §5.8 table the stop reason names (``AgentExitCode``).
    ///
    /// A `success` row returns instead of throwing, which is how
    /// ArgumentParser ends a command with 0. Each path, also a throw,
    /// runs the process end
    /// (``ProcessEndWindow/run(closingWire:shuttingDown:)``) before it
    /// ends the command.
    mutating func run() async throws {
      let outcome: Result<RunPromptResult, any Error>
      let abandoned = AbandonedAgents()
      let processEnd = ProcessEndRecord()
      do {
        outcome = .success(
          try await perform(
            environment: homeOptions.environment(over: ProcessInfo.processInfo.environment),
            into: AnswerWriter(),
            reporting: eventLineWriter,
            drawing: progressReporter,
            interruptedBy: InterruptHandler.onSIGINT,
            terminatedBy: TerminationHandler.onSIGTERM,
            abandoning: { await abandoned.add($0) },
            endingWith: { closeWire, composed in
              await ProcessEndWindow.run(closingWire: closeWire, shuttingDown: [composed])
              await processEnd.recordRun()
            }))
      } catch {
        outcome = .failure(error)
      }
      // The process end runs on each path of the exit, one time (card
      // ^30w4z4s). A run that got to its prompt ran it at the end of the
      // prompt. A run that ended before has no live agent, except an agent
      // of a composition that a signal stopped as it succeeded. The
      // out-of-process mode composes no agent in this process.
      if await !processEnd.hasRun {
        await ProcessEndWindow.run(shuttingDown: await abandoned.agents)
      }
      let result = try outcome.get()
      for line in Self.standardErrorLines(for: result) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
      }
      let code = AgentExitCode(prompt: result)
      guard code == .success else {
        throw code.parserError
      }
    }

    /// The lines that the end of a `run` writes on stderr, with no line
    /// ends: the reason of a pause of the mail delivery (task
    /// ^t03jd5h), or none.
    ///
    /// - Parameter result: The finished prompt.
    /// - Returns: The lines, in order.
    static func standardErrorLines(for result: RunPromptResult) -> [String] {
      result.mailPause.map { [$0.standardErrorLine] } ?? []
    }

    /// Runs the one prompt: the text by the §5.5 table, and the
    /// answer to `writer` chunk by chunk as it arrives (§5.6).
    ///
    /// stdout carries the answer bytes and nothing else. Not a
    /// session id, not a token count, not a stop reason: those are
    /// stderr's, and they arrive with their own cards.
    ///
    /// - Parameters:
    ///   - environment: The environment the home of the stack is read
    ///     from (``AgentComposition/home(environment:)``), and the
    ///     composition reads the model switch from.
    ///   - writer: The writer the answer goes to. `run()` gives the
    ///     one over standard output; a test gives one over a pipe.
    ///   - events: The writer the session event lines go to (§5.7).
    ///     `run()` gives the one over standard error, at the verbosity
    ///     the flags select; the default writes nothing.
    ///   - install: How the composition window and the prompt get their
    ///     `Ctrl-C` watch. `run()` gives the real `SIGINT` watch; the
    ///     default watches nothing, so no suite arms a process-wide
    ///     signal. The two windows are armed one after the other and
    ///     never overlap.
    ///   - terminate: How the composition window and the prompt get
    ///     their `SIGTERM` watch, on the same terms as `install`.
    ///     `run()` gives the real `SIGTERM` watch; the default watches
    ///     nothing.
    ///   - progress: The reporter the download bar draws through
    ///     (§5.7). `run()` gives the one over standard error; the
    ///     default draws nothing, so no suite draws to the process
    ///     standard error. The out-of-process mode ignores it: the
    ///     child composes its own agent, and this process holds no
    ///     progress object to read.
    ///   - abandon: What gets an agent whose composition a signal stopped
    ///     as it succeeded. `run()` keeps it for the process end; the
    ///     default shuts it down. The out-of-process mode composes no
    ///     agent.
    ///   - end: How the run ends after its prompt. `run()` gives the
    ///     process end; the default shuts the agent down. The
    ///     out-of-process mode ignores it.
    /// - Returns: The stop reason of the prompt.
    /// - Throws: `ValidationError` for the terminal row of the §5.5
    ///   table, ``TerminationHandler/signalEnd`` when a `SIGTERM`
    ///   stopped the run, and whatever the composition, the prompt or
    ///   the writer throws.
    func perform(
      environment: [String: String],
      into writer: AnswerWriter,
      reporting events: EventLineWriter = .silent,
      drawing progress: ProgressReporter = .silent,
      interruptedBy install: InterruptHandler.Installer = InterruptHandler.unwatched,
      terminatedBy terminate: TerminationHandler.Installer = TerminationHandler.unwatched,
      abandoning abandon: @escaping @Sendable (AgentComposition.Composed) async -> Void = {
        await $0.shutdownAfterConnectionTeardown()
      },
      endingWith end: @escaping RunPrompt.Ending = RunPrompt.shutDownTheAgent
    ) async throws -> RunPromptResult {
      guard outOfProcess else {
        // The progress object is made HERE, before the composition:
        // the whole resolution stands inside the construction of
        // the agent, so nothing can observe it after the
        // composition returns. The same object goes to the
        // composition and to the reporter, and the reporter reads
        // it while the composition awaits (§5.7).
        let resolution = await ResolutionProgress()
        return try await perform(
          environment: environment, into: writer, reporting: events,
          interruptedBy: install, terminatedBy: terminate, abandoning: abandon, endingWith: end,
          composedBy: {
            try await progress.report(on: resolution) {
              try await compose(environment: environment, reporting: resolution)
            }
          })
      }
      return try await performOutOfProcess(
        environment: environment, into: writer, reporting: events, interruptedBy: install,
        terminatedBy: terminate)
    }

    /// Runs the one prompt over a second copy of this binary, started in
    /// `acp` mode and spoken to over its stdio (§5.4).
    ///
    /// This process composes NO agent: the child composes its own, from
    /// the environment it gets and the working directory it inherits. So
    /// the model is loaded one time and in one place.
    ///
    /// - Parameters:
    ///   - environment: The environment of the child, with the home
    ///     variable of `--home` when it was given.
    ///   - writer: The writer the answer goes to.
    ///   - events: The writer the session event lines go to (§5.7).
    ///   - install: How the two windows of §5.9 get their `Ctrl-C`
    ///     watch.
    ///   - terminate: How the two windows get their `SIGTERM` watch.
    /// - Returns: The stop reason of the prompt.
    /// - Throws: `ValidationError` for the terminal row of the §5.5
    ///   table, ``OwnExecutableUnknownError`` when this binary cannot be
    ///   named, ``TerminationHandler/signalEnd`` when a `SIGTERM` stopped
    ///   the run, and whatever the spawn, the prompt or the writer throws.
    func performOutOfProcess(
      environment: [String: String],
      into writer: AnswerWriter,
      reporting events: EventLineWriter,
      interruptedBy install: InterruptHandler.Installer,
      terminatedBy terminate: TerminationHandler.Installer
    ) async throws -> RunPromptResult {
      let text = try promptSource.text()
      return try await OutOfProcessPrompt.answer(
        command: try OutOfProcessPrompt.ownExecutablePath(), environment: environment,
        in: session, prompt: text, into: writer,
        reporting: events, interruptedBy: install, terminatedBy: terminate)
    }

    /// Runs the one prompt over a supplied composition.
    ///
    /// The composition is a parameter for the same reason the watch is:
    /// `run()` gives the real one, and a test gives one it can hold open
    /// long enough for a scripted `Ctrl-C` to reach it.
    ///
    /// - Parameters:
    ///   - environment: The environment the run reads.
    ///   - writer: The writer the answer goes to.
    ///   - events: The writer the session event lines go to (§5.7).
    ///   - install: How the composition window and the prompt get their
    ///     `Ctrl-C` watch.
    ///   - terminate: How the composition window and the prompt get their
    ///     `SIGTERM` watch. The default watches nothing.
    ///   - abandon: What gets an agent whose composition a signal stopped
    ///     as it succeeded. The default shuts it down.
    ///   - end: How the run ends after its prompt. The default shuts the
    ///     agent down.
    ///   - compose: The composition work to run under the first watch.
    /// - Returns: The stop reason of the prompt, or the `cancelled` stop
    ///   reason when the first `Ctrl-C` stopped the composition.
    /// - Throws: `ValidationError` for the terminal row of the §5.5
    ///   table, ``TerminationHandler/signalEnd`` when a `SIGTERM` stopped
    ///   the composition or the prompt, and whatever the composition, the
    ///   prompt or the writer throws.
    func perform(
      environment: [String: String],
      into writer: AnswerWriter,
      reporting events: EventLineWriter = .silent,
      interruptedBy install: InterruptHandler.Installer,
      terminatedBy terminate: TerminationHandler.Installer = TerminationHandler.unwatched,
      abandoning abandon: @escaping @Sendable (AgentComposition.Composed) async -> Void = {
        await $0.shutdownAfterConnectionTeardown()
      },
      endingWith end: @escaping RunPrompt.Ending = RunPrompt.shutDownTheAgent,
      composedBy compose: @escaping @Sendable () async throws -> AgentComposition.Composed
    ) async throws -> RunPromptResult {
      let text = try promptSource.text()
      let composed: AgentComposition.Composed
      do {
        composed = try await InterruptibleComposition.run(
          interruptedBy: install, terminatedBy: terminate, abandoning: abandon, compose)
      } catch is CompositionInterrupted {
        // The wire never opened, so there is no `session/cancel` to
        // send and no answer text to keep. The run reports the
        // `cancelled` stop reason, and `run()` changes that into exit 4
        // (§5.8, §5.9).
        return RunPromptResult(stopReason: .cancelled)
      }
      return try await RunPrompt.answer(
        of: composed, in: session, prompt: text, into: writer,
        reporting: events, interruptedBy: install, terminatedBy: terminate, endingWith: end)
    }

    /// Composes the agent of this run — the first of the two loads of
    /// §5.10.
    ///
    /// `--cwd` selects WHICH dotfolder stack the loader reads, so it
    /// is applied here, before the configuration load. A run with
    /// `--resume` carries no `--cwd`, so it composes over the process
    /// working directory; the resumed session takes its own layer
    /// from the recorded directory, at `session/load`.
    ///
    /// - Parameters:
    ///   - environment: The environment the home of the stack is read
    ///     from (``AgentComposition/home(environment:)``), and the
    ///     composition reads the model switch from.
    ///   - progress: The progress object the resolution reports into,
    ///     or `nil` for a fresh unobserved one.
    /// - Returns: The composition.
    /// - Throws: Whatever
    ///   ``AgentComposition/compose(workingDirectory:environment:reporting:)``
    ///   throws.
    func compose(
      environment: [String: String], reporting progress: ResolutionProgress? = nil
    ) async throws -> AgentComposition.Composed {
      try await AgentComposition.compose(
        workingDirectory: workingDirectoryOptions.directoryURL,
        environment: environment,
        reporting: progress)
    }

    /// The session the prompt runs in: the recorded one when `--resume`
    /// names it, and otherwise a fresh session in `--cwd`.
    var session: RunSession {
      guard let resumeSessionId else {
        return .new(workingDirectory: workingDirectoryOptions.directoryURL)
      }
      return .resumed(SessionId(rawValue: resumeSessionId))
    }

    /// Where this run takes its prompt from: the §5.5 table, over the
    /// process's own stdin.
    var promptSource: PromptSource {
      PromptSource(argument: prompt)
    }
  }
}
