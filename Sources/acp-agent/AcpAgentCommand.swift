import ArgumentParser
import Foundation
import FoundationModelsACPAgent
import protocol FoundationModelsDecision.DecisionModel

/// # The `acp-agent` CLI: the subcommand tree over this package.
///
/// One binary, every mode (cli-plan.md §4, §5.3): `run` runs one prompt
/// and prints the answer, `acp` serves ACP on stdin and stdout, and
/// `config`, `instructions` and `doctor` report on the configuration,
/// `profiles` lists, shows, saves and deletes the profile files, and
/// `snapshots` lists and removes the snapshot folders.
/// `run` is the default subcommand, so `acp-agent "write a haiku"` runs
/// a prompt, and `acp-agent run doctor` sends the prompt "doctor" instead
/// of running the check.
///
/// The parser is swift-argument-parser (§5.1): it gives `--help`,
/// `--version`, the tree and the usage errors. The one thing this type
/// adds is the exit code of a usage error, which ``AgentExitCode/usage``
/// fixes at 2 where the library would exit `EX_USAGE`.
///
/// stdout is data (§5.6): `--help` and `--version` write there, a usage
/// error writes to stderr, and each subcommand writes what its own
/// contract states.
///
/// The type stands in a library target, and the executable targets start it:
/// `acp-agent` through ``launch(modelChoice:stubRuleJudge:defaultProfileListing:)`` over the live
/// loader, and the test-only `acp-agent-stub` through the same call over the stub model. So the shipped
/// binary has no switch to a stub model.
public struct AcpAgentCommand: AsyncParsableCommand {
  /// Makes the root command, which the parser fills.
  public init() {}

  /// The name, the version and the subcommand tree of the CLI. `run` is the
  /// default subcommand.
  public static let configuration = CommandConfiguration(
    commandName: "acp-agent",
    abstract: "A headless coding agent over local models, and an ACP server.",
    version: AgentComposition.version,
    subcommands: [
      Run.self, Acp.self, Config.self, Instructions.self, Doctor.self, Profiles.self, Snapshots.self,
    ],
    defaultSubcommand: Run.self)

  /// How the process ends after `parseAsRoot` or `run()` throws: the
  /// exit code, and whether the message goes to stderr (a failure) or to
  /// stdout (`--help` and `--version`, which exit 0).
  struct ExitOutcome: Equatable {
    /// The process exit code.
    let code: Int32

    /// `true` when the message is an error and belongs on stderr;
    /// `false` when the message is the requested output, on stdout.
    let writesToStandardError: Bool

    /// The outcome of one row of the ``AgentExitCode`` table: its
    /// code, and stderr for every row but 0.
    ///
    /// - Parameter code: The row of the table.
    init(_ code: AgentExitCode) {
      self.init(code: code.rawValue, writesToStandardError: code != .success)
    }

    /// The outcome of a code the ArgumentParser library chose.
    ///
    /// - Parameters:
    ///   - code: The process exit code.
    ///   - writesToStandardError: Whether the message is an error.
    init(code: Int32, writesToStandardError: Bool) {
      self.code = code
      self.writesToStandardError = writesToStandardError
    }
  }

  /// Maps a thrown error to its exit outcome (cli-plan.md §5.8).
  ///
  /// Every code the CLI itself chooses is a row of ``AgentExitCode``,
  /// and a subcommand hands one over as a thrown `ExitCode`, which the
  /// library's `exitCode(for:)` gives back unchanged. The one code this
  /// mapping has to correct is ArgumentParser's own usage failure.
  ///
  /// - Parameter error: The error `parseAsRoot` or `run()` threw.
  /// - Returns: A usage error exits ``AgentExitCode/usage`` with its
  ///   message on stderr; a clean exit (`--help`, `--version`) exits 0
  ///   with its text on stdout; any other error keeps the library's
  ///   code, on stderr.
  static func exitOutcome(for error: any Error) -> ExitOutcome {
    let code = exitCode(for: error)
    guard code != .validationFailure else {
      return ExitOutcome(.usage)
    }
    return ExitOutcome(code: code.rawValue, writesToStandardError: !code.isSuccess)
  }

  /// The program entry: parse, run, and exit by ``exitOutcome(for:)``, with
  /// the model path of `modelChoice`.
  ///
  /// The library's own `main()` is not used because it exits a usage
  /// error with `EX_USAGE`. The help text, the version text and the
  /// error rendering stay the library's: ``exitAfterFailure(_:)`` writes
  /// `fullMessage(for:)`, and only the stream and the code are this
  /// type's.
  ///
  /// The step after the parse bootstraps the telemetry backend
  /// (``TelemetryBootstrap/bootstrap(telemetryFile:)``), before the process
  /// can write a log record: the parse writes none, and the `acp`
  /// `--telemetry-file` option must be known before the bootstrap. A parse
  /// failure, `--help` and `--version` exit with no bootstrap, because
  /// they write no log record. This is the only call site: the unit test
  /// target links this target, and a test process must not bootstrap
  /// logging.
  ///
  /// The step after the telemetry bootstrap sets the open file limit of the
  /// process (``ProcessDescriptorLimit/adjustForAgent()``), before a command
  /// opens a session or spawns a child. It comes after the telemetry
  /// bootstrap, so the record of the limit goes to that backend. This is the
  /// only call site of the CLI, for the same reason: a test process must not
  /// change its own limit.
  ///
  /// - Parameters:
  ///   - modelChoice: The model path the whole run builds its agent over,
  ///     bound as ``AgentComposition/modelChoice``.
  ///   - stubRuleJudge: The judge of the rules of a stub run, bound as
  ///     ``AgentComposition/stubRuleJudge``, or `nil` (the default) for the
  ///     decision slot. Only the test-only `acp-agent-stub` gives one. A live
  ///     run ignores it.
  ///   - defaultProfileListing: The read of the default profiles of the whole
  ///     run, bound as ``AgentComposition/defaultProfileListing``, or `nil`
  ///     (the default) for the listing of the production host.
  public static func launch(
    modelChoice: AgentModelChoice, stubRuleJudge: (any DecisionModel)? = nil,
    defaultProfileListing: (any DefaultProfileListing)? = nil
  ) async {
    await AgentComposition.$defaultProfileListing.withValue(defaultProfileListing) {
      await launch(over: modelChoice, stubRuleJudge: stubRuleJudge)
    }
  }

  /// The run of ``launch(modelChoice:stubRuleJudge:defaultProfileListing:)`` with its
  /// listing bound.
  ///
  /// - Parameters:
  ///   - modelChoice: The model path of the run.
  ///   - stubRuleJudge: The judge of the rules of a stub run, or `nil`.
  private static func launch(
    over modelChoice: AgentModelChoice, stubRuleJudge: (any DecisionModel)?
  ) async {
    await AgentComposition.$modelChoice.withValue(modelChoice) {
      await AgentComposition.$stubRuleJudge.withValue(stubRuleJudge) {
        await runCommandLine()
      }
    }
  }

  /// The steps of ``launch(modelChoice:stubRuleJudge:defaultProfileListing:)`` under its bound
  /// values.
  private static func runCommandLine() async {
    do {
      var command = try parseAsRoot()
      try TelemetryBootstrap.bootstrap(telemetryFile: (command as? Acp)?.telemetryFile)
      ProcessDescriptorLimit.adjustForAgent()
      if var asyncCommand = command as? any AsyncParsableCommand {
        try await asyncCommand.run()
      } else {
        try command.run()
      }
    } catch {
      exitAfterFailure(error)
    }
  }

  /// Exits the process for `error` by its ``exitOutcome(for:)``: the
  /// library's message on the stream the outcome names, then the
  /// outcome's code. An empty message writes nothing, as the library's
  /// `exit(withError:)` does.
  ///
  /// - Parameter error: The error `parseAsRoot` or `run()` threw.
  private static func exitAfterFailure(_ error: any Error) -> Never {
    let outcome = exitOutcome(for: error)
    let message = fullMessage(for: error)
    if !message.isEmpty {
      let stream: FileHandle = outcome.writesToStandardError ? .standardError : .standardOutput
      stream.write(Data((message + "\n").utf8))
    }
    Darwin.exit(outcome.code)
  }
}
