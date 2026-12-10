import Foundation
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import Testing

@testable import FoundationModelsACPAgent
@testable import acp_agent

/// `acp-agent secrets confirm <key path>` (card ^m9df7c5): after a hand
/// edit, a person at a terminal ties the secret of an entry to its address
/// of now. The command refuses when the process has no person terminal.
@Suite struct SecretAddressConfirmationTests {
  /// A terminal whose refusal and answer the test gives.
  private struct ScriptedTerminal: PersonTerminal {
    /// The reason of a refusal, or `nil` for a person terminal.
    let reason: String?

    /// The answer of the person, or `nil` for no line.
    let answer: String?

    func refusal() -> String? { reason }

    func ask(_ question: String) -> String? { answer }
  }

  /// The reason of a process with no terminal.
  private static let noTerminalReason = "its input and its output must be a terminal"

  /// A process with no terminal.
  private static let noTerminal = ScriptedTerminal(reason: noTerminalReason, answer: nil)

  /// The key path of the server of the tests.
  private static let keyPath = "tools.mcp.github"

  /// The own item of the header of the server.
  private static let headerItem = SecretItemName.mcpServer("github", .header("Authorization"))

  /// The `config.yaml` of the user level with the server at an url.
  ///
  /// - Parameter url: The url of the server.
  /// - Returns: The text.
  private static func serverYAML(url: String) -> String {
    """
    tools:
      mcp:
        - name: github
          url: \(url)
          headers:
            Authorization: keychain:\(headerItem)
    """
  }

  /// A settings fixture whose user server was loaded one time at its first
  /// url, and then got a second url by a hand edit.
  ///
  /// - Parameter label: The label of the folders.
  /// - Returns: The fixture.
  private static func handEditedFixture(label: String) throws -> SettingsGraphFixture {
    let fixture = try SettingsGraphFixture(
      label: "confirm-\(label)", secrets: [headerItem: "ghp-token-0c4e"])
    let file = try fixture.userRoot.appendingPathComponent(ConfigurationLoader.configFileName)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try serverYAML(url: "https://first.example.test/mcp").write(
      to: file, atomically: true, encoding: .utf8)
    _ = try loader(of: fixture).load()
    try serverYAML(url: "https://second.example.test/mcp").write(
      to: file, atomically: true, encoding: .utf8)
    return fixture
  }

  /// The loader of the first folder of a fixture.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: The loader.
  private static func loader(of fixture: SettingsGraphFixture) -> ConfigurationLoader {
    fixture.store.makeConfigurationLoader(workingDirectory: fixture.firstDirectory)
  }

  /// Tells if the load of a fixture has the server.
  ///
  /// - Parameter fixture: The fixture.
  /// - Returns: `true` when the server connects.
  private static func loadsTheServer(_ fixture: SettingsGraphFixture) throws -> Bool {
    switch try loader(of: fixture).load().configuration.tools.mcp {
    case .enabled(let servers): servers.contains { $0.name == "github" }
    case .disabled: false
    }
  }

  /// With no person terminal the confirmation is refused.
  @Test func aConfirmationWithNoTerminalIsRefused() throws {
    let fixture = try Self.handEditedFixture(label: "no-terminal")

    #expect(throws: SecretAddressConfirmationError.noPersonTerminal(reason: Self.noTerminalReason)) {
      try SecretAddressConfirmation(loader: Self.loader(of: fixture), terminal: Self.noTerminal)
        .confirm(keyPath: Self.keyPath)
    }
  }

  /// A refused confirmation records nothing: the server still does not
  /// connect.
  @Test func aRefusedConfirmationRecordsNothing() throws {
    let fixture = try Self.handEditedFixture(label: "refused")
    _ = try? SecretAddressConfirmation(loader: Self.loader(of: fixture), terminal: Self.noTerminal)
      .confirm(keyPath: Self.keyPath)

    #expect(try !Self.loadsTheServer(fixture))
  }

  /// A `yes` records the address of now: the server connects.
  @Test func aYesRecordsTheAddressOfNow() throws {
    let fixture = try Self.handEditedFixture(label: "yes")

    _ = try SecretAddressConfirmation(
      loader: Self.loader(of: fixture), terminal: ScriptedTerminal(reason: nil, answer: "yes")
    ).confirm(keyPath: Self.keyPath)

    #expect(try Self.loadsTheServer(fixture))
  }

  /// An answer that is not `yes` records nothing.
  @Test func anotherAnswerIsNotAConfirmation() throws {
    let fixture = try Self.handEditedFixture(label: "no")

    #expect(throws: SecretAddressConfirmationError.notConfirmed) {
      try SecretAddressConfirmation(
        loader: Self.loader(of: fixture), terminal: ScriptedTerminal(reason: nil, answer: "no")
      ).confirm(keyPath: Self.keyPath)
    }
  }

  /// A key path of no entry with a secret is refused, with the list of the
  /// entries.
  @Test func anUnknownKeyPathIsRefused() throws {
    let fixture = try Self.handEditedFixture(label: "unknown")

    #expect(
      throws: SecretAddressConfirmationError.unknownEntry(
        keyPath: "tools.mcp.other", known: [Self.keyPath])
    ) {
      try SecretAddressConfirmation(
        loader: Self.loader(of: fixture), terminal: ScriptedTerminal(reason: nil, answer: "yes")
      ).confirm(keyPath: "tools.mcp.other")
    }
  }

  /// The command with no terminal exits with an error and writes the
  /// reason to stderr.
  @Test func theCommandWithNoTerminalExitsWithAnError() throws {
    let fixture = ConfigCommandFixture(label: "SecretAddressConfirmationTests-command")
    try fixture.writeUserConfig(Self.serverYAML(url: "https://first.example.test/mcp"))
    let command = try AcpAgentCommand.Secrets.Confirm.parse([
      Self.keyPath, "--cwd", fixture.workspace.path,
    ])

    let outcome = try command.outcome(environment: fixture.environment, terminal: Self.noTerminal)

    #expect(outcome.exitCode == .error)
  }

  /// The question names the key path, the level and the address of now.
  @Test func theQuestionNamesTheEntryAndItsAddress() {
    let entry = SecretAddressEntry(
      scope: .user, keyPath: Self.keyPath, kind: .mcpServer, name: "github",
      address: SecretAddress(text: "https://second.example.test/mcp", facts: [:]))

    #expect(
      SecretAddressConfirmation.question(of: entry)
        == "The entry tools.mcp.github of the user level has the address "
        + "https://second.example.test/mcp.\nType yes to tie its secret to this address: ")
  }
}
