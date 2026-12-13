import FoundationModelsACP
import FoundationModelsACPAgentTestSupport
import Testing

@testable import FoundationModelsACPAgent

/// The table of the outcomes of ``MCPBackgroundConnect`` and its changes: what the status report
/// of a session and the wait of the first prompt read. A server with a relative command fails
/// at once, so no test of this suite needs a process or a clock.
@Suite struct MCPBackgroundConnectTests {
  /// The name of the first server of the roster.
  private static let firstName = "firstServer"

  /// The name of the second server of the roster.
  private static let secondName = "secondServer"

  /// A client stdio server whose command is not an absolute path, so it fails at once.
  ///
  /// - Parameter name: The server name.
  /// - Returns: The server.
  private static func brokenServer(named name: String) -> FoundationModelsACP.MCPServer {
    .stdio(MCPServerStdio(command: AbsolutePath(rawValue: "relative-command"), name: name))
  }

  /// Makes a connect over two servers that fail at once. It does not start.
  ///
  /// - Returns: The connect.
  private static func makeConnect() -> MCPBackgroundConnect {
    MCPBackgroundConnect(
      roster: MCPComposition.composeRoster(
        mode: .open, section: .enabled(servers: []),
        clientServers: [brokenServer(named: firstName), brokenServer(named: secondName)]),
      mode: .open, userPresence: .interactive, httpConfiguration: { $0 })
  }

  /// Before the start, each server of the roster connects.
  @Test func eachServerConnectsBeforeTheStart() {
    #expect(Self.makeConnect().outcomes.map(\.result) == [.connecting, .connecting])
  }

  /// The updates start with the outcomes now, in roster order.
  @Test func theUpdatesStartWithTheTableNow() async {
    let connect = Self.makeConnect()
    var names: [String] = []

    await TestWait.guarding("the stream loop over outcome in connect.updates().prefix(2)") {
      for await outcome in connect.updates().prefix(2) {
        names.append(outcome.name)
      }
    }

    #expect(names == [Self.firstName, Self.secondName])
  }

  /// After the start, each server gets its final outcome, and the updates end when the table is
  /// settled.
  @Test func theUpdatesEndWhenEachServerSettled() async {
    let connect = Self.makeConnect()
    let updates = connect.updates(includingCurrent: false)

    connect.start { _, _ in }
    var results: [MCPComposition.ServerOutcome.Result] = []
    await TestWait.guarding("the stream loop over outcome in updates") {
      for await outcome in updates {
        results.append(outcome.result)
      }
    }

    #expect(results == Array(repeating: .failed(reason: .commandNotAbsolute), count: 2))
    #expect(connect.isSettled)
  }

  /// The wait for the servers returns when the table is settled.
  @Test func theWaitReturnsWhenTheTableIsSettled() async throws {
    let connect = Self.makeConnect()
    connect.start { _, _ in }

    try await connect.waitUntilSettled()

    #expect(connect.outcomes.map(\.result) == Array(repeating: .failed(reason: .commandNotAbsolute), count: 2))
  }

  /// A cancel of the task ends the wait, and the wait throws the cancel.
  @Test func aCancelEndsTheWait() async {
    let connect = Self.makeConnect()
    let wait = Task { try await connect.waitUntilSettled() }

    wait.cancel()
    let result = await wait.result

    #expect(throws: CancellationError.self) { try result.get() }
  }

  /// A server that failed is not attachable: the `mcpServers` endpoint reaches the servers that
  /// connect or are connected.
  @Test func aFailedServerIsNotAttachable() async throws {
    let connect = Self.makeConnect()
    #expect(connect.attachableServers.count == 2)

    connect.start { _, _ in }
    try await connect.waitUntilSettled()

    #expect(connect.attachableServers.isEmpty)
    #expect(connect.allServers.count == 2)
  }

  /// A stop gives the outcome `connectCancelled` to a server that did not start to connect, and
  /// it ends the updates.
  @Test func aStopSettlesTheServersThatDidNotConnect() async {
    let connect = Self.makeConnect()
    let updates = connect.updates(includingCurrent: false)

    await connect.stop()
    var count = 0
    await TestWait.guarding("the stream loop over _ in updates") {
      for await _ in updates {
        count += 1
      }
    }

    #expect(connect.outcomes.map(\.result) == Array(repeating: .failed(reason: .connectCancelled), count: 2))
    #expect(count == 0)
  }
}
