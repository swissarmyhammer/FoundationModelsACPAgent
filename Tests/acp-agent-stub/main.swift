import Foundation
import FoundationModelsACPAgent
import Marketplace
import acp_agent

// The entry point of the test-only `acp-agent-stub` binary: the command tree
// of `acp-agent` over the deterministic stub model of the library.
//
// The two paths below carry configuration into a stub that always stands in
// place of the live loader: the named pipe that holds a prompt open until a
// test lets a chunk go, and the JSON script that a session plays. Neither
// variable chooses the model; this binary is the choice. A child that this
// process spawns (`run --out-of-process` starts `acp-agent-stub acp`)
// inherits both, so a stub stands two process boundaries away too.

/// The environment variable with the path of the chunk gate: a named pipe
/// that the stub reads one byte from before each chunk of the echoed prompt.
let chunkGateVariable = "ACP_AGENT_STUB_CHUNK_GATE"

/// The environment variable with the path of the JSON script file of the
/// stub model (`ScriptedStubScript`).
let scriptVariable = "ACP_AGENT_STUB_SCRIPT"

/// Reads the path in `name`, or `nil` for an absent or empty variable.
///
/// - Parameter name: The environment variable to read.
/// - Returns: The path, or `nil` when the variable gates or scripts nothing.
func pathInEnvironment(named name: String) -> String? {
  guard let path = ProcessInfo.processInfo.environment[name], !path.isEmpty else {
    return nil
  }
  return path
}

/// The default profiles of the stub: the `defaultProfiles` list of the
/// fixture marketplace of the tests, from the largest to the smallest. The
/// production listing reads the list of the marketplace through
/// FoundationModelsMarketplaces; the stub states the list of the fixture, so
/// a test that spawns the stub gets the same choice as a test in the process.
struct StubDefaultProfileListing: DefaultProfileListing {
  /// The ids of the default profiles of the fixture marketplace.
  static let ids = ["large", "medium", "small"]

  /// The default profiles: the ids of ``ids``, each with its file in the
  /// `profiles` folder. The agent reads only the id.
  ///
  /// - Parameters:
  ///   - sources: The marketplace list.
  ///   - projectRoot: The folder of the project, or `nil`.
  /// - Returns: The files.
  func defaultProfiles(of sources: [MarketplaceSource], projectRoot: URL?)
    -> [ProfileMarketplaceFile]
  {
    Self.ids.map { ProfileMarketplaceFile(id: $0, url: URL(fileURLWithPath: "profiles/\($0).yaml")) }
  }
}

await AcpAgentCommand.launch(
  modelChoice: .stub(
    chunkGate: pathInEnvironment(named: chunkGateVariable),
    script: pathInEnvironment(named: scriptVariable)),
  defaultProfileListing: StubDefaultProfileListing())
