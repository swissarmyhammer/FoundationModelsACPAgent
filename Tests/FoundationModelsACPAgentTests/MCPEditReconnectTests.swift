import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsExtras
import FoundationModelsMultitool
import MCPTestServer
import Testing

@testable import FoundationModelsACPAgent

/// An edit of a server that runs in a session connects it again at once, and the new connect
/// gets a secret only through the guards of a load (card `^zwscner`).
///
/// The server is a small shell script that writes the value of its `TOKEN` variable to the file
/// that its first argument names, then runs the loopback `mcp-test-server`. Each connect thus
/// leaves one file with the secret that it got. The `TOKEN` variable is a `keychain:` reference.
/// A person adds the server, so the record of the addresses of the secrets holds its address.
@Suite(.closesHarnesses) struct MCPEditReconnectTests {
  /// The name of the server in the user list.
  private static let serverName = "edit_loopback"

  /// The own item of the `TOKEN` variable of the server.
  private static let item = SecretItemName.mcpServer(serverName, .env("TOKEN"))

  /// The value of the item.
  private static let token = "mcp-edit-reconnect-token-8b2"

  /// The person of the person edits.
  private static let person = GraphQLViewer(clientId: "app-of-the-user")

  /// The script of the server: it records `TOKEN`, then runs the command of its other arguments.
  private static let script = """
    #!/bin/sh
    printf '%s' "${TOKEN-}" > "$1"
    shift
    exec "$@"

    """

  /// The file mode of the script: the owner can read, write and run it.
  private static let scriptMode = 0o755

  /// An agent whose user list has the server, which a person added, and one session that runs.
  private struct Fixture {
    /// The agent and its close.
    let composed: ComposedAgent

    /// The folder of the script and of the record files.
    let folder: URL

    /// The record file of the first connect.
    var firstRecord: URL { folder.appendingPathComponent("first.txt") }

    /// Makes the agent, adds the server as a person, and opens one session.
    ///
    /// - Parameter label: The label of the folders of the test.
    /// - Throws: Whatever the agent, the registry or the session throws.
    init(label: String) async throws {
      folder = makeResolvedDirectory(label: "MCPEditReconnectTests-\(label)-server")
      let scriptFile = folder.appendingPathComponent("record-token.sh")
      try MCPEditReconnectTests.script.write(to: scriptFile, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: MCPEditReconnectTests.scriptMode], ofItemAtPath: scriptFile.path)
      composed = try await composeStubAgent(
        name: "MCPEditReconnectTests", label: "MCPEditReconnectTests-\(label)",
        secretStore: InMemoryWritableSecretStore([MCPEditReconnectTests.item: MCPEditReconnectTests.token]))
      let entry = MCPServerEntry(
        name: MCPEditReconnectTests.serverName,
        transport: .stdio(
          command: scriptFile.path, args: try MCPEditReconnectTests.args(recordingTo: firstRecord),
          env: ["TOKEN": "keychain:\(MCPEditReconnectTests.item)"]))
      let registry = composed.agent.mcpServerRegistry
      _ = try await SettingsPersonWrite.run(as: MCPEditReconnectTests.person) {
        try await registry.add(entry)
      }
      _ = try await composed.agent.initialize(AgentClientHarness.makeInitializeRequest())
      _ = try await composed.agent.newSession(
        AgentClientHarness.makeNewSessionRequest(
          cwd: makeResolvedDirectory(label: "MCPEditReconnectTests-\(label)-cwd")))
    }

    /// Changes the record file of the server, and waits until the new connect is ready.
    ///
    /// - Parameters:
    ///   - record: The record file of the new connect.
    ///   - asPerson: `true` for the edit of a person; `false` for an edit with no person, as a
    ///     model's edit.
    /// - Returns: The value of `TOKEN` that the new connect got.
    /// - Throws: Whatever the registry throws, or a read of the record.
    func edit(recordingTo record: URL, asPerson: Bool) async throws -> String {
      let registry = composed.agent.mcpServerRegistry
      let update = MCPServerUpdate(args: try MCPEditReconnectTests.args(recordingTo: record))
      let changes = composed.agent.mcpConnections.changes()
      if asPerson {
        _ = try await SettingsPersonWrite.run(as: MCPEditReconnectTests.person) {
          try await registry.update(named: MCPEditReconnectTests.serverName, with: update)
        }
      } else {
        _ = try await registry.update(named: MCPEditReconnectTests.serverName, with: update)
      }
      if !(await isReady(recordingTo: record)) {
        for await name in changes where name == MCPEditReconnectTests.serverName {
          if await isReady(recordingTo: record) { break }
        }
      }
      return try String(contentsOf: record, encoding: .utf8)
    }

    /// `true` when the server of the session is ready and its connect wrote `record`.
    ///
    /// - Parameter record: The record file of the connect.
    /// - Returns: `true` when the connect is ready.
    private func isReady(recordingTo record: URL) async -> Bool {
      let states = await composed.agent.mcpConnections.connections(of: MCPEditReconnectTests.serverName)
        .map(\.state)
      return states == [.ready] && FileManager.default.fileExists(atPath: record.path)
    }
  }

  /// The arguments of the script: the record file, then the loopback `mcp-test-server`.
  ///
  /// - Parameter record: The record file.
  /// - Returns: The arguments.
  /// - Throws: When the built `mcp-test-server` product is not found.
  private static func args(recordingTo record: URL) throws -> [String] {
    [
      record.path, try BuiltProductLocator.mcpTestServerURL().path, ServerMode.flagName,
      ServerMode.loopback.rawValue,
    ]
  }

  /// The first connect of the session gets the secret: the person recorded the address.
  @Test func theFirstConnectGetsTheSecret() async throws {
    let fixture = try await Fixture(label: "first")

    let recorded = try String(contentsOf: fixture.firstRecord, encoding: .utf8)
    await fixture.composed.closeOpenSessions()

    #expect(recorded == Self.token)
  }

  /// An edit with no person, as a model's edit, of the arguments of the running server connects
  /// it again with no secret: the edit records no address.
  @Test func anEditWithNoPersonConnectsAgainWithNoSecret() async throws {
    let fixture = try await Fixture(label: "model")

    let recorded = try await fixture.edit(
      recordingTo: fixture.folder.appendingPathComponent("model.txt"), asPerson: false)
    await fixture.composed.closeOpenSessions()

    #expect(recorded.isEmpty)
  }

  /// A person's edit of the arguments of the running server connects it again with the secret:
  /// the person records the new address.
  @Test func aPersonEditConnectsAgainWithTheSecret() async throws {
    let fixture = try await Fixture(label: "person")

    let recorded = try await fixture.edit(
      recordingTo: fixture.folder.appendingPathComponent("person.txt"), asPerson: true)
    await fixture.composed.closeOpenSessions()

    #expect(recorded == Self.token)
  }
}
