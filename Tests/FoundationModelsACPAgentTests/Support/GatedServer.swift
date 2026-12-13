import Foundation
import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import FoundationModelsMultitool
import MCPTestServer

@testable import FoundationModelsACPAgent

/// A stdio MCP server that does not answer before the test opens its gate.
struct GatedServer {
  /// The name of the server.
  let name: String

  /// The script of the server. Its arguments are the pipe and the executable.
  private static let script = #"read line < "$1"; exec "$2" "$3" "$4""#

  /// The script of a server that exits at its gate and never starts the executable.
  private static let exitingScript = #"read line < "$1"; exit 0"#

  /// The pipe that the shell reads.
  private let pipe: URL

  /// The server, as the client gives it in `session/new`.
  let clientServer: FoundationModelsACP.MCPServer

  /// The server, as an entry of the registry of the user. The registry starts the same program.
  let registryEntry: MCPServerEntry

  /// Makes the pipe and the server.
  ///
  /// - Parameters:
  ///   - name: The name of the server.
  ///   - exitsAtTheGate: Whether the process ends at the open of its gate, before it answers.
  /// - Throws: When the pipe cannot be made, or when the executable is not there.
  init(name: String = "gated", exitsAtTheGate: Bool = false) throws {
    self.name = name
    pipe = makeResolvedDirectory(label: "GatedServer").appendingPathComponent("gate")
    try BlockingFIFO.makePipe(at: pipe)
    let arguments = [
      "-c", exitsAtTheGate ? Self.exitingScript : Self.script, "sh", pipe.path,
      try BuiltProductLocator.mcpTestServerURL().path, ServerMode.flagName, ServerMode.echo.rawValue,
    ]
    clientServer = .stdio(
      MCPServerStdio(command: AbsolutePath(rawValue: "/bin/sh"), name: name, args: arguments))
    registryEntry = MCPServerEntry(name: name, transport: .stdio(command: "/bin/sh", args: arguments, env: [:]))
  }

  /// Waits until the process of the server runs and waits at its gate.
  ///
  /// - Returns: The gate.
  /// - Throws: When the process does not come.
  func waitUntilItWaits() async throws -> FileHandle {
    try await BlockingFIFO.openWriteEnd(at: pipe)
  }
}
