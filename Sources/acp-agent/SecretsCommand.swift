import ArgumentParser
import Foundation
import FoundationModelsACPAgent

extension AcpAgentCommand {
  /// `acp-agent secrets`: the secrets of the configuration (card ^m9df7c5).
  /// Its one subcommand, `confirm`, ties the secret of an entry to the
  /// address that the entry has now.
  struct Secrets: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "secrets",
      abstract: "Tie the secrets of the configuration to their addresses.",
      subcommands: [Confirm.self])

    /// `acp-agent secrets confirm <key path>`: after a hand edit of
    /// `config.yaml`, an entry whose address changed gets no secret. The
    /// command shows the key path and the address of the entry now, asks
    /// the person at the terminal for `yes`, and then records the address
    /// (``SecretAddressConfirmation``). It refuses when its input or its
    /// output is not a terminal.
    struct Confirm: ParsableCommand {
      static let configuration = CommandConfiguration(
        commandName: "confirm",
        abstract: "Tie the secret of one entry to the address that it has now.",
        discussion: """
          Give the key path of the entry, for example tools.mcp.github, \
          tools.web.apiKeys.tavily or cluster. The command shows the address of \
          the entry and asks for yes in the terminal. It refuses when its input or \
          its output is not a terminal.
          """)

      /// The result of one confirmation: the report and the exit code.
      struct Outcome {
        /// The recorded entry for stdout, or the refusal for stderr.
        let report: CommandReport

        /// ``AgentExitCode/success``, or ``AgentExitCode/error`` when the
        /// command recorded no address.
        let exitCode: AgentExitCode
      }

      /// The key path of the entry.
      @Argument(help: "The key path of the entry, for example tools.mcp.github.")
      var keyPath: String

      /// The `--cwd` option (§5.10): the folder of a project entry.
      @OptionGroup var workingDirectoryOptions: WorkingDirectoryOptions

      /// The `--home` option, which roots the user layer.
      @OptionGroup var homeOptions: HomeOptions

      mutating func run() throws {
        let outcome = try outcome(
          environment: homeOptions.environment(over: ProcessInfo.processInfo.environment),
          terminal: SystemPersonTerminal())
        outcome.report.write()
        guard outcome.exitCode == .success else {
          throw outcome.exitCode.parserError
        }
      }

      /// Runs the confirmation and builds the outcome: the recorded entry on
      /// stdout, or the reason of a refusal on stderr with the exit code
      /// ``AgentExitCode/error``.
      ///
      /// - Parameters:
      ///   - environment: The environment the home of the stack is read
      ///     from (``AgentComposition/home(environment:)``).
      ///   - terminal: The terminal that asks the person.
      /// - Returns: The outcome.
      /// - Throws: `DotfolderNameError` when the dotfolder name is refused;
      ///   what the loader throws for a layer that cannot be read.
      func outcome(environment: [String: String], terminal: any PersonTerminal) throws -> Outcome {
        let loader = try AgentComposition.makeConfigurationLoader(
          workingDirectory: workingDirectoryOptions.directoryURL, environment: environment,
          fallbackProfileName: DefaultProfiles.defaultName)
        do {
          let entry = try SecretAddressConfirmation(loader: loader, terminal: terminal)
            .confirm(keyPath: keyPath)
          return Outcome(
            report: CommandReport(
              standardOutput: "Recorded: \(entry.line)\n", standardErrorLines: []),
            exitCode: .success)
        } catch let refusal as SecretAddressConfirmationError {
          return Outcome(
            report: CommandReport(standardOutput: "", standardErrorLines: [refusal.description]),
            exitCode: .error)
        }
      }
    }
  }
}
