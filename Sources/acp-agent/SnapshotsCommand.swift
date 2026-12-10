import ArgumentParser
import Foundation
import FoundationModelsACPAgent

extension AcpAgentCommand {
  /// `acp-agent snapshots`: list and remove the snapshot folders.
  ///
  /// The agent keeps the shadow folder of each snapshot session key after
  /// the session ends, and no sweep at start removes a folder: many
  /// sessions can work in one folder at the same time, and a sweep can
  /// remove the snapshots of a session that another process runs. The user
  /// lists the folders with `list` and removes the ones that they select
  /// with `remove`. The library ``SnapshotInventory`` does the work, thus a
  /// test or another host uses it with no CLI.
  struct Snapshots: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "snapshots",
      abstract: "List and remove the snapshot folders.",
      subcommands: [List.self, Remove.self])

    /// The inventory of the CLI: the snapshots in the hooks folder of the
    /// home of the CLI (``AgentHome/hooksDirectory``), and the project
    /// registry and the project settings of the layers of the same home,
    /// as `acp-agent acp` reads them.
    ///
    /// - Parameter environment: The environment that the home of the CLI
    ///   is read from (``AgentComposition/home(environment:)``).
    /// - Returns: The inventory. The call reads no file.
    /// - Throws: `DotfolderNameError` when the dotfolder name is refused.
    static func makeInventory(environment: [String: String]) throws -> SnapshotInventory {
      let folders = try AgentComposition.settingsFolders(environment: environment)
      return SnapshotInventory(
        hooksDataDirectory: folders.home.hooksDirectory,
        settingsStore: SettingsStore(settingsFolders: folders))
    }

    /// `snapshots list`: one line for each snapshot folder, or one JSON
    /// array with `--json`.
    struct List: AsyncParsableCommand {
      static let configuration = CommandConfiguration(
        commandName: "list",
        abstract: "List each snapshot folder.",
        discussion: """
          Each line has the session key, the number of checkpoints, the time of \
          the last checkpoint, recorded or unrecorded, and the working directory, \
          separated by tabs. A dash is in place of a value that the folder does \
          not have. The key is the key of a working directory, which each session \
          in that directory shares. "recorded" tells that the recording root of a \
          registered project has a session folder, with its index.md, for a session \
          in that directory; --json also gives the id of each such session. A \
          warning goes to stderr.
          """)

      /// The separator between the fields of a line.
      private static let fieldSeparator = "\t"

      /// The text in place of a value that the folder does not have.
      private static let missingValue = "-"

      /// Whether the listing goes to stdout as JSON in place of lines.
      @Flag(
        name: .customLong("json"),
        help: "Write the listing to stdout as one JSON array.")
      var asJSON = false

      /// The `--home` option, which roots the user layer.
      @OptionGroup var homeOptions: HomeOptions

      mutating func run() async throws {
        try await report(
          environment: homeOptions.environment(over: ProcessInfo.processInfo.environment)
        )
        .write()
      }

      /// Reads the inventory and builds the report: the listing on
      /// stdout, and each warning on stderr.
      ///
      /// - Parameter environment: The environment that the inventory
      ///   reads the folders from.
      /// - Returns: The report.
      /// - Throws: `DotfolderNameError`, the read error of the snapshot
      ///   directory, or the encoding error.
      func report(environment: [String: String]) async throws -> CommandReport {
        let listing = try await Snapshots.makeInventory(environment: environment).list()
        return CommandReport(
          standardOutput: asJSON
            ? try JSONDocument.text(of: listing.entries) : Self.lines(of: listing.entries),
          standardErrorLines: listing.warnings.map(\.description))
      }

      /// The text listing: one newline-terminated line for each entry.
      ///
      /// - Parameter entries: The entries of the inventory.
      /// - Returns: The lines, or the empty text for no entry.
      private static func lines(of entries: [SnapshotInventoryEntry]) -> String {
        entries.map { line(of: $0) + "\n" }.joined()
      }

      /// The line of one entry: its fields, separated by tabs. `remove`
      /// shows the same line for each key before it removes the key.
      ///
      /// - Parameter entry: The entry.
      /// - Returns: The line, with no newline.
      static func line(of entry: SnapshotInventoryEntry) -> String {
        [
          entry.sessionKey,
          entry.checkpointCount.map(String.init) ?? missingValue,
          entry.lastCheckpointDate.map { $0.formatted(.iso8601) } ?? missingValue,
          entry.recordedState.rawValue,
          entry.workingDirectory ?? missingValue,
        ].joined(separator: fieldSeparator)
      }
    }

    /// `snapshots remove`: remove the named keys, or each unrecorded key.
    struct Remove: AsyncParsableCommand {
      static let configuration = CommandConfiguration(
        commandName: "remove",
        abstract: "Remove snapshot folders.",
        discussion: """
          Give one or more session keys, or --unrecorded for each key that has no \
          session folder, with its index.md, in the recording root of a registered \
          project. Before it removes a key, the command writes the line of each \
          selected key, as `list` writes it, to stderr, and asks for consent on the \
          terminal; --yes removes with no question. With no consent, or with no \
          terminal and no --yes, the command removes nothing, and the exit status \
          is 1. Each removed key goes to \
          stdout. A key with no snapshot folder, or a key whose remove fails, goes \
          to stderr; the command continues with the next key, and the exit status \
          is 1. The command cannot see a session that a running agent has open: \
          stop the agent of a key before you remove the key.
          """)

      /// The result of one `remove`: the report and the exit code.
      struct Outcome {
        /// The removed keys for stdout, and the errors and the
        /// warnings for stderr.
        let report: CommandReport

        /// ``AgentExitCode/success``, or ``AgentExitCode/error`` when
        /// a key was not removed or the command refused to remove.
        let exitCode: AgentExitCode
      }

      /// The usage error of a command with no key and no `--unrecorded`.
      private static let noSelectionMessage = "Give one or more session keys, or --unrecorded."

      /// The usage error of a command with keys and `--unrecorded`.
      private static let twoSelectionsMessage = "Give session keys or --unrecorded, not both."

      /// The text after the key on the stderr line of a key that has no
      /// snapshot folder.
      private static let noSnapshotFolderText = "no snapshot folder"

      /// The stderr line of a `--unrecorded` that removes nothing,
      /// because the recorded state of the keys is not known.
      private static let unknownStateRefusal =
        "The command removed no key: a recorded key can show as unrecorded."

      /// The stderr line of a remove that the person did not consent to.
      private static let noConsentRefusal =
        "The command removed no key: give --yes, or answer y to the question."

      /// The question of a remove on the terminal, on stderr.
      private static let question = "Remove these snapshot folders? [y/N] "

      /// The answers that give consent to the question, in lowercase.
      private static let consentingAnswers: Set<String> = ["y", "yes"]

      /// The keys to remove.
      @Argument(help: "The session keys of the snapshot folders to remove.")
      var sessionKeys: [String] = []

      /// Whether the command removes each unrecorded key.
      @Flag(
        name: .customLong("unrecorded"),
        help:
          "Remove each key that has no session folder in the recording root of a registered project."
      )
      var removesUnrecordedKeys = false

      /// Whether the command removes with no question.
      @Flag(name: .customLong("yes"), help: "Remove with no question.")
      var assumesYes = false

      /// The `--home` option, which roots the user layer.
      @OptionGroup var homeOptions: HomeOptions

      /// Refuses a command that selects no key, or that selects keys in
      /// two ways. ArgumentParser gives the refusal as a usage error,
      /// before the command removes a folder.
      ///
      /// - Throws: `ValidationError` for no selection or for two
      ///   selections.
      func validate() throws {
        let namesKeys = !sessionKeys.isEmpty
        guard namesKeys != removesUnrecordedKeys else {
          throw ValidationError(namesKeys ? Self.twoSelectionsMessage : Self.noSelectionMessage)
        }
      }

      mutating func run() async throws {
        let outcome = try await outcome(
          environment: homeOptions.environment(over: ProcessInfo.processInfo.environment),
          show: { $0.write() }, ask: Self.askOnTerminal)
        outcome.report.write()
        guard outcome.exitCode == .success else {
          throw outcome.exitCode.parserError
        }
      }

      /// Asks the person on the terminal for consent to the remove.
      ///
      /// - Returns: `true` when the answer is in ``consentingAnswers``, and
      ///   `false` when the standard input is not a terminal: then no person
      ///   can answer.
      private static func askOnTerminal() -> Bool {
        guard isatty(STDIN_FILENO) == 1 else { return false }
        FileHandle.standardError.write(Data(question.utf8))
        let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return consentingAnswers.contains(answer)
      }

      /// Shows the plan of the remove, gets consent, removes the selected
      /// keys and builds the outcome (card ^618h1fj).
      ///
      /// The command reads the inventory first. With `--unrecorded`, when a
      /// warning makes the recorded state unknown, the command removes
      /// nothing, because a recorded key can show as unrecorded. Else it
      /// shows the plan: each warning of the read and the line of each
      /// selected key that has a snapshot folder (``List/line(of:)``), on
      /// stderr. When the plan has a line and the command has no `--yes`,
      /// it removes only after `ask` gives consent.
      ///
      /// - Parameters:
      ///   - environment: The environment that the inventory reads the
      ///     folders from.
      ///   - show: Writes the plan before the question.
      ///   - ask: Asks the person, and gives `true` for consent.
      /// - Returns: The outcome.
      /// - Throws: `DotfolderNameError`, or the read error of the
      ///   snapshot directory.
      func outcome(
        environment: [String: String], show: (CommandReport) -> Void, ask: () -> Bool
      ) async throws -> Outcome {
        let inventory = try Snapshots.makeInventory(environment: environment)
        let listing = try await inventory.list()
        let warnings = listing.warnings.map(\.description)
        if removesUnrecordedKeys && !listing.isRecordedStateKnown {
          return Self.refusal(warnings + [Self.unknownStateRefusal])
        }
        let selectedKeys = removesUnrecordedKeys ? listing.unrecordedKeys : sessionKeys
        let planLines = Self.planLines(of: selectedKeys, in: listing)
        show(CommandReport(standardOutput: "", standardErrorLines: warnings + planLines))
        guard planLines.isEmpty || assumesYes || ask() else {
          return Self.refusal([Self.noConsentRefusal])
        }
        return Self.outcome(of: try await inventory.remove(sessionKeys: selectedKeys))
      }

      /// The line of each selected key that has a snapshot folder, in the
      /// order of the selection. A key with no snapshot folder has no line.
      ///
      /// - Parameters:
      ///   - sessionKeys: The selected keys.
      ///   - listing: The listing of the inventory.
      /// - Returns: The lines.
      private static func planLines(
        of sessionKeys: [String], in listing: SnapshotInventoryListing
      ) -> [String] {
        let entries = Dictionary(
          listing.entries.map { ($0.sessionKey, $0) }, uniquingKeysWith: { first, _ in first })
        return sessionKeys.compactMap { entries[$0].map(List.line(of:)) }
      }

      /// The outcome of a command that removed nothing.
      ///
      /// - Parameter errorLines: The lines for stderr.
      /// - Returns: The outcome, with the exit code 1.
      private static func refusal(_ errorLines: [String]) -> Outcome {
        Outcome(
          report: CommandReport(standardOutput: "", standardErrorLines: errorLines),
          exitCode: .error)
      }

      /// The outcome of the removes: each removed key on stdout; each key
      /// with no snapshot folder and each failed key on stderr; and the
      /// exit code 1 when a key was not removed. The plan showed the
      /// warnings of the inventory read before.
      ///
      /// - Parameter removals: The outcome of each key, in order.
      /// - Returns: The outcome.
      private static func outcome(of removals: [SnapshotRemovalOutcome]) -> Outcome {
        let removedKeys = removals.compactMap(removedKey(of:))
        let errorLines = removals.compactMap(errorLine(of:))
        return Outcome(
          report: CommandReport(
            standardOutput: removedKeys.map { $0 + "\n" }.joined(),
            standardErrorLines: errorLines),
          exitCode: errorLines.isEmpty ? .success : .error)
      }

      /// The key of a remove that succeeded.
      ///
      /// - Parameter removal: The outcome of one key.
      /// - Returns: The key, or `nil` when the key was not removed.
      private static func removedKey(of removal: SnapshotRemovalOutcome) -> String? {
        switch removal {
        case .removed(let sessionKey): sessionKey
        case .noSnapshotFolder, .failed: nil
        }
      }

      /// The stderr line of a key that was not removed.
      ///
      /// - Parameter removal: The outcome of one key.
      /// - Returns: The line, or `nil` when the key was removed.
      private static func errorLine(of removal: SnapshotRemovalOutcome) -> String? {
        switch removal {
        case .removed: nil
        case .noSnapshotFolder(let sessionKey): "\(sessionKey): \(noSnapshotFolderText)"
        case .failed(let sessionKey, let errorCase):
          "The remove of the key \(sessionKey) failed (\(errorCase))."
        }
      }
    }
  }
}
