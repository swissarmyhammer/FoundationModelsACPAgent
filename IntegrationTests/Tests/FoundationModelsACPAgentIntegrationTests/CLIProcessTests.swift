import Foundation
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

// MARK: - Tier 3: the process contract of the agent CLI (cli-plan.md §5)
//
// The suite that runs the built `acp-agent` as a subprocess and reads what
// the process itself did: the exit code, and which stream carried the
// text. The in-process parse suite proves the mapping; this one proves
// the process honors it across a real boundary.
//
// It carries no gate. The package boundary is the selection: the root
// `swift test` never sees this target, and
// `swift test --package-path IntegrationTests` runs it.
//
// No case composes an agent, so no case loads a model or reaches the
// network.

/// The exit code of a usage error (cli-plan.md §5.8).
private let usageExitCode: Int32 = 2

/// The exit code of a `doctor` run whose worst check is a warning
/// (cli-plan.md §5.12, `AgentExitCode.doctorWarnings`).
private let doctorWarningsExitCode: Int32 = 5

/// The process contract of `--help`, `--version`, a usage error and
/// `doctor`.
struct CLIProcessTests {
  // MARK: - Constants

  /// The heading the help text carries.
  private static let usageHeading = "USAGE"

  /// The text `doctor` writes for a `profile:` that names no profile file
  /// of any layer (^eq7gjw2).
  private static let unknownProfileMarker = "no profile is named \"no-such-profile\""

  /// The `doctor` subcommand (cli-plan.md §5.12).
  private static let doctorSubcommand = "doctor"

  /// A user-layer `config.yaml` whose `profile:` names no profile file of
  /// any layer (^eq7gjw2). The load of the configuration fails, and the
  /// configuration check of `doctor` reports the error, which names the
  /// profiles. That failure is deterministic with no model, so it is the
  /// one `doctor` exit this suite can assert.
  private static let unknownProfileYAML = """
    profile: no-such-profile
    """

  /// The line of the environment tool that `config show --source` writes when no
  /// layer sets the tool. The git tools have no section: they are always on.
  private static let builtinToolLine = "  environment:  # builtin"

  /// The number of rows `config path` writes: builtin, user and project.
  private static let layerRowCount = 3

  /// The mark `config path` writes after a layer path that is on disk.
  private static let existsMark = "exists"

  // MARK: - The subprocess driver

  /// Runs the built `acp-agent` with `arguments` in fresh directories,
  /// through the shared driver
  /// ``BuiltExecutableRun/runAgent(arguments:label:configHome:environment:)``.
  ///
  /// - Parameters:
  ///   - arguments: The command-line arguments for `acp-agent`.
  ///   - configHome: The injected `XDG_CONFIG_HOME` root. The default
  ///     makes a fresh, empty directory.
  ///   - environment: The extra environment pairs. The default injects
  ///     none.
  /// - Returns: The finished run.
  /// - Throws: The locator or spawn error.
  private static func runAgentCLI(
    arguments: [String], configHome: URL? = nil, environment: [String: String] = [:]
  ) async throws -> BuiltExecutableRun {
    try await BuiltExecutableRun.runAgent(
      arguments: arguments, label: "CLIProcess", configHome: configHome,
      environment: environment)
  }

  // MARK: - The contract

  /// `--help` prints the usage to stdout, writes nothing to stderr, and
  /// exits 0 (§5.3, §5.6).
  @Test func helpWritesTheUsageToStdoutAndExitsZero() async throws {
    let run = try await Self.runAgentCLI(arguments: ["--help"])

    #expect(run.exitCode == 0, "stderr: \(run.standardError)")
    #expect(run.standardOutput.contains(Self.usageHeading), "stdout: \(run.standardOutput)")
    #expect(run.standardError.isEmpty, "stderr: \(run.standardError)")
  }

  /// `--version` prints the agent's build version to stdout, and exits
  /// 0 (§5.3, §5.6).
  @Test func versionWritesTheBuildVersionToStdoutAndExitsZero() async throws {
    let run = try await Self.runAgentCLI(arguments: ["--version"])

    #expect(run.exitCode == 0, "stderr: \(run.standardError)")
    #expect(
      run.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        == RoutedACPAgent.buildVersion)
    #expect(run.standardError.isEmpty, "stderr: \(run.standardError)")
  }

  /// An unknown option exits 2 with the usage error on stderr, and
  /// writes nothing to stdout (§5.8).
  @Test func anUnknownOptionExitsTwoWithTheErrorOnStderr() async throws {
    let run = try await Self.runAgentCLI(arguments: ["--no-such-option"])

    #expect(run.exitCode == usageExitCode, "stderr: \(run.standardError)")
    #expect(!run.standardError.isEmpty, "the usage error is missing from stderr")
    #expect(run.standardOutput.isEmpty, "a usage error wrote to stdout: \(run.standardOutput)")
  }

  /// `doctor` finds the profile that no layer has, exits with the warnings
  /// code, and states the warning on stderr, with nothing on stdout
  /// (cli-plan.md §5.12). An unknown profile name is a warning, and the
  /// agent uses the fallback profile (^sc4qx6z).
  @Test func anUnknownProfileMakesDoctorExitWithWarningsAndTheWarningOnStderr() async throws {
    let configHome = makeResolvedDirectory(label: "CLIProcess-config")
    try TierThreeFixture.writeUserConfig(under: configHome, yaml: Self.unknownProfileYAML)

    let run = try await Self.runAgentCLI(
      arguments: [Self.doctorSubcommand], configHome: configHome)

    #expect(run.exitCode == doctorWarningsExitCode, "stderr: \(run.standardError)")
    #expect(
      run.standardError.contains(Self.unknownProfileMarker),
      "stderr: \(run.standardError)")
    #expect(run.standardOutput.isEmpty, "doctor wrote to stdout: \(run.standardOutput)")
  }

  // MARK: - The config reports (cli-plan.md §5.11)

  /// `config show` writes the merged configuration to stdout, nothing
  /// to stderr, and exits 0.
  @Test func configShowWritesTheConfigurationToStdoutAndExitsZero() async throws {
    let run = try await Self.runAgentCLI(arguments: ["config", "show"])

    #expect(run.exitCode == 0, "stderr: \(run.standardError)")
    #expect(run.standardOutput.contains("profile:"), "stdout: \(run.standardOutput)")
    #expect(run.standardError.isEmpty, "stderr: \(run.standardError)")
  }

  /// The built binary reads the builtin configuration file from the
  /// resource bundle of the library: `config show --source` exits 0, and
  /// the environment tool reports the builtin layer. A binary that cannot find
  /// the file fails each load, thus the exit code is the proof.
  @Test func configShowReadsTheBuiltinFileFromTheResourceBundle() async throws {
    let run = try await Self.runAgentCLI(arguments: ["config", "show", "--source"])

    #expect(run.exitCode == 0, "stderr: \(run.standardError)")
    #expect(run.standardOutput.contains(Self.builtinToolLine), "stdout: \(run.standardOutput)")
    #expect(run.standardError.isEmpty, "stderr: \(run.standardError)")
  }

  /// `config path` writes the three layer rows to stdout, nothing to
  /// stderr, and exits 0. The builtin row names the builtin
  /// configuration file that the built binary finds in its resource
  /// bundle, and marks it `exists`.
  ///
  /// The run removes the offline defaults layer of `TierThreeFixture`, so
  /// it reads the layers of a stock install. `config path` starts no
  /// session, so the run fetches no skills marketplace.
  @Test func configPathWritesTheLayerRowsToStdoutAndExitsZero() async throws {
    let run = try await Self.runAgentCLI(
      arguments: ["config", "path"],
      environment: [
        TierThreeFixture.defaultsDirectoryVariable: TierThreeFixture.noDefaultsLayerValue
      ])

    #expect(run.exitCode == 0, "stderr: \(run.standardError)")
    let rows = run.standardOutput.split(separator: "\n")
    #expect(rows.count == Self.layerRowCount, "stdout: \(run.standardOutput)")
    let builtinRow = try #require(rows.first, "stdout: \(run.standardOutput)")
    #expect(builtinRow.hasPrefix("builtin"), "stdout: \(run.standardOutput)")
    #expect(
      builtinRow.contains("/" + BuiltinConfigurationFile.fileName + " "),
      "stdout: \(run.standardOutput)")
    #expect(builtinRow.hasSuffix(Self.existsMark), "stdout: \(run.standardOutput)")
    #expect(run.standardError.isEmpty, "stderr: \(run.standardError)")
  }
}
